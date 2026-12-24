// SPDX-License-Identifier: MIT

import Foundation

/// Sends one HTTP request. `URLSessionTransport` in the app, a fake in tests.
protocol HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// How a request is authorised.
enum APIAuth {
    /// Public requests: never carry the access token and never end the session.
    case none
    /// The signed-in session's access token, refreshed when it is missing or refused.
    case session
    /// The access token of a sign-in that is not stored yet.
    case token(String)
}

/// The RouteVPN Core API client: builds requests, adds tokens, reads the envelopes.
final class APIClient {
    /// The API origin; `/api/v1/` is appended.
    static let productionURL = "https://api.rtlbd.com"

    private let baseURL: String
    private let transport: HTTPTransport
    private let session: SessionManager
    private let userAgent: String

    init(baseURL: String, transport: HTTPTransport, session: SessionManager, userAgent: String) {
        self.baseURL = baseURL
        self.transport = transport
        self.session = session
        self.userAgent = userAgent
    }

    /// The `data` of a successful answer.
    func value<T: Decodable>(
        _ type: T.Type, _ method: String, _ path: String, query: [String: String] = [:],
        body: Encodable? = nil, auth: APIAuth = .session
    ) async throws -> T {
        let (data, status) = try await response(method, path, query: query, body: body, auth: auth)
        return try Self.decode(type, from: data, status: status)
    }

    /// A call whose answer has no content the app reads.
    func run(_ method: String, _ path: String, body: Encodable? = nil, auth: APIAuth = .session) async throws {
        _ = try await response(method, path, body: body, auth: auth)
    }

    /// The body and status of a 2xx answer; every other outcome is thrown as `APIError`.
    func response(
        _ method: String, _ path: String, query: [String: String] = [:],
        body: Encodable? = nil, auth: APIAuth = .session
    ) async throws -> (Data, Int) {
        var request = try Self.request(
            baseURL: baseURL, method, path, query: query, body: body, userAgent: userAgent
        )
        switch auth {
        case .none:
            return try await Self.send(request, transport)
        case .token(let token):
            request.setBearer(token)
            return try await Self.send(request, transport)
        case .session:
            let token = try await session.accessToken(replacing: nil)
            request.setBearer(token)
            do {
                return try await Self.send(request, transport)
            } catch APIError.refused(401, let code, _) where code != ErrorCode.invalidCredentials && code != ErrorCode.invalidMFACode {
                // A refused confirmation (wrong password) is not about the token; everything else is.
                request.setBearer(try await session.accessToken(replacing: token))
                return try await Self.send(request, transport)
            }
        }
    }

    /// Exchanges a refresh token for a new pair, for `SessionManager`.
    static func refresher(
        baseURL: String, transport: HTTPTransport, userAgent: String
    ) -> (String) async -> RefreshResult {
        return { refreshToken in
            do {
                let request = try request(
                    baseURL: baseURL, "POST", "auth/refresh", query: [:],
                    body: RefreshRequest(refreshToken: refreshToken), userAgent: userAgent
                )
                let (data, status) = try await send(request, transport)
                return .refreshed(try decode(TokenPair.self, from: data, status: status))
            } catch let error as APIError {
                if case .refused(let status, _, _) = error, status == 401 || status == 403 { return .rejected }
                return .failed(error)
            } catch {
                return .failed(APIError.from(error))
            }
        }
    }

    // MARK: - Internals

    private static func request(
        baseURL: String, _ method: String, _ path: String, query: [String: String],
        body: Encodable?, userAgent: String
    ) throws -> URLRequest {
        guard var components = URLComponents(string: baseURL + "/api/v1/" + path) else {
            throw APIError.unexpected(status: nil)
        }
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { throw APIError.unexpected(status: nil) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let body = body {
            request.httpBody = try APICoding.encoder().encode(AnyEncodable(body))
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private static func send(_ request: URLRequest, _ transport: HTTPTransport) async throws -> (Data, Int) {
        let (data, response) = try await sendRetryingLostGet(request, transport)
        let status = response.statusCode
        guard !(200..<300).contains(status) else { return (data, status) }
        if let error = try? APICoding.decoder().decode(ErrorEnvelope.self, from: data).error {
            throw APIError.refused(status: status, code: error.code, message: error.message)
        }
        throw APIError.unexpected(status: status)
    }

    /// A `GET` that lost its connection (the network or the tunnel just changed) is sent once more.
    /// Never for other methods: the server may have acted on them.
    private static func sendRetryingLostGet(
        _ request: URLRequest, _ transport: HTTPTransport
    ) async throws -> (Data, HTTPURLResponse) {
        do {
            do {
                return try await transport.send(request)
            } catch let error as URLError where error.code == .networkConnectionLost && request.httpMethod == "GET" {
                return try await transport.send(request)
            }
        } catch {
            if error.isCancellation { throw CancellationError() }
            throw APIError.from(error)
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data, status: Int) throws -> T {
        do {
            return try APICoding.decoder().decode(Envelope<T>.self, from: data).data
        } catch {
            throw APIError.unexpected(status: status)
        }
    }
}

private extension URLRequest {
    mutating func setBearer(_ token: String) {
        setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    }
}

/// Lets a request body be passed as `Encodable` without generics at every call.
private struct AnyEncodable: Encodable {
    private let encodeValue: (Encoder) throws -> Void

    init(_ value: Encodable) {
        encodeValue = value.encode
    }

    func encode(to encoder: Encoder) throws {
        try encodeValue(encoder)
    }
}
