// SPDX-License-Identifier: MIT

import Combine
import SwiftUI
import UIKit

/// Builds the app's objects and follows the session: launch, sign-in or the main screens.
@MainActor
final class AppModel: ObservableObject {
    enum Phase {
        case launching
        case signedOut(AuthFlow)
        case signedIn(MainModel)
    }

    @Published private(set) var phase = Phase.launching

    let tunnel: AppTunnel
    private let repository: AccountRepository
    private let local: LocalStore
    let pages: Pages
    private var started = false
    /// Set while this app itself ends the session: the login screen waits until everything is
    /// cleaned up.
    private var leaving = false
    private var statusChanges: AnyCancellable?

    static func make() -> AppModel {
        #if DEBUG
        if let demo = Demo.make() { return demo }
        #endif
        let defaults = UserDefaults.standard
        let secrets = KeychainStore(service: Bundle.main.bundleIdentifier ?? "RouteVPN")
        // The Keychain outlives the app: after a new installation nothing of the old one is used.
        if !defaults.bool(forKey: "installed") {
            SecretKey.allCases.forEach(secrets.remove)
            TunnelConfigStore.remove()
            defaults.set(true, forKey: "installed")
        }
        let transport = URLSessionTransport()
        let model = AppModel(
            transport: transport, secrets: secrets, local: LocalStore(defaults: defaults), tunnel: RouteTunnel()
        )
        // A connection opened before the tunnel changed would fail the next request.
        model.statusChanges = model.tunnel.$status.removeDuplicates().dropFirst().sink { _ in transport.dropConnections() }
        return model
    }

    init(transport: HTTPTransport, secrets: SecretStore, local: LocalStore, tunnel: AppTunnel) {
        self.local = local
        self.tunnel = tunnel
        let version = AppInfo.version
        let userAgent = "RouteVPN/\(version) (iOS \(UIDevice.current.systemVersion))"
        let session = SessionManager(
            store: secrets,
            refresh: APIClient.refresher(baseURL: APIClient.productionURL, transport: transport, userAgent: userAgent)
        )
        let api = APIClient(baseURL: APIClient.productionURL, transport: transport, session: session, userAgent: userAgent)
        repository = AccountRepository(
            api: api, session: session, secrets: secrets, local: local,
            identity: DeviceIdentity(name: UIDevice.current.model, appVersion: version)
        )
        pages = Pages(local: local) { [repository] in try await repository.page($0) }
        tunnel.autoConnect = local.autoConnect
    }

    /// The app is in front (the phone is unlocked, so the Keychain can be read).
    func becameActive() {
        if case .signedIn(let main) = phase { Task { await main.vpn.appeared() } }
        guard !started else { return }
        started = true
        Task { [weak self, repository] in
            await repository.restoreIfNeeded()
            for await state in await repository.states() { self?.sessionChanged(state) }
        }
    }

    private func sessionChanged(_ state: SessionState) {
        switch state {
        case .unknown:
            break
        case .signedIn(let user):
            if case .signedIn(let main) = phase, main.user.id == user.id {
                main.user = user
            } else {
                let vpn = VPNController(account: repository, tunnel: tunnel, local: local)
                phase = .signedIn(MainModel(user: user, vpn: vpn, tunnel: tunnel, app: self))
            }
        case .signedOut:
            if case .signedOut = phase { return }
            guard !leaving else { return }
            var expired = false
            if case .signedIn = phase { expired = true }
            // The server ended the session: a running VPN keeps running.
            showLogin(expired ? .sessionExpired : nil)
        }
    }

    private func showLogin(_ notice: AuthNotice?) {
        let flow = AuthFlow(backend: repository, notice: notice)
        phase = .signedOut(flow)
        #if DEBUG
        Demo.arrange(flow)
        #endif
    }

    // MARK: - Account actions

    func signOut(_ vpn: VPNController) async {
        leaving = true
        await signOutSteps(vpn).signOut()
        leaving = false
        showLogin(nil)
    }

    func deleteAccount(_ vpn: VPNController, confirmation: String) async throws {
        leaving = true
        defer { leaving = false }
        try await signOutSteps(vpn).deleteAccount(confirmation: confirmation)
        showLogin(.accountDeleted)
    }

    private func signOutSteps(_ vpn: VPNController) -> SignOut {
        SignOut(
            stopTunnel: { await vpn.shutDown() },
            endSession: { [repository] in await repository.signOut() },
            deleteOnServer: { [repository] in try await repository.deleteAccount(confirmation: $0) },
            removeTunnel: { [tunnel] in await tunnel.remove() },
            clearChoices: { [local] in local.clearLocation() }
        )
    }

    func devices() async throws -> [AccountDevice] {
        try await repository.devices()
    }

    func removeDevice(id: String) async throws {
        try await repository.removeDevice(id: id)
    }

    var autoConnect: Bool { local.autoConnect }

    func setAutoConnect(_ isOn: Bool) async throws {
        let before = tunnel.autoConnect
        tunnel.autoConnect = isOn
        do {
            try await tunnel.applyAutoConnect()
            local.autoConnect = isOn
        } catch {
            tunnel.autoConnect = before
            throw error
        }
    }

    func refreshProfile() async {
        _ = try? await repository.refreshProfile()
    }
}

enum MainTab { case home, menu }

/// What opens from the menu.
enum MenuPage: Hashable {
    case devices, settings, about
    case page(AppPage)
}

/// What the main screens share while an account is signed in.
@MainActor
final class MainModel: ObservableObject {
    @Published var user: AccountUser
    @Published var tab = MainTab.home
    @Published var showsLocations = false
    @Published var menuPage: MenuPage?
    @Published private(set) var autoConnect: Bool

    let vpn: VPNController
    let tunnel: AppTunnel
    let pages: Pages
    private unowned let app: AppModel

    init(user: AccountUser, vpn: VPNController, tunnel: AppTunnel, app: AppModel) {
        self.user = user
        self.vpn = vpn
        self.tunnel = tunnel
        self.app = app
        pages = app.pages
        autoConnect = app.autoConnect
        #if DEBUG
        Demo.arrange(self)
        #endif
    }

    func signOut() async { await app.signOut(vpn) }
    func deleteAccount(_ confirmation: String) async throws { try await app.deleteAccount(vpn, confirmation: confirmation) }
    func devices() async throws -> [AccountDevice] { try await app.devices() }
    func removeDevice(id: String) async throws { try await app.removeDevice(id: id) }
    func refreshProfile() async { await app.refreshProfile() }

    func setAutoConnect(_ isOn: Bool) async throws {
        autoConnect = isOn
        defer { autoConnect = app.autoConnect }
        try await app.setAutoConnect(isOn)
    }
}

enum AppInfo {
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
}
