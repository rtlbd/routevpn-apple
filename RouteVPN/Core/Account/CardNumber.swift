// SPDX-License-Identifier: MIT

import Foundation

/// RouteVPN prepaid card numbers: 12 digits, the last one a Damm check digit over the first 11.
/// The user may type spaces or dashes; only the digits are sent. Checking on the phone catches
/// typos before they count against the server's rate limit. A card number is a credential: never
/// log it.
enum CardNumber {
    static let length = 12

    /// True if `input` is meant as a card number rather than an email: digits, spaces and dashes only.
    static func looksLikeCardNumber(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains(where: \.isASCIIDigit)
            && trimmed.allSatisfy { $0.isASCIIDigit || $0 == " " || $0 == "-" }
    }

    /// The 12 digits of `input`, or nil if it is not a valid card number.
    static func normalize(_ input: String) -> String? {
        let digits = input.trimmingCharacters(in: .whitespacesAndNewlines).filter { $0 != " " && $0 != "-" }
        guard digits.count == length, hasValidCheckDigit(digits) else { return nil }
        return digits
    }

    /// Damm check: true when the last digit is the check digit of the rest.
    static func hasValidCheckDigit(_ digits: String) -> Bool {
        guard !digits.isEmpty else { return false }
        var interim = 0
        for character in digits {
            guard character.isASCIIDigit, let digit = character.wholeNumberValue else { return false }
            interim = damm[interim][digit]
        }
        return interim == 0
    }

    /// Digits in groups of four: "1234 5678 9012".
    static func format(_ digits: String) -> String {
        var text = ""
        for (index, character) in digits.enumerated() {
            if index > 0 && index.isMultiple(of: 4) { text.append(" ") }
            text.append(character)
        }
        return text
    }

    /// The standard Damm quasigroup of order 10.
    private static let damm = [
        [0, 3, 1, 7, 5, 9, 8, 6, 4, 2],
        [7, 0, 9, 2, 1, 5, 4, 8, 6, 3],
        [4, 2, 0, 6, 8, 7, 1, 3, 5, 9],
        [1, 7, 5, 0, 9, 8, 3, 4, 2, 6],
        [6, 1, 2, 3, 0, 4, 5, 9, 7, 8],
        [3, 6, 7, 4, 2, 0, 9, 5, 8, 1],
        [5, 8, 6, 9, 7, 2, 0, 1, 3, 4],
        [8, 9, 4, 5, 3, 6, 2, 0, 1, 7],
        [9, 4, 3, 8, 6, 1, 7, 2, 0, 5],
        [2, 5, 8, 1, 4, 3, 6, 7, 9, 0]
    ]
}

extension Character {
    /// 0–9 only; `isNumber` also accepts Bengali and other digits.
    var isASCIIDigit: Bool {
        ("0"..."9").contains(self)
    }
}
