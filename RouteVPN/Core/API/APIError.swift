// SPDX-License-Identifier: MIT

import Foundation

/// Why an API call failed. Screens turn it into text in one place (`ErrorTexts`).
enum APIError: Error, Equatable {
    /// The server, or a check done on the phone before calling it (`status` 0), refused the request.
    case refused(status: Int, code: String, message: String?)

    /// No answer: no connection, DNS failure, timeout, TLS failure.
    case network

    /// An answer that does not follow the contract (unreadable body, missing error envelope).
    case unexpected(status: Int?)

    var code: String? {
        if case .refused(_, let code, _) = self { return code }
        return nil
    }

    /// A refusal made on the phone, without a request.
    static func local(_ code: String) -> APIError {
        .refused(status: 0, code: code, message: nil)
    }

    /// Maps anything a call can throw. Cancellation is not an API failure: check it before.
    static func from(_ error: Error) -> APIError {
        if let error = error as? APIError { return error }
        if error is URLError { return .network }
        return .unexpected(status: nil)
    }
}

extension Error {
    /// A cancelled task or a request cancelled with it.
    var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}

/// Error codes of the Core API, plus the ones the app produces itself (`app_…`).
enum ErrorCode {
    static let validationFailed = "validation_failed"
    static let invalidRequest = "invalid_request"
    static let unauthenticated = "unauthenticated"
    static let invalidCredentials = "invalid_credentials"
    static let invalidMFACode = "invalid_mfa_code"
    static let invalidToken = "invalid_token"
    static let invalidLoginCode = "invalid_login_code"
    static let accountSuspended = "account_suspended"
    static let forbidden = "forbidden"
    static let notFound = "not_found"
    static let conflict = "conflict"
    static let rateLimited = "rate_limited"
    static let invalidCard = "invalid_card"
    static let cardInUse = "card_in_use"
    static let subscriptionRequired = "subscription_required"
    static let deviceLimitReached = "device_limit_reached"
    static let bandwidthLimitReached = "bandwidth_limit_reached"
    static let noServerAvailable = "no_server_available"

    /// The card number is not 12 digits or fails its check digit.
    static let invalidCardFormat = "app_invalid_card_format"
    /// The call needs a signed-in session and there is none.
    static let notSignedIn = "app_not_signed_in"
    /// The account signs in with two-factor authentication (staff, resellers): not supported here.
    static let twoFactorAccount = "app_two_factor_account"
    /// `POST /vpn/connect` answered 403 `forbidden`: the region is not in the plan.
    static let regionNotAllowed = "app_region_not_allowed"
    /// The server did not confirm the connection in time, or refused it.
    static let connectionNotReady = "app_connection_not_ready"
}
