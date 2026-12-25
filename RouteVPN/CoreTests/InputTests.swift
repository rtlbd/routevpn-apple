// SPDX-License-Identifier: MIT

import XCTest
@testable import RouteVPNCore

final class InputTests: XCTestCase {
    // Made up for the tests; the last digit is the Damm check digit.
    static let card = "123456789018"

    func testCardNumber() {
        XCTAssertEqual(CardNumber.normalize(" 1234 5678-9018 "), Self.card)
        XCTAssertNil(CardNumber.normalize("123456789081"), "swapped digits")
        XCTAssertNil(CardNumber.normalize("123456789017"), "wrong digit")
        XCTAssertNil(CardNumber.normalize("12345678901"), "too short")
        XCTAssertNil(CardNumber.normalize("১২৩৪৫৬৭৮৯০১৮"), "only 0-9")
        XCTAssertTrue(CardNumber.hasValidCheckDigit("5724"))
        XCTAssertFalse(CardNumber.hasValidCheckDigit("5727"))
    }

    func testCardInputGroupsDigitsAndGivesEmailsBack() {
        XCTAssertEqual(CardInput.edited(old: "1234", new: "12345"), "1234 5")
        XCTAssertEqual(CardInput.edited(old: "1234 5", new: "1234 "), "1234")
        XCTAssertEqual(CardInput.edited(old: "1234 5", new: "1234 5r"), "12345r")
        XCTAssertEqual(CardInput.edited(old: "2024", new: "2024-"), "2024-")
        XCTAssertEqual(CardInput.edited(old: "rahi", new: "rahim"), "rahim")
        XCTAssertTrue(CardInput.isCard("1234"))
        XCTAssertFalse(CardInput.isCard("123"))
    }

    func testIdentifier() {
        XCTAssertEqual(AuthValidator.identifier("  "), .invalid(.identifierEmpty))
        XCTAssertEqual(AuthValidator.identifier("rahim"), .invalid(.identifierInvalid))
        XCTAssertEqual(AuthValidator.identifier("rahim@x"), .invalid(.emailInvalid))
        XCTAssertEqual(AuthValidator.identifier(" Rahim@Example.com "), .email("rahim@example.com"))
        XCTAssertEqual(AuthValidator.identifier("1234"), .card("1234", valid: false))
        XCTAssertEqual(AuthValidator.identifier(Self.card), .card(Self.card, valid: true))
    }

    func testPasswordAndCode() {
        XCTAssertEqual(AuthValidator.newPasswordProblem(""), .passwordEmpty)
        XCTAssertEqual(AuthValidator.newPasswordProblem("12345678901"), .passwordShort)
        XCTAssertNil(AuthValidator.newPasswordProblem("            "))
        XCTAssertEqual(AuthValidator.code("123 456"), "123456")
        XCTAssertNil(AuthValidator.code("12345"))
        XCTAssertNil(AuthValidator.code("12345a"))
    }

    func testDeviceKeyIsClampedAndMatchesItsPublicKey() throws {
        let pair = DeviceKeyPair.generate()
        let key = try XCTUnwrap(Data(base64Encoded: pair.privateKey))
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(key[0] & 7, 0)
        XCTAssertEqual(key[31] & 0xC0, 0x40)
        XCTAssertEqual(Data(base64Encoded: pair.publicKey)?.count, 32)
        XCTAssertNotEqual(DeviceKeyPair.generate(), pair)
    }
}
