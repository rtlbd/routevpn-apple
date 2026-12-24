// SPDX-License-Identifier: MIT

import Combine
import Foundation

/// The account calls the VPN screen needs: `AccountRepository` in the app, a fake in tests.
protocol VPNAccount {
    func subscription() async throws -> Subscription
    func regions() async throws -> [Region]
    func vpnConfig(location: String) async throws -> VPNConfig
    func deviceKey() async -> DeviceKeyPair?
    func snapshot() async -> AccountSnapshot?
    func remember(server: ServerInfo) async
}

extension AccountRepository: VPNAccount {}

enum TunnelError: Error {
    /// The user did not allow the VPN profile.
    case permissionDenied
    /// The configuration text could not be parsed.
    case badConfig
    case failed
}

/// The single RouteVPN tunnel. `RouteTunnel` in the app (NetworkExtension), a fake in tests.
@MainActor
protocol TunnelControl: AnyObject {
    var status: TunnelStatus { get }
    var onStatus: ((TunnelStatus) -> Void)? { get set }
    /// Reads the tunnel's current state (it may have been started or removed in Settings).
    func refresh() async
    /// Makes sure the VPN profile exists; the system asks the user the first time.
    func prepare() async throws
    /// Stores `config` and runs it, replacing a running one.
    func start(config: String) async throws
    /// Starts the stored configuration. False if there is none.
    func startSaved() async throws -> Bool
    /// Stops the tunnel and returns once it is down.
    func stop() async
}

/// Logic of the VPN home screen.
///
/// Connect: the account layer registers the phone if needed and asks the Core for a connection in
/// the selected location, the phone's own private key is added (`RouteConfig`), and the tunnel runs
/// it. Starting the tunnel is not interrupted halfway: Cancel waits for it, then stops the tunnel.
///
/// The screen first shows what the last load stored, then loads again. With something on screen a
/// failed load stays quiet. A stored plan never stops a connect: the Core decides.
@MainActor
final class VPNController: ObservableObject {
    /// Coming back to the screen loads again at most this often.
    static let reloadInterval: TimeInterval = 30

    @Published private(set) var state = VPNState()
    /// The message to show; the screen clears it.
    @Published var notice: VPNNotice?
    /// `device_limit_reached`: the screen opens Devices and clears it.
    @Published var showsDeviceLimit = false

    private let account: VPNAccount
    private let tunnel: TunnelControl
    private let local: LocalStore
    private let now: () -> Date

    private var started = false
    private var ended = false
    private var lastLoad: Date?
    private var lastLoadFailed = false
    private var loading: Task<Void, Never>?
    /// The last connect or disconnect; a new one waits for it.
    private var running: Task<Void, Never>?
    private var runningID = 0

    init(account: VPNAccount, tunnel: TunnelControl, local: LocalStore, now: @escaping () -> Date = Date.init) {
        self.account = account
        self.tunnel = tunnel
        self.local = local
        self.now = now
        state.selected = local.location
        state.recent = local.recentLocations
        state.tunnel = tunnel.status
        tunnel.onStatus = { [weak self] status in self?.tunnelChanged(status) }
    }

    /// The screen became visible.
    func appeared() async {
        guard !ended else { return }
        await tunnel.refresh()
        if !started {
            started = true
            await showStored()
        }
        if let last = lastLoad, now().timeIntervalSince(last) < Self.reloadInterval { return }
        await load()
    }

    /// Loads the plan and the regions; a load already running is joined.
    func load() async {
        if let running = loading { return await running.value }
        let task = Task { await runLoad() }
        loading = task
        await task.value
        loading = nil
    }

    func connect() {
        guard !ended, !state.working, state.canConnect else { return }
        run { [weak self] in await self?.runConnect() }
    }

    /// Cancel or Disconnect.
    func disconnect() {
        let previous = running
        previous?.cancel()
        runningID += 1
        running = Task { [weak self] in
            await previous?.value
            await self?.tunnel.stop()
        }
        state.working = false
    }

    /// Remembers the location; a running or starting tunnel moves to it.
    func select(location code: String) {
        let value = RegionCode.normalize(code)
        guard value != state.selected else { return }
        local.select(location: value)
        state.selected = value
        state.recent = local.recentLocations
        guard !ended, state.working || state.tunnel == .connected || state.tunnel == .connecting else { return }
        running?.cancel()
        run { [weak self] in await self?.runConnect() }
    }

    /// Sign-out begins: from here on nothing starts the tunnel again. Returns once it is down.
    func shutDown() async {
        ended = true
        disconnect()
        await running?.value
    }

    // MARK: - Internals

    private func run(_ work: @escaping () async -> Void) {
        let previous = running
        runningID += 1
        let id = runningID
        state.working = true
        running = Task { [weak self] in
            await previous?.value
            if !Task.isCancelled { await work() }
            if let self = self, self.runningID == id { self.state.working = false }
        }
    }

    private func runConnect() async {
        do {
            try await tunnel.prepare()
            try Task.checkCancellation()
            let config = try await account.vpnConfig(location: state.selected)
            guard let key = await account.deviceKey() else { throw TunnelError.failed }
            try Task.checkCancellation()
            guard !ended else { return }
            try await tunnel.start(config: RouteConfig.build(serverConfig: config.text, privateKey: key.privateKey))
            state.server = config.server
            await account.remember(server: config.server)
        } catch {
            guard !error.isCancellation, !Task.isCancelled, !ended else { return }
            switch error as? TunnelError {
            case .permissionDenied: notice = .permissionDenied
            case .badConfig: notice = .badServerConfig
            case .failed: notice = .tunnelFailed
            case nil: await connectFailed(APIError.from(error))
            }
        }
    }

    private func connectFailed(_ error: APIError) async {
        let route = ConnectRoute(error, selectedIsAuto: state.selected == RegionCode.auto)
        switch route {
        case .subscriptionRequired:
            // The Core does not say whether a plan ended or never existed; the last load does.
            var known = state.subscription ?? Subscription(active: false)
            known.active = false
            state.access = SubscriptionAccess(known)
            state.subscriptionStored = false
        case .deviceLimit:
            showsDeviceLimit = true
            return
        case .sessionEnded:
            return
        case .retry:
            // Offline with the tunnel down: the last server may still answer.
            if error == .network, tunnel.status == .down, (try? await tunnel.startSaved()) == true {
                notice = .usedSavedConfig
                return
            }
        case .tryAuto, .message:
            break
        }
        notice = .api(error, route.action)
    }

    private func showStored() async {
        guard let stored = await account.snapshot() else { return }
        if let subscription = stored.subscription?.asOf(now()), state.subscription == nil {
            state.subscription = subscription
            state.access = SubscriptionAccess(subscription)
            state.subscriptionStored = true
            state.loading = false
        }
        if let regions = stored.regions, state.locations.count == 1 { state.locations = LocationOption.options(regions) }
        if state.server == nil { state.server = stored.lastServer }
    }

    private func runLoad() async {
        if state.subscription == nil { state.loading = true }
        state.loadError = nil
        let account = self.account
        async let subscriptionAnswer = Self.result { try await account.subscription() }
        async let regionsAnswer = Self.result { try await account.regions() }
        let (subscription, regions) = await (subscriptionAnswer, regionsAnswer)
        guard !ended else { return }
        state.loading = false
        var failure: APIError?
        switch regions {
        case .success(let list): state.locations = LocationOption.options(list)
        case .failure(let error): failure = error
        }
        switch subscription {
        case .success(let plan): await apply(plan)
        case .failure(let error): failure = error
        }
        lastLoadFailed = failure != nil
        if failure == nil { lastLoad = now() }
        if state.subscription == nil { state.loadError = failure }
    }

    private static func result<T>(_ call: () async throws -> T) async -> Result<T, APIError> {
        do {
            return .success(try await call())
        } catch {
            return .failure(APIError.from(error))
        }
    }

    private func apply(_ plan: Subscription) async {
        state.subscription = plan
        state.access = SubscriptionAccess(plan)
        state.subscriptionStored = false
        guard !plan.active, state.working || tunnel.status != .down else { return }
        // The plan ended while the tunnel runs: stop it and say why.
        disconnect()
        await running?.value
        notice = .subscriptionEnded
    }

    private func tunnelChanged(_ status: TunnelStatus) {
        guard state.tunnel != status else { return }
        state.tunnel = status
        // A load that failed while the phone was offline can work now.
        if status == .connected && lastLoadFailed && !ended { Task { await load() } }
    }
}
