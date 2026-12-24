// SPDX-License-Identifier: MIT

import Foundation

/// Error codes to string keys (`Localizable.strings`): the one place that does it.
enum ErrorTexts {
    private static let keys: [String: String] = [
        ErrorCode.validationFailed: "api_error_validation",
        ErrorCode.invalidRequest: "api_error_validation",
        ErrorCode.invalidCredentials: "api_error_invalid_credentials",
        ErrorCode.unauthenticated: "api_error_session_expired",
        ErrorCode.invalidToken: "api_error_session_expired",
        ErrorCode.invalidLoginCode: "api_error_invalid_otp",
        ErrorCode.accountSuspended: "api_error_account_suspended",
        ErrorCode.rateLimited: "api_error_rate_limited",
        ErrorCode.invalidCard: "api_error_invalid_card",
        ErrorCode.cardInUse: "api_error_card_in_use",
        ErrorCode.subscriptionRequired: "api_error_subscription_required",
        ErrorCode.deviceLimitReached: "api_error_device_limit",
        ErrorCode.bandwidthLimitReached: "api_error_bandwidth",
        ErrorCode.noServerAvailable: "api_error_no_server",
        ErrorCode.invalidCardFormat: "api_error_invalid_card_format",
        ErrorCode.notSignedIn: "api_error_session_expired",
        ErrorCode.twoFactorAccount: "api_error_two_factor_account",
        ErrorCode.regionNotAllowed: "api_error_country_not_available",
        ErrorCode.connectionNotReady: "api_error_connection_not_ready"
    ]

    private static let generic: Set<String> = [ErrorCode.forbidden, ErrorCode.notFound, ErrorCode.conflict]

    static func key(for error: APIError) -> String {
        switch error {
        case .network: return "api_error_network"
        case .unexpected: return "api_error_unexpected"
        case .refused(_, let code, _): return keys[code] ?? "api_error_unexpected"
        }
    }

    /// For a code the app does not know (a newer server), the server's own message.
    static func serverMessage(for error: APIError) -> String? {
        guard case .refused(_, let code, let message) = error, keys[code] == nil, !generic.contains(code) else { return nil }
        return message?.nonBlank
    }
}

/// The plan's name, mapped to a translated label where the app knows it.
enum PlanName: Equatable {
    case monthly, yearly
    /// Time added with a prepaid card ("card-30" and the like).
    case prepaid
    case other(String)

    init?(_ plan: String?) {
        guard let raw = plan?.nonBlank else { return nil }
        let key = raw.lowercased()
        if key == "monthly" || key == "month" {
            self = .monthly
        } else if ["yearly", "annual", "year"].contains(key) {
            self = .yearly
        } else if key.hasPrefix("card") || key == "prepaid" {
            self = .prepaid
        } else {
            let text = raw.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            self = .other(text.prefix(1).uppercased() + text.dropFirst())
        }
    }
}

/// Up to two letters for the account's avatar.
enum Initials {
    static func of(name: String?, email: String?) -> String {
        let words = (name ?? "").split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }
        let sources: [Substring]
        if let first = words.first, let last = words.last, words.count > 1 {
            sources = [first, last]
        } else if let only = words.first {
            sources = [only]
        } else {
            sources = email.map { [Substring($0)] } ?? []
        }
        let letters = sources.compactMap { $0.first { $0.isLetter || $0.isNumber } }
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }
}

enum VPNFormat {
    /// "11 Jan 2027" in the phone's time zone; nil if it is missing or cannot be read.
    static func date(_ iso: String?, locale: Locale, timeZone: TimeZone = .current) -> String? {
        guard let date = APIDate.parse(iso) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMM yyyy"
        return formatter.string(from: date)
    }

    /// Calendar days until `iso`: 0 when it is today, negative when it has passed.
    static func daysLeft(_ iso: String?, from today: Date, calendar: Calendar = .current) -> Int? {
        guard let date = APIDate.parse(iso) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: date)).day
    }

    /// Decimal units from KB up, one decimal below 100: "0.4 KB", "86 MB", "120 GB".
    static func dataSize(_ bytes: UInt64, locale: Locale) -> (value: String, unit: String) {
        let units = ["KB", "MB", "GB", "TB"]
        var amount = Double(bytes) / 1000
        var unit = 0
        // 999.5 would be written as "1000".
        while amount >= 999.5 && unit < units.count - 1 {
            amount /= 1000
            unit += 1
        }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.roundingMode = .halfUp
        formatter.maximumFractionDigits = amount < 99.95 ? 1 : 0
        return (formatter.string(from: NSNumber(value: amount)) ?? "0", units[unit])
    }

    /// "00:12:45" for an elapsed time.
    static func duration(_ elapsed: TimeInterval, locale: Locale) -> String {
        let seconds = max(0, Int(elapsed))
        return String(format: "%02d:%02d:%02d", locale: locale, seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}
