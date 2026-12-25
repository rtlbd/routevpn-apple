// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import RouteVPNCore

/// Answers requests from a closure and records them.
final class FakeTransport: HTTPTransport {
    struct Answer {
        var status = 200
        var json = ""
    }

    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let answer: (URLRequest, Int) throws -> Answer

    /// `answer` gets the request and how many requests with the same method and path came before.
    init(_ answer: @escaping (URLRequest, Int) throws -> Answer) {
        self.answer = answer
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func calls(_ route: String) -> [URLRequest] {
        requests.filter { $0.route == route }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let earlier = record(request)
        // Lets other tasks run, as a real request would.
        try await Task.sleep(nanoseconds: 2_000_000)
        let answer = try self.answer(request, earlier)
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil))
        return (Data(answer.json.utf8), response)
    }

    private func record(_ request: URLRequest) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let earlier = recorded.filter { $0.route == request.route }.count
        recorded.append(request)
        return earlier
    }
}

extension URLRequest {
    /// "POST /auth/login".
    var route: String {
        (httpMethod ?? "") + " " + (url?.path ?? "").replacingOccurrences(of: "/api/v1", with: "")
    }

    var bearer: String? {
        value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
    }

    var json: [String: Any] {
        (httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
    }
}

final class MemorySecrets: SecretStore {
    private let lock = NSLock()
    private var values: [SecretKey: Data] = [:]

    func data(for key: SecretKey) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    func set(_ data: Data, for key: SecretKey) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = data
    }

    func remove(_ key: SecretKey) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = nil
    }
}

func temporaryStore() -> LocalStore {
    let name = "test-" + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: name) else { preconditionFailure("no defaults") }
    defaults.removePersistentDomain(forName: name)
    return LocalStore(defaults: defaults)
}

/// The account layer over a fake server.
struct TestAccount {
    let transport: FakeTransport
    let secrets = MemorySecrets()
    let local = temporaryStore()
    let session: SessionManager
    let repository: AccountRepository

    init(_ answer: @escaping (URLRequest, Int) throws -> FakeTransport.Answer) {
        transport = FakeTransport(answer)
        let url = "https://api.test"
        session = SessionManager(
            store: secrets, refresh: APIClient.refresher(baseURL: url, transport: transport, userAgent: "test")
        )
        let api = APIClient(baseURL: url, transport: transport, session: session, userAgent: "test")
        repository = AccountRepository(
            api: api, session: session, secrets: secrets, local: local,
            identity: DeviceIdentity(name: "iPhone", appVersion: "1.0"), pollInterval: 1_000_000, pollAttempts: 3
        )
    }

    /// As after a restart of a signed-in app: a refresh token and no access token.
    func restoreSignedIn() async {
        secrets.set(StoredSession(refreshToken: "r0", user: AccountUser(id: "u1", kind: .email, email: "a@b.co")), for: .session)
        await repository.restoreIfNeeded()
    }
}

func failure(_ status: Int, _ code: String) -> FakeTransport.Answer {
    .init(status: status, json: #"{"error":{"code":"\#(code)","message":"m","request_id":"x"}}"#)
}

func tokens(_ number: Int) -> String {
    #"{"access_token":"a\#(number)","expires_in":900,"refresh_token":"r\#(number)"}"#
}

func assertThrows<T>(
    _ expected: APIError, file: StaticString = #filePath, line: UInt = #line, _ call: () async throws -> T
) async {
    do {
        _ = try await call()
        XCTFail("no error", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? APIError, expected, file: file, line: line)
    }
}
