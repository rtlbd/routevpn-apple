// SPDX-License-Identifier: MIT

import XCTest
@testable import RouteVPNCore

@MainActor
final class PagesTests: XCTestCase {
    private func json(_ page: String, version: Int = 1, title: String = "Title") -> String {
        #"{"data":{"page":"\#(page)","version":\#(version),"updated_at":"2026-12-20T10:00:00Z","# +
            #""sections":[{"title":{"en":"\#(title)","bn":null},"text":{"en":"One\n- Two","bn":"এক"}}]}}"#
                .replacingOccurrences(of: "\n", with: "\\n")
    }

    private func pages(_ account: TestAccount, now: @escaping () -> Date = Date.init) -> Pages {
        Pages(local: account.local, now: now) { try await account.repository.page($0) }
    }

    func testLoadsWithoutASessionAndKeepsTheCopies() async throws {
        let account = TestAccount { [self] request, _ in
            switch request.route {
            case "GET /app/pages/faq": return .init(json: json("faq"))
            case "GET /app/pages/terms": return .init(json: json("terms", title: ""))
            default: return failure(404, "not_found")
            }
        }
        let first = pages(account)
        await first.load()
        await first.load()
        XCTAssertEqual(account.transport.requests.count, 3)
        XCTAssertTrue(account.transport.requests.allSatisfy { $0.bearer == nil })
        // Terms without a title break the rules: refused as a whole.
        XCTAssertEqual(Array(first.contents.keys), [.faq])
        let section = try XCTUnwrap(first.contents[.faq]?.sections.first)
        XCTAssertEqual(section.title.text(bengali: true), "Title")
        XCTAssertEqual(section.text.text(bengali: true), "এক")
        XCTAssertEqual(
            PageLine.lines(section.text.text(bengali: false)),
            [PageLine(text: "One", isBullet: false), PageLine(text: "Two", isBullet: true)]
        )
        XCTAssertEqual(pages(account).contents, first.contents)
    }

    func testAFailureKeepsTheCopyAndA404RemovesIt() async {
        let account = TestAccount { [self] request, earlier in
            guard request.route == "GET /app/pages/faq" else { return failure(404, "not_found") }
            switch earlier {
            case 0: return .init(json: json("faq", version: 3))
            case 1: return failure(500, "internal")
            default: return failure(404, "not_found")
            }
        }
        var clock = Date()
        let shown = pages(account) { clock }
        await shown.load()
        clock += Pages.reloadInterval
        await shown.load()
        XCTAssertEqual(shown.contents[.faq]?.version, 3)
        // The failed load does not wait for the interval.
        await shown.load()
        XCTAssertNil(shown.contents[.faq])
        XCTAssertTrue(account.local.pages.isEmpty)
    }
}
