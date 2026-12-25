// SPDX-License-Identifier: MIT

import SwiftUI

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Image("logo").resizable().frame(width: 72, height: 72).accessibilityHidden(true).padding(.top, 24)
                Wordmark(font: .title).padding(.top, 10).padding(.bottom, 28)
                NavigationLink(destination: LicencesView()) {
                    MenuRow(icon: "licences", title: tr("about_licences"), detail: tr("about_licences_summary"), chevron: true)
                }
                .buttonStyle(.plain).card(radius: 20)
                Text(verbatim: "© \(Calendar(identifier: .gregorian).component(.year, from: Date())) Route Technologies")
                    .font(.footnote).foregroundColor(Palette.secondary).padding(.top, 24)
            }
            .screenColumn()
        }
        .screen(title: tr("about_title"))
    }
}

struct LicencesView: View {
    /// Paragraph by paragraph: one long text would be laid out at once.
    private static let paragraphs: [String] = {
        guard let url = Bundle.main.url(forResource: "licences", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n\n")
    }()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Self.paragraphs.indices, id: \.self) { index in
                    Text(verbatim: Self.paragraphs[index]).font(.footnote).foregroundColor(Palette.label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 12)
            .screenColumn()
        }
        .screen(title: tr("about_licences"))
    }
}
