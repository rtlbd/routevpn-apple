// SPDX-License-Identifier: MIT

import SwiftUI

/// Home and Menu with the bottom bar; Locations opens as a sheet over Home.
struct MainView: View {
    @ObservedObject var main: MainModel
    @ObservedObject var vpn: VPNController

    /// Room below each screen's content, so that it scrolls clear of the floating bar.
    static let barSpace: CGFloat = 92

    var body: some View {
        ZStack(alignment: .bottom) {
            switch main.tab {
            case .home:
                HomeView(main: main, vpn: vpn, tunnel: main.tunnel) { main.tab = .menu }
            case .menu:
                NavigationView { MenuView(main: main, vpn: vpn, pages: main.pages) }.navigationViewStyle(.stack)
            }
            VStack(spacing: 10) {
                if let notice = vpn.notice { NoticeBar(vpn: vpn, notice: notice) }
                bar
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 4)
            .column()
        }
        .sheet(isPresented: $main.showsLocations) { LocationSheet(vpn: vpn) }
        .sheet(isPresented: $vpn.showsDeviceLimit) {
            NavigationView { DevicesView(main: main, limitReached: true) }
                .navigationViewStyle(.stack).preferredColorScheme(.dark)
        }
        .task { await vpn.appeared() }
        .onChange(of: vpn.notice) { notice in
            if let notice = notice { UIAccessibility.post(notification: .announcement, argument: L10n.text(notice)) }
        }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            BarButton(icon: "home", title: tr("main_tab_home"), selected: main.tab == .home) { main.tab = .home }
            BarButton(icon: "locations", title: tr("main_tab_locations"), selected: false) {
                main.tab = .home
                main.showsLocations = true
            }
            BarButton(icon: "menu", title: tr("account_menu_title"), selected: main.tab == .menu) {
                main.menuPage = nil
                main.tab = .menu
            }
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 66)
        .card(radius: 33)
        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
    }
}

private struct BarButton: View {
    let icon: String
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Icon(icon)
                    .foregroundColor(selected ? Palette.link : Palette.secondary)
                    .frame(minWidth: 56, minHeight: 30)
                    .background(selected ? Palette.selected : .clear)
                    .clipShape(Capsule())
                Text(title).font(.caption.weight(selected ? .semibold : .medium)).lineLimit(1)
                    .foregroundColor(selected ? Palette.text : Palette.secondary)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A message above the bottom bar, gone after a few seconds or a tap on its action.
private struct NoticeBar: View {
    @ObservedObject var vpn: VPNController
    let notice: VPNNotice

    var body: some View {
        HStack(spacing: 12) {
            Text(L10n.text(notice)).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            if case .api(_, let action) = notice, action != .none {
                LinkButton(title: action == .useAuto ? tr("vpn_use_auto") : tr("routevpn_retry")) {
                    vpn.notice = nil
                    if action == .useAuto { vpn.select(location: RegionCode.auto) }
                    vpn.connect()
                }
            }
            Button { vpn.notice = nil } label: {
                Icon("close", size: 18).frame(width: 32, height: 44).contentShape(Rectangle())
            }
            .foregroundColor(Palette.secondary)
            .accessibilityLabel(tr("vpn_banner_close"))
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 6)
        .background(Palette.raised)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.border))
        .task(id: notice) {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled && vpn.notice == notice { vpn.notice = nil }
        }
    }
}
