// SPDX-License-Identifier: MIT

import Foundation

enum AccountKind: String, Codable {
    case email
    case card
}

/// The signed-in account as the app shows it. Contains no credential.
struct AccountUser: Codable, Equatable {
    let id: String
    let kind: AccountKind
    var email: String?
    var name: String?
    var cardLast4: String?

    init(id: String, kind: AccountKind, email: String? = nil, name: String? = nil, cardLast4: String? = nil) {
        self.id = id
        self.kind = kind
        self.email = email
        self.name = name
        self.cardLast4 = cardLast4
    }

    init(_ profile: ProfileDTO) {
        let isCard = profile.kind == "card"
        self.init(
            id: profile.id,
            kind: isCard ? .card : .email,
            email: isCard ? nil : profile.email?.nonBlank,
            name: profile.displayName?.nonBlank,
            cardLast4: profile.cardLast4
        )
    }
}

/// What is kept on the phone between launches. The access token is never stored.
struct StoredSession: Codable, Equatable {
    let refreshToken: String
    var user: AccountUser
}

enum SessionState: Equatable {
    /// Before the stored session has been read.
    case unknown
    case signedOut
    case signedIn(AccountUser)

    var user: AccountUser? {
        if case .signedIn(let user) = self { return user }
        return nil
    }
}

/// Result of one refresh attempt.
enum RefreshResult {
    case refreshed(TokenPair)
    /// The server refused the refresh token (expired, revoked or reused): the session is over.
    case rejected
    /// No usable answer: keep the session and let the caller's request fail.
    case failed(APIError)
}

/// Owns the session: the access token (memory only), the refresh token and user (`SecretStore`).
///
/// Refresh tokens rotate, so only one refresh runs at a time and every request that needs a new
/// token waits for it. The refresh runs in its own task: a screen that goes away and cancels its
/// request must not lose the new token.
actor SessionManager {
    private let store: SecretStore
    private let refresh: (String) async -> RefreshResult
    private var session: StoredSession?
    private var accessToken: String?
    private var refreshing: Task<RefreshResult, Never>?
    private var observers: [UUID: AsyncStream<SessionState>.Continuation] = [:]
    private(set) var state: SessionState = .unknown

    init(store: SecretStore, refresh: @escaping (String) async -> RefreshResult) {
        self.store = store
        self.refresh = refresh
    }

    /// Reads the stored session, unless this process already knows it.
    func restoreIfNeeded() {
        guard state == .unknown else { return }
        session = store.value(StoredSession.self, for: .session)
        publish(session.map { .signedIn($0.user) } ?? .signedOut)
    }

    /// Starts a session from a sign-in answer and the account it signed in.
    func start(_ pair: TokenPair, user: AccountUser) {
        session = StoredSession(refreshToken: pair.refreshToken, user: user)
        accessToken = pair.accessToken
        store.set(session, for: .session)
        publish(.signedIn(user))
    }

    /// Replaces the account details of the running session.
    func update(user: AccountUser) {
        guard var current = session, current.user.id == user.id else { return }
        current.user = user
        session = current
        store.set(current, for: .session)
        publish(.signedIn(user))
    }

    /// Forgets both tokens and the stored session.
    func end() {
        session = nil
        accessToken = nil
        store.remove(.session)
        publish(.signedOut)
    }

    /// An access token newer than `stale` (nil: any). Throws `notSignedIn` without a session, and
    /// the refresh's own failure when it got no usable answer.
    func accessToken(replacing stale: String?) async throws -> String {
        if let token = accessToken, token != stale { return token }
        guard let used = session?.refreshToken else { throw APIError.local(ErrorCode.notSignedIn) }
        let task: Task<RefreshResult, Never>
        if let running = refreshing {
            task = running
        } else {
            let refresh = self.refresh
            task = Task { await refresh(used) }
            refreshing = task
        }
        let result = await task.value
        apply(result, for: used, from: task)
        switch result {
        case .refreshed:
            guard let token = accessToken, token != stale else { throw APIError.local(ErrorCode.notSignedIn) }
            return token
        case .rejected:
            throw APIError.local(ErrorCode.notSignedIn)
        case .failed(let error):
            throw error
        }
    }

    /// The first waiter applies the result; it is dropped if the session changed meanwhile (sign-out).
    private func apply(_ result: RefreshResult, for used: String, from task: Task<RefreshResult, Never>) {
        guard refreshing == task else { return }
        refreshing = nil
        guard var current = session, current.refreshToken == used else { return }
        switch result {
        case .refreshed(let pair):
            current = StoredSession(refreshToken: pair.refreshToken, user: current.user)
            session = current
            accessToken = pair.accessToken
            store.set(current, for: .session)
        case .rejected:
            end()
        case .failed:
            break
        }
    }

    /// The current state and every change after it.
    func states() -> AsyncStream<SessionState> {
        let id = UUID()
        return AsyncStream { continuation in
            observers[id] = continuation
            continuation.yield(state)
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeObserver(id) }
            }
        }
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    private func publish(_ new: SessionState) {
        guard state != new else { return }
        state = new
        observers.values.forEach { $0.yield(new) }
    }
}

extension String {
    /// Trimmed, or nil when nothing is left.
    var nonBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
