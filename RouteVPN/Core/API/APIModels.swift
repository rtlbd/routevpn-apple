// SPDX-License-Identifier: MIT

import Foundation

// Request and response bodies of the RouteVPN Core API (`/api/v1`). Only the fields the app uses
// are declared. The Core refuses unknown fields in requests, so request types contain exactly the
// documented ones, and optional ones are left out when nil. JSON names are the snake_case form of
// the property names (see `APICoding`). Never print these values: many carry tokens, passwords,
// card numbers or tunnel configurations.

enum APICoding {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }
}

/// Every successful Core response is `{"data": …}`.
struct Envelope<T: Decodable>: Decodable {
    let data: T
}

struct ErrorEnvelope: Decodable {
    struct Body: Decodable {
        let code: String
        let message: String?
    }

    let error: Body
}

struct IdentifyRequest: Encodable {
    let email: String
}

struct IdentifyResponse: Decodable, Equatable {
    let exists: Bool
    let emailVerified: Bool?
}

struct Credentials: Encodable {
    let email: String
    let password: String
}

struct TokenPair: Decodable, Equatable {
    let accessToken: String
    let refreshToken: String
}

/// `POST /auth/login`. Accounts with two-factor authentication get no tokens.
struct LoginResult: Decodable {
    let mfaRequired: Bool
    let tokens: TokenPair?
}

/// `POST /auth/verify-email/code`. The account's password becomes `password`, or none without it.
struct EmailCodeRequest: Encodable {
    let email: String
    let code: String
    let password: String?
}

struct ResendCodeRequest: Encodable {
    let email: String
    let purpose: String
}

struct ForgotPasswordRequest: Encodable {
    let email: String
}

struct ResetPasswordRequest: Encodable {
    let email: String
    let code: String
    let newPassword: String
}

struct RefreshRequest: Encodable {
    let refreshToken: String
}

struct ProfileDTO: Decodable {
    let id: String
    let kind: String
    let email: String?
    let cardLast4: String?
    let displayName: String?
}

struct ProfilePatch: Encodable {
    let displayName: String
}

/// `POST /profile/delete`: the password (e-mail account) or a card number (card account).
struct DeleteAccountRequest: Encodable {
    var password: String?
    var cardCode: String?
}

struct PlanDTO: Decodable {
    let code: String?
    let name: String?
}

struct SubscriptionDTO: Decodable {
    let status: String
    let plan: PlanDTO?
    let deviceLimit: Int?
    let endsAt: String?
    /// Only `/subscriptions/current` sends it.
    let devicesUsed: Int?
}

/// `POST /devices` and the device part of `POST /cards/activate`. The Core never gets the private key.
struct DeviceRequest: Encodable {
    let name: String
    let platform: String
    let appVersion: String?
    let publicKey: String
}

struct DeviceDTO: Decodable {
    let id: String
    let name: String
    let lastSeenAt: String?
    let createdAt: String?
}

struct CardActivateRequest: Encodable {
    let code: String
    let device: DeviceRequest
}

/// `device` is nil when a card account whose term has ended signs in again.
struct CardActivation: Decodable {
    let tokens: TokenPair
    let device: DeviceDTO?
}

struct CardRedeemRequest: Encodable {
    let code: String
}

struct RegionDTO: Decodable {
    let regionCode: String
    let countryCode: String
    let cities: [String]?
    let load: String?
    let allowed: Bool?
}

struct ConnectRequest: Encodable {
    let deviceId: String
    /// Left out for AUTO: the Core keeps the device's server or chooses one.
    let regionCode: String?
}

struct ConnectionDTO: Decodable {
    struct Server: Decodable {
        let regionCode: String
        let countryCode: String
        let city: String?
    }

    struct Config: Decodable {
        let text: String
    }

    let id: String
    /// `provisioning` until the server confirms the peer, then `active` (with `config`).
    let status: String
    let server: Server?
    let config: Config?
}
