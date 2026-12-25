// SPDX-License-Identifier: MIT

import Combine
import Foundation

/// The pages written in the Core; the raw value is their name in `GET /app/pages/{page}`.
enum AppPage: String, CaseIterable, Codable {
    case faq, privacy, terms
}

/// A text with at least one of the two languages.
struct LocalText: Codable, Equatable {
    var en: String?
    var bn: String?

    /// In Bengali or English, whichever is asked for if it exists.
    func text(bengali: Bool) -> String {
        let choices = bengali ? [bn, en] : [en, bn]
        return choices.compactMap { $0?.nonBlank }.first ?? ""
    }
}

/// Questions and answers (FAQ), or headings and texts (privacy policy, terms).
struct PageContent: Codable, Equatable {
    struct Section: Codable, Equatable {
        /// One line.
        let title: LocalText
        /// Several lines; one that starts with "- " is a bullet.
        let text: LocalText
    }

    let page: AppPage
    let version: Int
    let updatedAt: String?
    let sections: [Section]

    /// The Core's own limits. A page that breaks one is refused as a whole: a privacy policy with a
    /// part missing would say something else than what was written.
    var isValid: Bool {
        guard version > 0, (1...50).contains(sections.count) else { return false }
        return sections.allSatisfy { section in
            let titles = [section.title.en, section.title.bn].compactMap { $0?.nonBlank }
            let texts = [section.text.en, section.text.bn].compactMap { $0?.nonBlank }
            return !titles.isEmpty && !texts.isEmpty
                && titles.allSatisfy { $0.unicodeScalars.count <= 120 && !$0.contains("\n") }
                && texts.allSatisfy { $0.unicodeScalars.count <= 4000 }
        }
    }
}

struct PageLine: Equatable {
    let text: String
    let isBullet: Bool

    static func lines(_ text: String) -> [PageLine] {
        text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { line in
            let isBullet = line.hasPrefix("- ")
            return PageLine(text: (isBullet ? String(line.dropFirst(2)) : line).trimmingCharacters(in: .whitespaces), isBullet: isBullet)
        }
    }
}

/// The written pages, from the stored copies first. A page without a copy has no entry in the menu.
/// (`GET /app/config`, which names the current versions, does not serve iOS yet.)
@MainActor
final class Pages: ObservableObject {
    static let reloadInterval: TimeInterval = 600

    @Published private(set) var contents: [AppPage: PageContent]

    private let local: LocalStore
    private let fetch: (AppPage) async throws -> PageContent
    private let now: () -> Date
    private var loading = false
    private var lastLoad: Date?

    init(local: LocalStore, now: @escaping () -> Date = Date.init, fetch: @escaping (AppPage) async throws -> PageContent) {
        self.local = local
        self.now = now
        self.fetch = fetch
        contents = local.pages
    }

    /// Brings the copies up to date. A failure keeps the old copy; a page the Core no longer has
    /// (404) goes away.
    func load() async {
        if let last = lastLoad, now().timeIntervalSince(last) < Self.reloadInterval { return }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        var complete = true
        for page in AppPage.allCases {
            do {
                let content = try await fetch(page)
                guard content.page == page, content.isValid else { continue }
                contents[page] = content
            } catch {
                if case .refused(404, _, _) = APIError.from(error) {
                    contents[page] = nil
                } else {
                    complete = false
                }
            }
        }
        local.pages = contents
        if complete { lastLoad = now() }
    }
}
