// SPDX-License-Identifier: MIT

import Foundation
import NetworkExtension
import UIKit

/// The tunnel as the screens see it. `RouteTunnel` is the real one; the debug demo has its own.
@MainActor
class AppTunnel: ObservableObject, TunnelControl {
    @Published fileprivate(set) var traffic: Traffic?
    @Published fileprivate(set) var connectedSince: Date?
    @Published fileprivate(set) var status = TunnelStatus.down {
        didSet { if status != oldValue { onStatus?(status) } }
    }

    var onStatus: ((TunnelStatus) -> Void)?
    /// The system brings the VPN back after a restart or a network change, until the user
    /// disconnects. Used from the next connect; `applyAutoConnect` changes a running tunnel.
    var autoConnect = false

    func applyAutoConnect() async throws {}
    func refresh() async {}
    func prepare() async throws {}
    func start(config: String) async throws {}
    func startSaved() async throws -> Bool { false }
    func stop() async {}
    /// Removes the VPN profile and its stored configuration.
    func remove() async {}

    /// For subclasses in other files.
    func show(status: TunnelStatus, since: Date?, traffic: Traffic?) {
        self.traffic = traffic
        connectedSince = since
        self.status = status
    }
}

/// The single "RouteVPN" profile and its packet tunnel extension.
///
/// "Connected" means that the server answered: the system reports a tunnel as connected as soon as
/// the extension runs, so the engine's last handshake decides (read over the extension's message
/// channel, together with the traffic counters, once a second while the app is in front).
@MainActor
final class RouteTunnel: AppTunnel {
    private static let name = "RouteVPN"
    /// The extension's question for the engine's runtime configuration.
    private static let runtimeConfigurationRequest = Data([0])

    private var manager: NETunnelProviderManager?
    private var observers: [NSObjectProtocol] = []
    private var answered = false
    private var meter = TrafficMeter()
    private var monitor: Task<Void, Never>?

    override init() {
        super.init()
        let center = NotificationCenter.default
        observe(center, .NEVPNStatusDidChange) { [weak self] in self?.update() }
        observe(center, .NEVPNConfigurationChange) { [weak self] in self?.update() }
        observe(center, UIApplication.didBecomeActiveNotification) { [weak self] in self?.update() }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor () -> Void) {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
            Task { @MainActor in action() }
        })
    }

    // MARK: - TunnelControl

    override func refresh() async {
        do {
            // The app only ever makes one profile.
            manager = try await NETunnelProviderManager.loadAllFromPreferences().first
        } catch {
            log("could not read the VPN profile", error)
        }
        update()
    }

    override func prepare() async throws {
        // Read again: the user may have removed or switched off the profile in Settings.
        await refresh()
        let manager = self.manager ?? NETunnelProviderManager()
        guard self.manager == nil || !manager.isEnabled else { return }
        try await save(manager, reference: TunnelConfigStore.reference())
        self.manager = manager
        update()
    }

    override func start(config: String) async throws {
        do {
            _ = try TunnelConfiguration(fromWgQuickConfig: config, called: Self.name)
        } catch {
            // The error may quote the configuration: only its kind is logged.
            wg_log(.error, staticMessage: "The server's configuration could not be read")
            throw TunnelError.badConfig
        }
        try await prepare()
        guard let manager = manager else { throw TunnelError.failed }
        await stop()
        guard let reference = TunnelConfigStore.save(config) else { throw TunnelError.failed }
        if (manager.protocolConfiguration as? NETunnelProviderProtocol)?.passwordReference != reference {
            try await save(manager, reference: reference)
        }
        try await run(manager)
        await enableOnDemand()
    }

    override func startSaved() async throws -> Bool {
        guard TunnelConfigStore.reference() != nil else { return false }
        try await prepare()
        guard let manager = manager else { return false }
        try await run(manager)
        await enableOnDemand()
        return true
    }

    override func stop() async {
        // First: with On Demand on, the system would start it again at once.
        do {
            try await setOnDemand(false)
        } catch {
            log("could not turn off On Demand", error)
        }
        guard let connection = manager?.connection, connection.status.isRunning else { return }
        connection.stopVPNTunnel()
        // The system normally needs well under a second.
        for _ in 0..<100 where connection.status.isRunning { await Self.pause() }
        update()
    }

    override func remove() async {
        await refresh()
        await stop()
        do {
            try await manager?.removeFromPreferences()
        } catch {
            log("could not remove the VPN profile", error)
        }
        manager = nil
        TunnelConfigStore.remove()
        update()
    }

    override func applyAutoConnect() async throws {
        guard let connection = manager?.connection, connection.status.isRunning else { return }
        try await setOnDemand(autoConnect)
    }

    // MARK: - Internals

    /// Only once the tunnel runs, so that a server that cannot be reached is not retried forever.
    private func enableOnDemand() async {
        guard autoConnect else { return }
        do {
            try await setOnDemand(true)
        } catch {
            // The VPN itself runs.
            log("could not turn on On Demand", error)
        }
    }

    private func setOnDemand(_ isOn: Bool) async throws {
        guard let manager = manager, manager.isOnDemandEnabled != isOn else { return }
        manager.onDemandRules = isOn ? [NEOnDemandRuleConnect()] : []
        manager.isOnDemandEnabled = isOn
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
    }

    private func save(_ manager: NETunnelProviderManager, reference: Data?) async throws {
        guard let appID = Bundle.main.bundleIdentifier else { throw TunnelError.failed }
        let tunnel = NETunnelProviderProtocol()
        tunnel.providerBundleIdentifier = appID + ".network-extension"
        tunnel.serverAddress = Self.name
        tunnel.passwordReference = reference
        manager.protocolConfiguration = tunnel
        manager.localizedDescription = Self.name
        manager.isEnabled = true
        do {
            try await manager.saveToPreferences()
            // Without reading it back, starting right after the first save fails.
            try await manager.loadFromPreferences()
        } catch {
            log("could not save the VPN profile", error)
            let refused = (error as? NEVPNError)?.code == .configurationReadWriteFailed
            throw refused ? TunnelError.permissionDenied : TunnelError.failed
        }
    }

    /// Starts the profile and returns once the extension runs.
    private func run(_ manager: NETunnelProviderManager) async throws {
        guard let session = manager.connection as? NETunnelProviderSession else { throw TunnelError.failed }
        answered = false
        do {
            try session.startTunnel(options: ["activationAttemptId": UUID().uuidString as NSString])
        } catch {
            log("could not start the tunnel", error)
            throw TunnelError.failed
        }
        status = .connecting
        var seenRunning = false
        for _ in 0..<400 {
            await Self.pause()
            if session.status == .connected { return update() }
            if session.status.isRunning {
                seenRunning = true
            } else if seenRunning {
                break
            }
        }
        wg_log(.error, staticMessage: "The tunnel extension did not start")
        session.stopVPNTunnel()
        update()
        throw TunnelError.failed
    }

    /// Takes over the system's state.
    private func update() {
        guard let connection = manager?.connection else { return show(stopped: .down) }
        switch connection.status {
        case .connected, .reasserting:
            // Started before this launch: it had time to reach the server.
            if let since = connection.connectedDate, status == .down, Date().timeIntervalSince(since) > 10 { answered = true }
            showRunning()
        case .connecting:
            status = .connecting
        case .disconnecting:
            show(stopped: .stopping)
        default:
            show(stopped: .down)
        }
    }

    private func show(stopped status: TunnelStatus) {
        monitor?.cancel()
        monitor = nil
        answered = false
        meter = TrafficMeter()
        show(status: status, since: nil, traffic: nil)
    }

    private func showRunning() {
        show(status: answered ? .connected : .connecting, since: answered ? manager?.connection.connectedDate : nil, traffic: traffic)
        if monitor == nil {
            monitor = Task { [weak self] in
                while !Task.isCancelled {
                    self?.askEngine()
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        }
    }

    private func askEngine() {
        guard UIApplication.shared.applicationState == .active,
              let session = manager?.connection as? NETunnelProviderSession, session.status == .connected else { return }
        // A failed question is asked again a second later.
        try? session.sendProviderMessage(Self.runtimeConfigurationRequest) { [weak self] answer in
            guard let text = answer.flatMap({ String(data: $0, encoding: .utf8) }) else { return }
            let stats = TunnelStats.parse(text)
            Task { @MainActor in self?.received(stats) }
        }
    }

    private func received(_ stats: TunnelStats) {
        guard monitor != nil, manager?.connection.status == .connected else { return }
        if stats.lastHandshake > 0 { answered = true }
        guard answered else { return }
        show(
            status: .connected, since: manager?.connection.connectedDate,
            traffic: meter.sample(stats, at: ProcessInfo.processInfo.systemUptime)
        )
    }

    /// 50 ms, also in a cancelled task: starting and stopping are never left halfway.
    private static func pause() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { continuation.resume() }
        }
    }

    private func log(_ message: String, _ error: Error) {
        let error = error as NSError
        wg_log(.error, message: "RouteTunnel: \(message): \(error.domain) \(error.code)")
    }
}

private extension NEVPNStatus {
    var isRunning: Bool {
        self == .connected || self == .connecting || self == .reasserting || self == .disconnecting
    }
}
