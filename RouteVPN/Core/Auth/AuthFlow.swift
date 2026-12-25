// SPDX-License-Identifier: MIT

import Combine
import Foundation

/// The calls the sign-in screens make: `AccountRepository` in the app, a fake in tests.
protocol AuthBackend {
    func identify(email: String) async throws -> IdentifyResponse
    func signIn(email: String, password: String) async throws -> AccountUser
    func signIn(card input: String) async throws -> AccountUser
    func register(email: String, password: String, name: String) async throws
    func rememberRegistration(email: String, password: String, name: String) async
    func verifyEmail(email: String, code: String) async throws -> AccountUser?
    func resendCode(email: String, purpose: CodePurpose) async throws
    func forgotPassword(email: String) async throws
    func resetPassword(email: String, code: String, newPassword: String) async throws
}

extension AccountRepository: AuthBackend {}

/// One sign-in screen. Holds no password, code or card number.
enum AuthScreen: Equatable, Hashable {
    /// Email or card number. `prefill` is an email to put in the field.
    case identify(prefill: String)
    case password(email: String)
    /// `email` is empty when opened with "Sign up".
    case register(email: String)
    case verifyEmail(email: String)
    case forgot(email: String)
    case reset(email: String)

    var email: String {
        switch self {
        case .identify(let email), .password(let email), .register(let email),
             .verifyEmail(let email), .forgot(let email), .reset(let email):
            return email
        }
    }
}

/// The field an error belongs to; `general` errors are shown above the main button.
enum AuthField: Hashable {
    case identifier, name, email, password, confirm, code, general
}

enum AuthError: Equatable {
    case invalid(InputProblem)
    case api(APIError)
}

/// Information (not an error) shown on a screen.
enum AuthNotice: String, CaseIterable {
    /// The server ended the session; the VPN may still be running.
    case sessionExpired = "session_expired"
    case accountDeleted = "account_deleted"
    case codeSent = "code_sent"
    case emailHasAccount = "email_has_account"
    case passwordChanged = "password_changed"
    case emailConfirmed = "email_confirmed"
}

/// The two-step sign-in and its side paths (registration, e-mailed code, password reset):
/// validation before any request, one request at a time, error codes to screens and fields.
/// Passwords, codes and card numbers go straight to `backend` and are never kept or logged.
@MainActor
final class AuthFlow: ObservableObject {
    static let resendInterval: TimeInterval = 60

    @Published private(set) var screen: AuthScreen
    /// A request is running: buttons are disabled.
    @Published private(set) var busy = false
    @Published private(set) var errors: [AuthField: AuthError] = [:]
    @Published private(set) var notice: AuthNotice?
    /// When the last code was sent, for the "Resend code in 0:42" countdown.
    @Published private(set) var codeSentAt: Date?

    private let backend: AuthBackend
    private let now: () -> Date
    private var stack: [AuthScreen]

    /// Changes with every screen, so a late answer for a screen the user left is dropped.
    private var generation = 0

    init(backend: AuthBackend, notice: AuthNotice? = nil, now: @escaping () -> Date = Date.init) {
        self.backend = backend
        self.now = now
        self.notice = notice
        stack = [.identify(prefill: "")]
        screen = stack[0]
    }

    var canGoBack: Bool { stack.count > 1 }

    // MARK: - Step 1

    func submit(identifier input: String) async {
        guard case .identify = screen, !busy else { return }
        switch AuthValidator.identifier(input) {
        case .invalid(let problem):
            errors = [.identifier: .invalid(problem)]
        case .card(_, valid: false):
            errors = [.identifier: .api(.local(ErrorCode.invalidCardFormat))]
        case .card(let number, valid: true):
            // Success ends the flow: the app follows the session state.
            _ = await request(errorField: .identifier) { try await self.backend.signIn(card: number) }
        case .email(let email):
            guard let found = await request(errorField: .identifier, { try await self.backend.identify(email: email) }) else { return }
            if !found.exists {
                push(.register(email: email))
            } else if found.emailVerified == true {
                push(.password(email: email))
            } else {
                await openVerification(email)
            }
        }
    }

    func openRegister() {
        guard case .identify = screen, !busy else { return }
        push(.register(email: ""))
    }

    // MARK: - Password

    func submit(password: String) async {
        guard case .password(let email) = screen, !busy else { return }
        guard !password.isEmpty else {
            errors = [.password: .invalid(.passwordEmpty)]
            return
        }
        _ = await request(errorField: { $0.code == ErrorCode.invalidCredentials ? .password : .general }, {
            try await self.backend.signIn(email: email, password: password)
        })
    }

    func openForgot() {
        guard case .password(let email) = screen, !busy else { return }
        push(.forgot(email: email))
    }

    // MARK: - Registration and e-mailed code

    func submitRegistration(name: String, email: String, password: String, confirmation: String) async {
        guard case .register(let checked) = screen, !busy else { return }
        var found: [AuthField: AuthError] = [:]
        found[.name] = AuthValidator.nameProblem(name).map { .invalid($0) }
        found[.password] = AuthValidator.newPasswordProblem(password).map { .invalid($0) }
        if password != confirmation { found[.confirm] = .invalid(.passwordMismatch) }
        guard let address = AuthValidator.email(email) else {
            found[.email] = .invalid(.emailInvalid)
            errors = found
            return
        }
        errors = found
        guard found.isEmpty else { return }
        // Step 1 already asked about its own address. Any other one is checked first: for an address
        // with an account the Core answers "accepted" but e-mails no code.
        if address != checked {
            guard let known = await request(errorField: .general, { try await self.backend.identify(email: address) }) else { return }
            if known.exists && known.emailVerified == true {
                openPassword(address, notice: .emailHasAccount)
                return
            }
            if known.exists {
                // The code then sets the password typed here, as after a first registration.
                await backend.rememberRegistration(email: address, password: password, name: name)
                await openVerification(address)
                return
            }
        }
        let sent: Void? = await request(errorField: .general) {
            try await self.backend.register(email: address, password: password, name: name)
        }
        if sent != nil { push(.verifyEmail(email: address), codeSentAt: now()) }
    }

    func submit(code input: String) async {
        guard case .verifyEmail(let email) = screen, !busy else { return }
        guard let code = AuthValidator.code(input) else {
            errors = [.code: .invalid(.codeInvalid)]
            return
        }
        let result: AccountUser?? = await request(errorField: Self.codeField) {
            try await self.backend.verifyEmail(email: email, code: code)
        }
        if case .some(.none) = result { openPassword(email, notice: .emailConfirmed) }
    }

    /// Seconds until "Resend code" works again; 0 when it does.
    func resendSecondsLeft(at date: Date) -> Int {
        guard let sentAt = codeSentAt else { return 0 }
        return max(0, Int((Self.resendInterval - date.timeIntervalSince(sentAt)).rounded(.up)))
    }

    func resendCode() async {
        let purpose: CodePurpose
        switch screen {
        case .verifyEmail: purpose = .verifyEmail
        case .reset: purpose = .resetPassword
        default: return
        }
        guard !busy, resendSecondsLeft(at: now()) == 0 else { return }
        let email = screen.email
        let sent: Void? = await request(errorField: .general) {
            try await self.backend.resendCode(email: email, purpose: purpose)
        }
        if sent != nil {
            codeSentAt = now()
            notice = .codeSent
        }
    }

    // MARK: - Password reset

    func submitForgot(email input: String) async {
        guard case .forgot = screen, !busy else { return }
        guard let email = AuthValidator.email(input) else {
            errors = [.email: .invalid(.emailInvalid)]
            return
        }
        let sent: Void? = await request(errorField: .general) { try await self.backend.forgotPassword(email: email) }
        if sent != nil { push(.reset(email: email), codeSentAt: now()) }
    }

    func submitReset(code input: String, password: String, confirmation: String) async {
        guard case .reset(let email) = screen, !busy else { return }
        var found: [AuthField: AuthError] = [:]
        found[.password] = AuthValidator.newPasswordProblem(password).map { .invalid($0) }
        if password != confirmation { found[.confirm] = .invalid(.passwordMismatch) }
        let code = AuthValidator.code(input)
        if code == nil { found[.code] = .invalid(.codeInvalid) }
        errors = found
        guard let digits = code, found.isEmpty else { return }
        let saved: Void? = await request(errorField: Self.codeField) {
            try await self.backend.resetPassword(email: email, code: digits, newPassword: password)
        }
        if saved != nil { openPassword(email, notice: .passwordChanged) }
    }

    // MARK: - Navigation

    /// "Change" and "Log in" links: back to step 1 with the email filled in.
    func changeEmail() {
        reset(to: [.identify(prefill: screen.email)])
    }

    func back() {
        guard canGoBack else { return }
        stack.removeLast()
        show()
    }

    /// The user typed in `field`: its error goes away.
    func clearError(_ field: AuthField) {
        if errors[field] != nil { errors[field] = nil }
    }

    // MARK: - Internals

    private func openPassword(_ email: String, notice: AuthNotice) {
        reset(to: [.identify(prefill: email), .password(email: email)])
        self.notice = notice
    }

    /// The code screen opens even if sending fails; "Resend code" then works at once.
    private func openVerification(_ email: String) async {
        let shown = generation
        let sent: Void? = await request(errorField: .general) {
            try await self.backend.resendCode(email: email, purpose: .verifyEmail)
        }
        guard generation == shown else { return }
        let failure = errors
        push(.verifyEmail(email: email), codeSentAt: sent == nil ? nil : now())
        errors = failure
    }

    private static func codeField(_ error: APIError) -> AuthField {
        error.code == ErrorCode.invalidLoginCode ? .code : .general
    }

    private func request<T>(errorField: AuthField, _ call: @escaping () async throws -> T) async -> T? {
        await request(errorField: { _ in errorField }, call)
    }

    /// Runs one request with the buttons disabled. Nil when it failed (the error is shown) or the
    /// user left the screen meanwhile.
    private func request<T>(errorField: (APIError) -> AuthField, _ call: @escaping () async throws -> T) async -> T? {
        let shown = generation
        busy = true
        errors = [:]
        notice = nil
        do {
            let value = try await call()
            guard generation == shown else { return nil }
            busy = false
            return value
        } catch {
            guard generation == shown else { return nil }
            busy = false
            if !error.isCancellation {
                let failure = APIError.from(error)
                errors = [errorField(failure): .api(failure)]
            }
            return nil
        }
    }

    private func push(_ next: AuthScreen, codeSentAt: Date? = nil) {
        stack.append(next)
        show()
        self.codeSentAt = codeSentAt
    }

    private func reset(to screens: [AuthScreen]) {
        stack = screens
        show()
    }

    private func show() {
        generation += 1
        busy = false
        errors = [:]
        notice = nil
        codeSentAt = nil
        screen = stack[stack.count - 1]
    }
}
