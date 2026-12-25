// SPDX-License-Identifier: MIT

import Foundation

/// How this phone registers itself: a name for the device list and the app version.
struct DeviceIdentity {
    let name: String
    let appVersion: String?
}

/// Why a one-time code is sent (`POST /auth/resend-code`).
enum CodePurpose: String {
    case verifyEmail = "verify_email"
    case resetPassword = "reset_password"
}

/// Sign-in, sign-out, account data and VPN configurations, against the RouteVPN Core API.
///
/// This phone is a device of the account, registered at the first connect (or by the card sign-in)
/// with a key pair made on the phone. A new sign-in forgets the registration.
///
/// Signing out does not touch the tunnel: `SignOut` stops it first, then calls `signOut()`.
actor AccountRepository {
    static let platform = "ios"

    private let api: APIClient
    private let session: SessionManager
    private let secrets: SecretStore
    private let local: LocalStore
    private let identity: DeviceIdentity
    private let pollInterval: UInt64
    private let pollAttempts: Int

    /// The registration under way: two connects must not register the phone twice.
    private var registration: Task<String, Error>?

    /// Name and password typed at registration, applied to `email` when its code is confirmed. In
    /// memory only.
    private var pending: (email: String, name: String?, password: String?)?

    init(
        api: APIClient, session: SessionManager, secrets: SecretStore, local: LocalStore,
        identity: DeviceIdentity, pollInterval: UInt64 = 1_000_000_000, pollAttempts: Int = 30
    ) {
        self.api = api
        self.session = session
        self.secrets = secrets
        self.local = local
        self.identity = identity
        self.pollInterval = pollInterval
        self.pollAttempts = pollAttempts
    }

    // MARK: - Session

    func restoreIfNeeded() async {
        await session.restoreIfNeeded()
    }

    func states() async -> AsyncStream<SessionState> {
        await session.states()
    }

    func currentState() async -> SessionState {
        await session.state
    }

    // MARK: - Sign-in

    func identify(email: String) async throws -> IdentifyResponse {
        try await api.value(
            IdentifyResponse.self, "POST", "auth/identify", body: IdentifyRequest(email: Self.normalize(email)), auth: .none
        )
    }

    func signIn(email: String, password: String) async throws -> AccountUser {
        let address = Self.normalize(email)
        let result = try await api.value(
            LoginResult.self, "POST", "auth/login", body: Credentials(email: address, password: password), auth: .none
        )
        if result.mfaRequired { throw APIError.local(ErrorCode.twoFactorAccount) }
        guard let tokens = result.tokens else { throw APIError.unexpected(status: 200) }
        return try await startSession(tokens, email: address)
    }

    /// Signs in with a prepaid card: creates the card account on first use, or signs it in again on
    /// this phone, which is registered with a new key pair in the same request.
    func signIn(card input: String) async throws -> AccountUser {
        guard let digits = CardNumber.normalize(input) else { throw APIError.local(ErrorCode.invalidCardFormat) }
        let keys = DeviceKeyPair.generate()
        let activation = try await api.value(
            CardActivation.self, "POST", "cards/activate",
            body: CardActivateRequest(code: digits, device: deviceRequest(publicKey: keys.publicKey)), auth: .none
        )
        let user = try await startSession(activation.tokens, email: nil)
        if let device = activation.device {
            secrets.set(keys, for: .deviceKey)
            secrets.set(RegisteredDevice(id: device.id, publicKey: keys.publicKey), for: .device)
        }
        return user
    }

    /// Creates an account waiting for its e-mailed code. The server answers the same whether or not
    /// the address is registered.
    func register(email: String, password: String, name: String) async throws {
        let address = Self.normalize(email)
        try await api.run("POST", "auth/register", body: Credentials(email: address, password: password), auth: .none)
        rememberRegistration(email: address, password: password, name: name)
    }

    /// Keeps the form for `verifyEmail` without a request: the address is registered, not confirmed.
    func rememberRegistration(email: String, password: String, name: String) {
        pending = (Self.normalize(email), name.nonBlank, password)
    }

    /// Confirms the address and signs in. Nil when the account must sign in with its password.
    func verifyEmail(email: String, code: String) async throws -> AccountUser? {
        let address = Self.normalize(email)
        let password = pending?.email == address ? pending?.password : nil
        let (data, status) = try await api.response(
            "POST", "auth/verify-email/code",
            body: EmailCodeRequest(email: address, code: code, password: password), auth: .none
        )
        pending?.password = nil
        if status == 204 { return nil }
        return try await startSession(try APIClient.decode(TokenPair.self, from: data, status: status), email: address)
    }

    func resendCode(email: String, purpose: CodePurpose) async throws {
        try await api.run(
            "POST", "auth/resend-code", body: ResendCodeRequest(email: Self.normalize(email), purpose: purpose.rawValue), auth: .none
        )
    }

    func forgotPassword(email: String) async throws {
        try await api.run("POST", "auth/forgot-password", body: ForgotPasswordRequest(email: Self.normalize(email)), auth: .none)
    }

    /// Sets a new password with the e-mailed code. The server signs out every device.
    func resetPassword(email: String, code: String, newPassword: String) async throws {
        try await api.run(
            "POST", "auth/reset-password/code",
            body: ResetPasswordRequest(email: Self.normalize(email), code: code, newPassword: newPassword), auth: .none
        )
    }

    // MARK: - Account

    @discardableResult
    func refreshProfile() async throws -> AccountUser {
        let user = AccountUser(try await api.value(ProfileDTO.self, "GET", "profile"))
        await session.update(user: user)
        return user
    }

    /// The current subscription, or else the last one (ended), or none.
    func subscription() async throws -> Subscription {
        let result: Subscription
        if let current = try await api.value(SubscriptionDTO?.self, "GET", "subscriptions/current") {
            result = Self.subscription(current, active: current.status == "active")
        } else {
            let last = try await api.value([SubscriptionDTO].self, "GET", "subscriptions", query: ["limit": "1"]).first
            result = last.map { Self.subscription($0, active: false) } ?? Subscription(active: false)
        }
        await remember { $0.subscription = result }
        return result
    }

    func redeem(card input: String) async throws -> Subscription {
        guard let digits = CardNumber.normalize(input) else { throw APIError.local(ErrorCode.invalidCardFormat) }
        try await api.run("POST", "cards/redeem", body: CardRedeemRequest(code: digits))
        return try await subscription()
    }

    /// Regions the plan includes, in the server's order.
    func regions() async throws -> [Region] {
        let regions = try await api.value([RegionDTO].self, "GET", "vpn/servers").filter { $0.allowed ?? true }.map {
            Region(code: $0.regionCode.lowercased(), countryCode: $0.countryCode.uppercased(), cities: $0.cities ?? [], load: $0.load)
        }
        await remember { $0.regions = regions }
        return regions
    }

    func devices() async throws -> [AccountDevice] {
        let mine = secrets.value(RegisteredDevice.self, for: .device)?.id
        return try await api.value([DeviceDTO].self, "GET", "devices").map {
            AccountDevice(id: $0.id, name: $0.name, lastUsedAt: $0.lastSeenAt ?? $0.createdAt, current: $0.id == mine)
        }
    }

    func removeDevice(id: String) async throws {
        try await api.run("DELETE", "devices/" + id)
        if secrets.value(RegisteredDevice.self, for: .device)?.id == id { secrets.remove(.device) }
    }

    /// Deletes the account. `confirmation` is the password (e-mail accounts) or a card number the
    /// account redeemed (card accounts). On success the session on this phone is over.
    func deleteAccount(confirmation: String) async throws {
        guard let user = await session.state.user else { throw APIError.local(ErrorCode.notSignedIn) }
        var body = DeleteAccountRequest()
        switch user.kind {
        case .email:
            body.password = confirmation
        case .card:
            guard let digits = CardNumber.normalize(confirmation) else { throw APIError.local(ErrorCode.invalidCardFormat) }
            body.cardCode = digits
        }
        try await api.run("POST", "profile/delete", body: body)
        await endLocally()
    }

    /// Removes this phone from the account and revokes the session (both best effort), then forgets
    /// everything stored for the account even if the server could not be reached.
    func signOut() async {
        if case .signedIn = await session.state {
            if let device = secrets.value(RegisteredDevice.self, for: .device) {
                try? await api.run("DELETE", "devices/" + device.id)
            }
            try? await api.run("POST", "auth/logout")
        }
        await endLocally()
    }

    private func endLocally() async {
        pending = nil
        secrets.remove(.device)
        secrets.remove(.deviceKey)
        local.snapshot = nil
        await session.end()
    }

    // MARK: - Stored copies

    /// What the last calls answered for the signed-in account. No network.
    func snapshot() async -> AccountSnapshot? {
        guard let id = await session.state.user?.id, let stored = local.snapshot, stored.accountId == id else { return nil }
        return stored
    }

    func remember(server: ServerInfo) async {
        await remember { $0.lastServer = server }
    }

    private func remember(_ change: (inout AccountSnapshot) -> Void) async {
        guard let id = await session.state.user?.id else { return }
        var snapshot = local.snapshot.flatMap { $0.accountId == id ? $0 : nil } ?? AccountSnapshot(accountId: id)
        change(&snapshot)
        local.snapshot = snapshot
    }

    // MARK: - Pages

    /// A page written in the Core; no session needed. 404 when it is not written.
    func page(_ page: AppPage) async throws -> PageContent {
        try await api.value(PageContent.self, "GET", "app/pages/" + page.rawValue, auth: .none)
    }

    // MARK: - VPN

    /// A configuration for this phone in `location` (AUTO or a region code). Registers the phone
    /// first if needed, asks the Core for the connection and waits until the server confirmed it.
    func vpnConfig(location: String) async throws -> VPNConfig {
        let code = RegionCode.normalize(location)
        let region = code == RegionCode.auto ? nil : code
        do {
            return try await connect(device: try await ensureDevice(), region: region)
        } catch let error as APIError where Self.isLostDevice(error) {
            // The device was removed elsewhere: register the phone again, once.
            secrets.remove(.device)
            return try await connect(device: try await ensureDevice(), region: region)
        }
    }

    /// The key this phone is registered with.
    func deviceKey() -> DeviceKeyPair? {
        secrets.value(DeviceKeyPair.self, for: .deviceKey)
    }

    private func ensureDevice() async throws -> String {
        if let stored = secrets.value(RegisteredDevice.self, for: .device), stored.publicKey == deviceKey()?.publicKey {
            return stored.id
        }
        if let running = registration { return try await running.value }
        // Its own task: a cancelled connect must not lose the id of a phone the Core registered.
        let task = Task { try await registerDevice() }
        registration = task
        defer { registration = nil }
        return try await task.value
    }

    private func registerDevice() async throws -> String {
        let account = await session.state.user?.id
        let keys = DeviceKeyPair.generate()
        let device = try await api.value(DeviceDTO.self, "POST", "devices", body: deviceRequest(publicKey: keys.publicKey))
        // Signed out meanwhile: nothing of the old account may be stored.
        guard let account = account, await session.state.user?.id == account else {
            throw APIError.local(ErrorCode.notSignedIn)
        }
        secrets.set(keys, for: .deviceKey)
        secrets.set(RegisteredDevice(id: device.id, publicKey: keys.publicKey), for: .device)
        return device.id
    }

    private func connect(device: String, region: String?) async throws -> VPNConfig {
        var connection: ConnectionDTO
        do {
            connection = try await api.value(
                ConnectionDTO.self, "POST", "vpn/connect", body: ConnectRequest(deviceId: device, regionCode: region)
            )
        } catch APIError.refused(403, ErrorCode.forbidden, let message) {
            throw APIError.refused(status: 403, code: ErrorCode.regionNotAllowed, message: message)
        }
        for attempt in 0...pollAttempts {
            if connection.status == "active" {
                guard let server = connection.server, let config = connection.config else {
                    throw APIError.unexpected(status: 200)
                }
                let info = ServerInfo(regionCode: server.regionCode, countryCode: server.countryCode, city: server.city)
                return VPNConfig(server: info, text: config.text)
            }
            guard connection.status == "provisioning", attempt < pollAttempts else { break }
            try await Task.sleep(nanoseconds: pollInterval)
            connection = try await api.value(ConnectionDTO.self, "GET", "vpn/connections/" + connection.id)
        }
        throw APIError.local(ErrorCode.connectionNotReady)
    }

    // MARK: - Internals

    /// Reads the profile with the new access token, then stores the session.
    private func startSession(_ tokens: TokenPair, email: String?) async throws -> AccountUser {
        let profile = try await api.value(ProfileDTO.self, "GET", "profile", auth: .token(tokens.accessToken))
        // Another account may have used this phone (a session that ended without sign-out).
        secrets.remove(.device)
        secrets.remove(.deviceKey)
        local.snapshot = nil
        var user = AccountUser(profile)
        await session.start(tokens, user: user)
        guard let form = pending, let email = email, form.email == email else { return user }
        pending = nil
        if user.name == nil, let name = form.name,
           let patched = try? await api.value(ProfileDTO.self, "PATCH", "profile", body: ProfilePatch(displayName: name)) {
            user = AccountUser(patched)
            await session.update(user: user)
        }
        return user
    }

    private func deviceRequest(publicKey: String) -> DeviceRequest {
        DeviceRequest(name: identity.name, platform: Self.platform, appVersion: identity.appVersion, publicKey: publicKey)
    }

    /// 404 (device gone) or 409 `conflict` (device revoked) from `POST /vpn/connect`.
    private static func isLostDevice(_ error: APIError) -> Bool {
        guard case .refused(let status, let code, _) = error else { return false }
        return status == 404 || (status == 409 && code == ErrorCode.conflict)
    }

    private static func subscription(_ dto: SubscriptionDTO, active: Bool) -> Subscription {
        Subscription(
            active: active, plan: dto.plan?.name?.nonBlank ?? dto.plan?.code, expiresAt: dto.endsAt,
            deviceLimit: dto.deviceLimit ?? 0, devicesUsed: dto.devicesUsed ?? 0
        )
    }

    private static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
