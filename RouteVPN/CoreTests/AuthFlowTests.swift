// SPDX-License-Identifier: MIT

import XCTest
@testable import RouteVPNCore

private final class FakeAuth: AuthBackend {
    var found = IdentifyResponse(exists: true, emailVerified: true)
    var error: APIError?
    var verified: AccountUser?
    var calls: [String] = []

    private func call(_ name: String) throws {
        calls.append(name)
        if let error = error { throw error }
    }

    func identify(email: String) async throws -> IdentifyResponse {
        try call("identify " + email)
        return found
    }

    func signIn(email: String, password: String) async throws -> AccountUser {
        try call("signIn " + email)
        return AccountUser(id: "u", kind: .email)
    }

    func signIn(card input: String) async throws -> AccountUser {
        try call("card")
        return AccountUser(id: "u", kind: .card)
    }

    func register(email: String, password: String, name: String) async throws { try call("register " + email) }
    func rememberRegistration(email: String, password: String, name: String) async { calls.append("remember " + email) }

    func verifyEmail(email: String, code: String) async throws -> AccountUser? {
        try call("verify " + code)
        return verified
    }

    func resendCode(email: String, purpose: CodePurpose) async throws { try call("resend " + purpose.rawValue) }
    func forgotPassword(email: String) async throws { try call("forgot " + email) }
    func resetPassword(email: String, code: String, newPassword: String) async throws { try call("reset " + code) }
}

@MainActor
final class AuthFlowTests: XCTestCase {
    private var backend = FakeAuth()
    private var date = Date(timeIntervalSince1970: 1000)

    private func makeFlow() -> AuthFlow {
        backend = FakeAuth()
        return AuthFlow(backend: backend, now: { [unowned self] in self.date })
    }

    func testEmailLeadsToTheRightScreen() async {
        let flow = makeFlow()
        await flow.submit(identifier: "a@b.co")
        XCTAssertEqual(flow.screen, .password(email: "a@b.co"))

        flow.back()
        backend.found = IdentifyResponse(exists: false, emailVerified: nil)
        await flow.submit(identifier: "new@b.co")
        XCTAssertEqual(flow.screen, .register(email: "new@b.co"))

        flow.back()
        backend.found = IdentifyResponse(exists: true, emailVerified: false)
        await flow.submit(identifier: "a@b.co")
        XCTAssertEqual(flow.screen, .verifyEmail(email: "a@b.co"))
        XCTAssertEqual(backend.calls.last, "resend verify_email")
        XCTAssertEqual(flow.resendSecondsLeft(at: date), 60)
    }

    func testBadCardNumberNeverReachesTheServer() async {
        let flow = makeFlow()
        await flow.submit(identifier: "1234 5678 9012")
        XCTAssertEqual(flow.errors, [.identifier: .api(.local(ErrorCode.invalidCardFormat))])
        XCTAssertEqual(backend.calls, [])
    }

    func testWrongPasswordIsShownOnTheField() async {
        let flow = makeFlow()
        await flow.submit(identifier: "a@b.co")
        backend.error = .refused(status: 401, code: ErrorCode.invalidCredentials, message: nil)
        await flow.submit(password: "x")
        XCTAssertNotNil(flow.errors[.password])
        backend.error = .network
        await flow.submit(password: "x")
        XCTAssertEqual(flow.errors, [.general: .api(.network)])
        XCTAssertFalse(flow.busy)
    }

    func testRegistrationChecksEveryFieldAndANewAddress() async {
        let flow = makeFlow()
        flow.openRegister()
        await flow.submitRegistration(name: "", email: "x", password: "short", confirmation: "")
        XCTAssertEqual(Set(flow.errors.keys), [.name, .email, .password, .confirm])
        XCTAssertEqual(backend.calls, [])

        await flow.submitRegistration(name: "R", email: "a@b.co", password: "a long password", confirmation: "a long password")
        XCTAssertEqual(flow.screen, .password(email: "a@b.co"))
        XCTAssertEqual(flow.notice, .emailHasAccount)

        flow.back()
        flow.openRegister()
        backend.found = IdentifyResponse(exists: false, emailVerified: nil)
        await flow.submitRegistration(name: "R", email: "n@b.co", password: "a long password", confirmation: "a long password")
        XCTAssertEqual(flow.screen, .verifyEmail(email: "n@b.co"))
        XCTAssertEqual(backend.calls.last, "register n@b.co")
    }

    func testConfirmedAccountWithoutTokensSignsInWithItsPassword() async {
        let flow = makeFlow()
        backend.found = IdentifyResponse(exists: true, emailVerified: false)
        await flow.submit(identifier: "a@b.co")
        await flow.submit(code: "12")
        XCTAssertEqual(flow.errors, [.code: .invalid(.codeInvalid)])
        backend.error = .refused(status: 400, code: ErrorCode.invalidLoginCode, message: nil)
        await flow.submit(code: "123456")
        XCTAssertNotNil(flow.errors[.code])
        XCTAssertEqual(flow.screen, .verifyEmail(email: "a@b.co"))
        backend.error = nil
        await flow.submit(code: "123456")
        XCTAssertEqual(flow.screen, .password(email: "a@b.co"))
        XCTAssertEqual(flow.notice, .emailConfirmed)
    }

    func testSignedInByCodeStaysOnTheScreen() async {
        let flow = makeFlow()
        backend.found = IdentifyResponse(exists: true, emailVerified: false)
        await flow.submit(identifier: "a@b.co")
        backend.verified = AccountUser(id: "u", kind: .email)
        await flow.submit(code: "123456")
        XCTAssertEqual(flow.screen, .verifyEmail(email: "a@b.co"))
        XCTAssertTrue(flow.errors.isEmpty)
    }

    func testResetGoesBackToThePassword() async {
        let flow = makeFlow()
        await flow.submit(identifier: "a@b.co")
        flow.openForgot()
        await flow.submitForgot(email: "a@b.co")
        XCTAssertEqual(flow.screen, .reset(email: "a@b.co"))
        await flow.resendCode()
        XCTAssertEqual(backend.calls.last, "forgot a@b.co", "too early")
        date += 60
        await flow.resendCode()
        XCTAssertEqual(backend.calls.last, "resend reset_password")
        XCTAssertEqual(flow.notice, .codeSent)
        await flow.submitReset(code: "123456", password: "a long password", confirmation: "a long password")
        XCTAssertEqual(flow.screen, .password(email: "a@b.co"))
        XCTAssertEqual(flow.notice, .passwordChanged)
        flow.back()
        XCTAssertEqual(flow.screen, .identify(prefill: "a@b.co"))
        XCTAssertFalse(flow.canGoBack)
    }
}
