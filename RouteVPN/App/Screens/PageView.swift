// SPDX-License-Identifier: MIT

import SwiftUI

extension PageContent: Identifiable {
    var id: String { page.rawValue }
}

/// A page written in the Core: questions that open (FAQ), or headings with their texts.
struct PageView: View {
    let content: PageContent
    /// Shown as a sheet, with a close button.
    var closes = false

    @Environment(\.dismiss) private var dismiss
    @State private var opened: Set<Int> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let updated = L10n.date(content.updatedAt)
                if content.page != .faq && !updated.isEmpty {
                    Text(tr("page_updated", updated)).font(.footnote).foregroundColor(Palette.secondary)
                        .padding(.horizontal, 4).padding(.vertical, 10)
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(content.sections.indices, id: \.self) { index in
                        if index > 0 { Rectangle().fill(Palette.border).frame(height: 1) }
                        if content.page == .faq {
                            question(index)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(verbatim: content.sections[index].title.text).font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                                PageText(text: content.sections[index].text.text)
                            }
                            .padding(16)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(radius: 20)
                .padding(.top, 6)
            }
            .screenColumn()
        }
        .screen(title: content.page.title)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if closes { Button(tr("vpn_location_close")) { dismiss() } }
            }
        }
    }

    @ViewBuilder private func question(_ index: Int) -> some View {
        let isOpen = opened.contains(index)
        Button {
            if isOpen { opened.remove(index) } else { opened.insert(index) }
        } label: {
            HStack(spacing: 12) {
                Text(verbatim: content.sections[index].title.text).font(.callout.weight(.medium)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Icon("chevron_down", size: 20).foregroundColor(Palette.secondary).rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? tr("vpn_location_expanded") : tr("vpn_location_collapsed"))
        if isOpen {
            PageText(text: content.sections[index].text.text).padding(.horizontal, 16).padding(.bottom, 16)
        }
    }
}

/// Plain text with "- " bullets.
private struct PageText: View {
    let text: String

    var body: some View {
        let lines = PageLine.lines(text)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lines.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if lines[index].isBullet { Text(verbatim: "•").accessibilityHidden(true) }
                    Text(verbatim: lines[index].text)
                }
            }
        }
        .font(.subheadline)
        .foregroundColor(Palette.label)
    }
}
