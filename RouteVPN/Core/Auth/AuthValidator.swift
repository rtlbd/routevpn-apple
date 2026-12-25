// SPDX-License-Identifier: MIT

import Foundation

/// Something the user typed that is refused on the phone, before any request.
enum InputProblem: String, CaseIterable {
    case identifierEmpty = "identifier_empty"
    case identifierInvalid = "identifier_invalid"
    case emailInvalid = "email_invalid"
    case nameEmpty = "name_empty"
    case nameTooLong = "name_too_long"
    case passwordEmpty = "password_empty"
    case passwordShort = "password_short"
    case passwordMismatch = "password_mismatch"
    case codeInvalid = "code_invalid"
}

/// What the login field holds.
enum LoginIdentifier: Equatable {
    /// A well-formed email, trimmed and in lower case.
    case email(String)
    /// Digits meant as a card number; `valid` is false when it is not 12 digits or fails its check.
    case card(String, valid: Bool)
    case invalid(InputProblem)
}

/// Input checks of the sign-in screens, the same rules as the Core.
enum AuthValidator {
    static let passwordMinLength = 12
    static let codeLength = 6
    static let nameMaxLength = 100
    private static let emailMaxLength = 254

    static func identifier(_ input: String) -> LoginIdentifier {
        guard let trimmed = input.nonBlank else { return .invalid(.identifierEmpty) }
        if CardNumber.looksLikeCardNumber(trimmed) {
            return .card(trimmed, valid: CardNumber.normalize(trimmed) != nil)
        }
        guard trimmed.contains("@") else { return .invalid(.identifierInvalid) }
        return email(trimmed).map { .email($0) } ?? .invalid(.emailInvalid)
    }

    /// The trimmed email in lower case, or nil if `input` is not a well-formed email.
    static func email(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= emailMaxLength,
              trimmed.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) != nil else { return nil }
        return trimmed.lowercased()
    }

    static func nameProblem(_ input: String) -> InputProblem? {
        guard let name = input.nonBlank else { return .nameEmpty }
        return name.count > nameMaxLength ? .nameTooLong : nil
    }

    /// A new password. Not trimmed: spaces are part of a password.
    static func newPasswordProblem(_ password: String) -> InputProblem? {
        if password.isEmpty { return .passwordEmpty }
        return password.unicodeScalars.count < passwordMinLength ? .passwordShort : nil
    }

    /// The 6 digits of an e-mailed code (spaces removed), or nil.
    static func code(_ input: String) -> String? {
        let digits = input.filter { !$0.isWhitespace }
        return digits.count == codeLength && digits.allSatisfy(\.isASCIIDigit) ? digits : nil
    }
}

/// How the login field shows a card number while it is typed: digits in groups of four. The same
/// field takes emails, which may start with digits, so the spaces are taken out again as soon as
/// the text stops being a card number. Text with a dash is left alone (`2024-rahim@example.com`).
enum CardInput {
    /// Fewer digits than this may just as well be the start of an email.
    private static let minDigits = 4

    static func isCard(_ text: String) -> Bool {
        CardNumber.looksLikeCardNumber(text) && text.filter(\.isASCIIDigit).count >= minDigits
    }

    /// The text to show after a change from `old` to `new`.
    static func edited(old: String, new: String) -> String {
        if CardNumber.looksLikeCardNumber(new) {
            return new.contains("-") ? new : CardNumber.format(new.filter(\.isASCIIDigit))
        }
        return isCard(old) ? new.filter { $0 != " " } : new
    }
}
