// SPDX-License-Identifier: MIT

import XCTest
@testable import RouteVPNCore

final class AccountTests: XCTestCase {
    private let profile = #"{"data":{"id":"u1","kind":"email","email":"a@b.co","email_verified":true,"display_name":null}}"#
    private let connected = #"""
    {"data":{"id":"c1","status":"active","server":{"region_code":"sg","country_code":"SG","city":"Singapore"},"config":{"text":"[Interface]"}}}
    """#

    func testSignInReadsTheProfileAndStoresTheSession() async throws {
        let account = TestAccount { [profile] request, _ in
            request.route == "POST /auth/login"
                ? .init(json: #"{"data":{"mfa_required":false,"tokens":\#(tokens(1))}}"#) : .init(json: profile)
        }
        let user = try await account.repository.signIn(email: " A@B.co ", password: "secret")
        XCTAssertEqual(user, AccountUser(id: "u1", kind: .email, email: "a@b.co"))
        XCTAssertEqual(account.transport.requests[0].json["email"] as? String, "a@b.co")
        XCTAssertNil(account.transport.requests[0].bearer)
        XCTAssertEqual(account.transport.requests[1].bearer, "a1")
        XCTAssertEqual(account.secrets.value(StoredSession.self, for: .session)?.refreshToken, "r1")
        let state = await account.repository.currentState()
        XCTAssertEqual(state, .signedIn(user))
    }

    func testTwoFactorAccountIsRefused() async {
        let account = TestAccount { _, _ in .init(json: #"{"data":{"mfa_required":true,"mfa_token":"t"}}"#) }
        await assertThrows(.local(ErrorCode.twoFactorAccount)) {
            try await account.repository.signIn(email: "a@b.co", password: "secret")
        }
    }

    func testWrongPasswordNeverRefreshes() async {
        let account = TestAccount { _, _ in failure(401, "invalid_credentials") }
        await assertThrows(.refused(status: 401, code: "invalid_credentials", message: "m")) {
            try await account.repository.signIn(email: "a@b.co", password: "secret")
        }
        XCTAssertEqual(account.transport.requests.count, 1)
    }

    func testRequestsAtOnceShareOneRefresh() async throws {
        let account = TestAccount { [profile] request, _ in
            switch request.route {
            case "POST /auth/refresh": return .init(json: #"{"data":\#(tokens(1))}"#)
            case "GET /profile": return .init(json: profile)
            default: return .init(json: #"{"data":[]}"#)
            }
        }
        await account.restoreSignedIn()
        let repository = account.repository
        async let first = repository.refreshProfile()
        async let second = repository.regions()
        async let third = repository.devices()
        _ = try await (first, second, third)
        XCTAssertEqual(account.transport.calls("POST /auth/refresh").count, 1)
        XCTAssertEqual(account.transport.calls("POST /auth/refresh").first?.json["refresh_token"] as? String, "r0")
        XCTAssertEqual(account.secrets.value(StoredSession.self, for: .session)?.refreshToken, "r1")
    }

    func testExpiredTokenIsRefreshedOnceAndTheRequestRepeated() async throws {
        let account = TestAccount { [profile] request, earlier in
            if request.route == "POST /auth/refresh" { return .init(json: #"{"data":\#(tokens(earlier + 1))}"#) }
            return request.bearer == "a1" ? failure(401, "unauthenticated") : .init(json: profile)
        }
        await account.restoreSignedIn()
        try await account.repository.refreshProfile()
        XCTAssertEqual(account.transport.calls("GET /profile").map(\.bearer), ["a1", "a2"])
    }

    func testRejectedRefreshSignsOutAndLostConnectionDoesNot() async {
        let rejected = TestAccount { _, _ in failure(401, "invalid_token") }
        await rejected.restoreSignedIn()
        await assertThrows(.local(ErrorCode.notSignedIn)) { try await rejected.repository.regions() }
        var state = await rejected.repository.currentState()
        XCTAssertEqual(state, .signedOut)
        XCTAssertNil(rejected.secrets.data(for: .session))

        let offline = TestAccount { _, _ in throw URLError(.notConnectedToInternet) }
        await offline.restoreSignedIn()
        await assertThrows(.network) { try await offline.repository.regions() }
        state = await offline.repository.currentState()
        XCTAssertNotNil(state.user)
    }

    func testLostConnectionRepeatsOnlyReads() async throws {
        let account = TestAccount { request, earlier in
            if request.route == "POST /auth/refresh" { return .init(json: #"{"data":\#(tokens(1))}"#) }
            if earlier == 0 { throw URLError(.networkConnectionLost) }
            return .init(json: #"{"data":[]}"#)
        }
        await account.restoreSignedIn()
        _ = try await account.repository.regions()
        XCTAssertEqual(account.transport.calls("GET /vpn/servers").count, 2)
        await assertThrows(.network) { try await account.repository.redeem(card: InputTests.card) }
        XCTAssertEqual(account.transport.calls("POST /cards/redeem").count, 1)
    }

    func testNoCurrentSubscriptionShowsTheLastOne() async throws {
        let account = TestAccount { request, _ in
            switch request.route {
            case "POST /auth/refresh": return .init(json: #"{"data":\#(tokens(1))}"#)
            case "GET /subscriptions/current": return .init(json: #"{"data":null}"#)
            default:
                XCTAssertEqual(request.url?.query, "limit=1")
                return .init(json: #"{"data":[{"id":"s","status":"expired","plan":{"code":"monthly"},"device_limit":3,"ends_at":"2026-01-01T00:00:00Z"}]}"#)
            }
        }
        await account.restoreSignedIn()
        let expected = Subscription(active: false, plan: "monthly", expiresAt: "2026-01-01T00:00:00Z", deviceLimit: 3)
        let plan = try await account.repository.subscription()
        XCTAssertEqual(plan, expected)
        let stored = await account.repository.snapshot()
        XCTAssertEqual(stored?.subscription, expected)
    }

    func testFirstConnectRegistersThePhoneAndWaitsForTheServer() async throws {
        let account = TestAccount { [connected] request, earlier in
            switch request.route {
            case "POST /auth/refresh": return .init(json: #"{"data":\#(tokens(1))}"#)
            case "POST /devices": return .init(status: 201, json: #"{"data":{"id":"d1","name":"iPhone"}}"#)
            case "GET /vpn/connections/c1" where earlier == 1: return .init(json: connected)
            default: return .init(status: 202, json: #"{"data":{"id":"c1","status":"provisioning"}}"#)
            }
        }
        await account.restoreSignedIn()
        let config = try await account.repository.vpnConfig(location: "auto")
        XCTAssertEqual(config.server, ServerInfo(regionCode: "sg", countryCode: "SG", city: "Singapore"))
        let registration = try XCTUnwrap(account.transport.calls("POST /devices").first?.json)
        let key = await account.repository.deviceKey()
        XCTAssertEqual(registration["platform"] as? String, "ios")
        XCTAssertEqual(registration["public_key"] as? String, key?.publicKey)
        XCTAssertEqual(Set(registration.keys), ["name", "platform", "app_version", "public_key"])
        XCTAssertEqual(account.transport.calls("POST /vpn/connect").first.map { Set($0.json.keys) }, ["device_id"])

        _ = try await account.repository.vpnConfig(location: "SG")
        XCTAssertEqual(account.transport.calls("POST /devices").count, 1)
        XCTAssertEqual(account.transport.calls("POST /vpn/connect").last?.json["region_code"] as? String, "sg")
    }

    func testRemovedDeviceIsRegisteredAgainOnce() async throws {
        let account = TestAccount { [connected] request, earlier in
            switch request.route {
            case "POST /auth/refresh": return .init(json: #"{"data":\#(tokens(1))}"#)
            case "POST /devices": return .init(status: 201, json: #"{"data":{"id":"d\#(earlier)","name":"iPhone"}}"#)
            default: return earlier == 0 ? failure(404, "not_found") : .init(json: connected)
            }
        }
        await account.restoreSignedIn()
        _ = try await account.repository.vpnConfig(location: "auto")
        XCTAssertEqual(account.transport.calls("POST /vpn/connect").map { $0.json["device_id"] as? String }, ["d0", "d1"])
    }

    func testServerThatNeverConfirmsAndRegionOutsideThePlan() async {
        let account = TestAccount { request, _ in
            switch request.route {
            case "POST /auth/refresh": return .init(json: #"{"data":\#(tokens(1))}"#)
            case "POST /devices": return .init(status: 201, json: #"{"data":{"id":"d1","name":"iPhone"}}"#)
            default:
                if request.json["region_code"] != nil { return failure(403, "forbidden") }
                return .init(json: #"{"data":{"id":"c1","status":"provisioning"}}"#)
            }
        }
        await account.restoreSignedIn()
        await assertThrows(.local(ErrorCode.connectionNotReady)) { try await account.repository.vpnConfig(location: "auto") }
        await assertThrows(.refused(status: 403, code: ErrorCode.regionNotAllowed, message: "m")) {
            try await account.repository.vpnConfig(location: "us")
        }
    }

    func testCardSignInRegistersThePhone() async throws {
        let account = TestAccount { request, _ in
            if request.route == "POST /cards/activate" {
                return .init(json: #"{"data":{"tokens":\#(tokens(1)),"device":{"id":"d1","name":"iPhone"},"rebound":false}}"#)
            }
            return .init(json: #"{"data":{"id":"u2","kind":"card","card_last4":"9018"}}"#)
        }
        await assertThrows(.local(ErrorCode.invalidCardFormat)) { try await account.repository.signIn(card: "1234") }
        XCTAssertTrue(account.transport.requests.isEmpty)
        let user = try await account.repository.signIn(card: "1234 5678 9018")
        XCTAssertEqual(user, AccountUser(id: "u2", kind: .card, cardLast4: "9018"))
        let key = await account.repository.deviceKey()
        XCTAssertEqual(account.secrets.value(RegisteredDevice.self, for: .device), RegisteredDevice(id: "d1", publicKey: key?.publicKey ?? ""))
    }

    func testRegistrationNameAndPasswordFollowTheCode() async throws {
        let account = TestAccount { [profile] request, _ in
            switch request.route {
            case "POST /auth/register": return .init(status: 202, json: #"{"data":{}}"#)
            case "POST /auth/verify-email/code": return .init(json: #"{"data":\#(tokens(1))}"#)
            case "PATCH /profile": return .init(json: #"{"data":{"id":"u1","kind":"email","email":"a@b.co","display_name":"Rahim"}}"#)
            default: return .init(json: profile)
            }
        }
        try await account.repository.register(email: "a@b.co", password: "a long password", name: " Rahim ")
        let user = try await account.repository.verifyEmail(email: "a@b.co", code: "123456")
        XCTAssertEqual(user?.name, "Rahim")
        XCTAssertEqual(account.transport.calls("POST /auth/verify-email/code").first?.json["password"] as? String, "a long password")
        XCTAssertEqual(account.transport.calls("PATCH /profile").first?.json["display_name"] as? String, "Rahim")
    }

    func testSignOutForgetsEverythingEvenOffline() async {
        let account = TestAccount { _, _ in throw URLError(.timedOut) }
        await account.restoreSignedIn()
        account.secrets.set(RegisteredDevice(id: "d1", publicKey: "k"), for: .device)
        account.secrets.set(DeviceKeyPair.generate(), for: .deviceKey)
        account.local.snapshot = AccountSnapshot(accountId: "u1")
        await account.repository.signOut()
        for key in SecretKey.allCases { XCTAssertNil(account.secrets.data(for: key), key.rawValue) }
        XCTAssertNil(account.local.snapshot)
        let state = await account.repository.currentState()
        XCTAssertEqual(state, .signedOut)
    }
}
