// SPDX-License-Identifier: MIT

import SwiftUI

/// Search, AUTO, the recent regions, then the countries; one with several cities opens to them.
struct LocationSheet: View {
    @ObservedObject var vpn: VPNController
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tr("vpn_location_choose")).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Icon("close", size: 18).frame(width: 32, height: 32).background(Palette.border).clipShape(Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundColor(Palette.secondary)
                .accessibilityLabel(tr("vpn_location_close"))
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.top, 14)
            HStack(spacing: 12) {
                Icon("search", size: 20).foregroundColor(Palette.secondary)
                TextField(
                    tr("vpn_location_search"), text: $query,
                    prompt: Text(tr("vpn_location_search")).foregroundColor(Palette.secondary)
                )
                .disableAutocorrection(true)
                .submitLabel(.done)
                .frame(minHeight: 46)
            }
            .padding(.horizontal, 16)
            .background(Palette.background)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.fieldBorder))
            .padding(.horizontal, 16).padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row(for: $0) }
                }
                .padding(.horizontal, 8).padding(.bottom, 24)
            }
        }
        .foregroundColor(Palette.text)
        .background(Palette.surface.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            // The chosen city is in view.
            let selected = vpn.state.selectedOption
            if !selected.isAuto { expanded = [selected.countryCode] }
        }
    }

    private var rows: [LocationRow] {
        LocationList.rows(
            options: vpn.state.locations, selected: vpn.state.selected, recent: vpn.state.recent,
            query: query, expanded: expanded, locale: L10n.locale
        )
    }

    @ViewBuilder private func row(for row: LocationRow) -> some View {
        switch row {
        case .auto(let selected):
            line(.auto, title: "Auto", detail: tr("routevpn_auto_subtitle"), selected: selected) { pick(RegionCode.auto) }
        case .recentHeader:
            header(tr("vpn_location_recent"))
        case .allHeader:
            header(tr("vpn_location_all"))
        case .recent(let option):
            line(option, title: option.title, detail: option.detail, load: option.load) { pick(option.code) }
        case .country(let code, let name, let regions, let isOpen, let selected):
            if regions.count == 1, let only = regions.first {
                line(only, title: name, detail: only.distinctCity == nil ? "" : only.cityLabel, load: only.load, selected: selected) {
                    pick(only.code)
                }
            } else {
                line(
                    LocationOption(code: code.lowercased(), countryCode: code), title: name,
                    detail: L10n.plural("vpn_location_cities", regions.count), selected: selected && !isOpen, open: isOpen
                ) {
                    if isOpen { expanded.remove(code) } else { expanded.insert(code) }
                }
            }
        case .city(let option, let selected):
            Button { pick(option.code) } label: {
                HStack(spacing: 12) {
                    Text(option.cityLabel).font(.subheadline)
                    Spacer(minLength: 0)
                    LoadText(load: option.load)
                    if selected { Icon("check", size: 20).foregroundColor(Palette.link) }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(selected ? Palette.selected : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 46)
            .accessibilityAddTraits(selected ? .isSelected : [])
        case .noMatch(let text):
            Text(tr("vpn_location_no_match", text)).font(.subheadline).foregroundColor(Palette.secondary)
                .frame(maxWidth: .infinity).padding(24)
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.medium)).foregroundColor(Palette.secondary)
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func line(
        _ badge: LocationOption, title: String, detail: String, load: ServerLoad? = nil, selected: Bool = false,
        open: Bool? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                LocationBadge(option: badge, size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.callout)
                    if !detail.isEmpty { Text(detail).font(.footnote).foregroundColor(Palette.secondary) }
                }
                Spacer(minLength: 0)
                LoadText(load: load)
                if selected { Icon("check", size: 20).foregroundColor(Palette.link) }
                if let open = open {
                    Icon("chevron_down", size: 20).foregroundColor(Palette.secondary).rotationEffect(.degrees(open ? 180 : 0))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(minHeight: 58)
            .background(selected ? Palette.selected : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(open.map { $0 ? tr("vpn_location_expanded") : tr("vpn_location_collapsed") } ?? "")
    }

    private func pick(_ code: String) {
        vpn.select(location: code)
        dismiss()
    }
}

private struct LoadText: View {
    let load: ServerLoad?

    var body: some View {
        switch load {
        case .low: Text(tr("vpn_load_low")).font(.caption).foregroundColor(Palette.success)
        case .medium: Text(tr("vpn_load_medium")).font(.caption).foregroundColor(Palette.warning)
        case .high: Text(tr("vpn_load_high")).font(.caption).foregroundColor(Palette.danger)
        case nil: EmptyView()
        }
    }
}
