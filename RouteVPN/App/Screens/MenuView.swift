// SPDX-License-Identifier: MIT

import SwiftUI

/// The account and its plan, devices, logs, log out and account deletion.
struct MenuView: View {
    @ObservedObject var main: MainModel
    @ObservedObject var vpn: VPNController
    @ObservedObject var pages: Pages
    @State private var asksSignOut = false
    @State private var deletes = false
    @State private var signingOut = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                profile
                SectionTitle(text: tr("account_section_account"))
                VStack(spacing: 0) {
                    link(.devices, icon: "devices", title: tr("account_devices"), value: usage) {
                        DevicesView(main: main, limitReached: false)
                    }
                    RowDivider()
                    link(.settings, icon: "settings", title: tr("account_settings")) { SettingsView(main: main) }
                }
                .card(radius: 20)
                if pages.contents[.faq] != nil {
                    SectionTitle(text: tr("account_section_help"))
                    link(.faq, icon: "help").card(radius: 20)
                }
                SectionTitle(text: tr("account_section_about"))
                VStack(spacing: 0) {
                    if pages.contents[.privacy] != nil {
                        link(.privacy, icon: "privacy")
                        RowDivider()
                    }
                    if pages.contents[.terms] != nil {
                        link(.terms, icon: "terms")
                        RowDivider()
                    }
                    link(.about, icon: "info", title: tr("about_title")) { AboutView() }
                }
                .card(radius: 20)
                VStack(spacing: 0) {
                    Button { asksSignOut = true } label: { MenuRow(icon: "logout", title: tr("account_log_out")) }
                    RowDivider()
                    Button { deletes = true } label: { MenuRow(icon: "delete", title: tr("account_delete"), danger: true) }
                }
                .buttonStyle(.plain).card(radius: 20).padding(.top, 22)
                Text(tr("routevpn_version_format", AppInfo.version)).font(.caption).foregroundColor(Palette.secondary)
                    .frame(maxWidth: .infinity).padding(.top, 22)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, MainView.barSpace)
            .column()
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(tr("account_menu_title"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if signingOut { BusyOverlay(text: tr("account_signing_out")) } }
        .task { await main.refreshProfile() }
        .task { await pages.load() }
        .alert(tr("account_log_out_title"), isPresented: $asksSignOut) {
            Button(tr("routevpn_cancel"), role: .cancel) {}
            Button(tr("account_log_out"), role: .destructive) {
                signingOut = true
                Task { await main.signOut() }
            }
        } message: {
            Text(tr("account_log_out_message"))
        }
        .sheet(isPresented: $deletes) { DeleteAccountView(main: main) }
    }

    private func link<Destination: View>(
        _ page: MenuPage, icon: String, title: String, value: String = "", @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination(), tag: page, selection: $main.menuPage) {
            MenuRow(icon: icon, title: title, value: value, chevron: true)
        }
        .buttonStyle(.plain)
    }

    private func link(_ page: AppPage, icon: String) -> some View {
        link(.page(page), icon: icon, title: page.title) {
            if let content = pages.contents[page] { PageView(content: content) }
        }
    }

    private var usage: String {
        guard let plan = vpn.state.subscription, plan.deviceLimit > 0 else { return "" }
        return tr("account_devices_usage", plan.devicesUsed, plan.deviceLimit)
    }

    // MARK: - Profile and plan

    private var profile: some View {
        let user = main.user
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Group {
                    if user.kind == .card {
                        Icon("card", size: 24)
                    } else {
                        Text(Initials.of(name: user.name, email: user.email)).font(.headline)
                    }
                }
                .foregroundColor(Palette.onChip)
                .frame(width: 52, height: 52).background(Palette.chip).clipShape(Circle())
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    if user.kind == .card {
                        Text(user.cardLast4.map { tr("account_card_title", $0) } ?? tr("account_card_title_unknown"))
                            .font(.headline.weight(.bold))
                        Text(tr("account_card_subtitle")).font(.footnote).foregroundColor(Palette.secondary)
                    } else {
                        Text(verbatim: user.name ?? user.email ?? "").font(.headline.weight(.bold))
                        if user.name != nil, let email = user.email {
                            Text(verbatim: email).font(.footnote).foregroundColor(Palette.secondary)
                        }
                    }
                }
            }
            if let plan = vpn.state.subscription {
                Rectangle().fill(Palette.border).frame(height: 1).padding(.top, 14).padding(.bottom, 12)
                planSummary(plan)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .padding(.top, 6)
    }

    @ViewBuilder private func planSummary(_ plan: Subscription) -> some View {
        let access = SubscriptionAccess(plan)
        let end = L10n.date(plan.expiresAt)
        HStack {
            Text(access == .none ? tr("account_plan_none") : L10n.planName(plan.plan)).font(.headline.weight(.bold))
            Spacer(minLength: 8)
            if access != .none {
                Text(plan.active ? tr("account_status_active") : tr("account_status_expired"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(plan.active ? Palette.onSuccessBadge : Palette.noticeText)
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(plan.active ? Palette.successBadge : Palette.noticeSurface)
                    .clipShape(Capsule())
            }
        }
        if !end.isEmpty {
            Text(plan.active ? tr("account_active_until", end) : tr("account_ended_on", end))
                .font(.footnote).foregroundColor(Palette.label).padding(.top, 4)
        }
    }
}

struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text).font(.footnote.weight(.medium)).foregroundColor(Palette.secondary)
            .padding(.horizontal, 4).padding(.top, 18).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Palette.border).frame(height: 1).padding(.leading, 64)
    }
}

struct MenuRow: View {
    let icon: String
    let title: String
    var detail: String?
    var value = ""
    var chevron = false
    var danger = false

    var body: some View {
        HStack(spacing: 14) {
            Icon(icon, size: 19).foregroundColor(danger ? Palette.danger : Palette.link)
                .frame(width: 34, height: 34).background(danger ? Palette.dangerTile : Palette.chip)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.callout).foregroundColor(danger ? Palette.danger : Palette.text)
                if let detail = detail { Text(detail).font(.footnote).foregroundColor(Palette.secondary) }
            }
            Spacer(minLength: 0)
            if !value.isEmpty { Text(value).font(.footnote).foregroundColor(Palette.secondary) }
            if chevron { Icon("chevron", size: 18).foregroundColor(Palette.secondary) }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

struct BusyOverlay: View {
    let text: String

    var body: some View {
        ZStack {
            Palette.background.opacity(0.85).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text(text).font(.subheadline)
            }
        }
    }
}

/// Asks for the password (e-mail account) or the card number (card account) before deleting.
private struct DeleteAccountView: View {
    @ObservedObject var main: MainModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation = ""
    @State private var error: APIError?
    @State private var busy = false

    private var isCard: Bool { main.user.kind == .card }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(tr("account_delete_title")).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text(isCard ? tr("account_delete_message_card") : tr("account_delete_message_email"))
                    .font(.subheadline).foregroundColor(Palette.label)
                Group {
                    if isCard {
                        TextField(tr("account_delete_card_hint"), text: $confirmation).keyboardType(.numberPad)
                    } else {
                        SecureField(tr("account_delete_password_hint"), text: $confirmation).textContentType(.password)
                    }
                }
                .padding(.horizontal, 16).frame(minHeight: 52)
                .card(radius: 14)
                if let error = error {
                    Text(isCard || error.code != ErrorCode.invalidCredentials ? L10n.text(error) : tr("ios_wrong_password"))
                        .font(.footnote).foregroundColor(Palette.error)
                }
                Button(action: delete) {
                    Text(busy ? tr("account_deleting") : tr("account_delete_confirm")).font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundColor(Palette.danger)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.dangerBorder))
                        .contentShape(Rectangle())
                }
                .disabled(busy || confirmation.isEmpty)
                Button { dismiss() } label: {
                    Text(tr("routevpn_cancel")).font(.headline).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .foregroundColor(Palette.link)
                .disabled(busy)
            }
            .padding(24)
            .column()
        }
        .foregroundColor(Palette.text)
        .background(Palette.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(busy)
    }

    private func delete() {
        busy = true
        error = nil
        Task {
            do {
                try await main.deleteAccount(confirmation)
            } catch {
                self.error = APIError.from(error)
            }
            busy = false
        }
    }
}
