// SPDX-License-Identifier: MIT

import Foundation

// What the screens get from AccountRepository, independent of how the Core splits its endpoints.

/// The account's plan. `active` is false when there is no current subscription; `plan` and
/// `expiresAt` then describe the last one, or are nil if there never was one.
struct Subscription: Codable, Equatable {
    var active: Bool
    var plan: String?
    var expiresAt: String?
    var deviceLimit = 0
    var devicesUsed = 0

    /// A stored plan as it reads at `now`: one whose end has passed on the phone's clock is shown as
    /// ended. Display only; the Core decides whether a connect is allowed.
    func asOf(_ now: Date) -> Subscription {
        guard active, let ends = APIDate.parse(expiresAt), ends <= now else { return self }
        var ended = self
        ended.active = false
        return ended
    }
}

/// A region the account may use. `code` is sent back with connect; `countryCode` is ISO alpha-2.
struct Region: Codable, Equatable {
    let code: String
    let countryCode: String
    var cities: [String] = []
    var load: String?
}

/// The server of a connection.
struct ServerInfo: Codable, Equatable {
    let regionCode: String
    let countryCode: String
    var city: String?
}

/// A tunnel configuration for this phone, without the `PrivateKey` line. Never log it.
struct VPNConfig: Equatable {
    let server: ServerInfo
    let text: String
}

/// A device of the account; `current` is the phone in hand.
struct AccountDevice: Equatable, Identifiable {
    let id: String
    let name: String
    let lastUsedAt: String?
    let current: Bool
}

enum RegionCode {
    /// "Let the Core choose"; never sent.
    static let auto = "auto"

    /// `code` in lower case if it is a region code (`sg`, `us-east`), else AUTO.
    static func normalize(_ code: String?) -> String {
        let value = (code ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = value.range(of: "^[a-z]{2}(-[a-z0-9]{1,16})?$", options: .regularExpression) != nil
        return matches ? value : auto
    }
}

/// Times from the API: `2027-01-11T00:00:00Z`, with fractions or an offset, or a plain date.
enum APIDate {
    static func parse(_ text: String?) -> Date? {
        guard let value = text?.nonBlank else { return nil }
        let formatter = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [
            [.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds], [.withFullDate]
        ] {
            formatter.formatOptions = options
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}
