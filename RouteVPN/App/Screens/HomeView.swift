// SPDX-License-Identifier: MIT

import SwiftUI

/// Status, the round button and traffic in one card; the location; the plan.
struct HomeView: View {
    @ObservedObject var main: MainModel
    @ObservedObject var vpn: VPNController
    @ObservedObject var tunnel: AppTunnel
    let openMenu: () -> Void

    private var state: VPNState { vpn.state }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    Image("logo").resizable().frame(width: 30, height: 30).accessibilityHidden(true)
                    Wordmark(font: .title3)
                }
                .accessibilityElement(children: .combine)
                .frame(minHeight: 44)
                statusCard
                locationCard
                planRow
            }
            .padding(.horizontal, 16)
            .padding(.bottom, MainView.barSpace)
            .column()
        }
    }

    // MARK: - Status

    private var statusCard: some View {
        VStack(spacing: 0) {
            Text(title).font(.title.weight(.bold)).foregroundColor(state.look == .on ? Palette.success : Palette.text)
            detail.font(.subheadline).foregroundColor(Palette.secondary).multilineTextAlignment(.center)
                .frame(minHeight: 22).padding(.top, 2).padding(.horizontal, 16)
            PowerButton(look: state.look, action: tapped).padding(.top, 18)
            Text(actionTitle).font(.subheadline.weight(.medium)).foregroundColor(Palette.label)
                .padding(.top, 12).accessibilityHidden(true)
            if state.look == .on {
                Rectangle().fill(Palette.border).frame(height: 1).padding(.top, 18)
                HStack(spacing: 0) {
                    TrafficColumn(
                        icon: "traffic_down", color: Palette.link, title: tr("vpn_download"),
                        speed: tunnel.traffic?.downloadPerSecond ?? 0, total: tunnel.traffic?.downloaded ?? 0
                    )
                    Rectangle().fill(Palette.border).frame(width: 1)
                    TrafficColumn(
                        icon: "traffic_up", color: Palette.success, title: tr("vpn_upload"),
                        speed: tunnel.traffic?.uploadPerSecond ?? 0, total: tunnel.traffic?.uploaded ?? 0
                    )
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 14)
            }
        }
        .padding(.top, 24)
        .padding(.bottom, state.look == .on ? 0 : 24)
        .frame(maxWidth: .infinity)
        .card()
    }

    private var title: String {
        switch state.look {
        case .off: return tr("vpn_status_off")
        case .connecting: return tr("vpn_status_connecting")
        case .on: return tr("vpn_status_on")
        case .expired: return state.access == .none ? tr("vpn_status_no_plan") : tr("vpn_status_expired")
        }
    }

    @ViewBuilder private var detail: some View {
        if state.look == .on, let since = tunnel.connectedSince {
            TimelineView(.periodic(from: since, by: 1)) { timeline in
                Text(VPNFormat.duration(timeline.date.timeIntervalSince(since), locale: L10n.locale)).monospacedDigit()
            }
        } else if state.look == .expired {
            Text(tr("vpn_plan_needed"))
        } else {
            Text(verbatim: " ").accessibilityHidden(true)
        }
    }

    private var actionTitle: String {
        switch state.look {
        case .off, .expired: return tr("vpn_button_connect")
        case .connecting: return tr("vpn_button_cancel")
        case .on: return tr("vpn_button_disconnect")
        }
    }

    private func tapped() {
        switch state.look {
        case .off: vpn.connect()
        case .connecting, .on: vpn.disconnect()
        case .expired: break
        }
    }

    // MARK: - Location and plan

    private var locationCard: some View {
        let shown = state.autoServer ?? state.selectedOption
        let detail = state.autoServer.map { ["Auto", $0.distinctCity].compactMap { $0 }.joined(separator: " · ") } ?? shown.detail
        return Button { main.showsLocations = true } label: {
            HStack(spacing: 14) {
                LocationBadge(option: shown)
                VStack(alignment: .leading, spacing: 0) {
                    Text(shown.title).font(.callout.weight(.semibold))
                    if !detail.isEmpty { Text(detail).font(.footnote).foregroundColor(Palette.secondary) }
                }
                Spacer(minLength: 0)
                Icon("chevron", size: 20).foregroundColor(Palette.secondary)
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .frame(minHeight: 70)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card()
        .accessibilityLabel(tr("vpn_location_description", shown.title))
    }

    @ViewBuilder private var planRow: some View {
        if let error = state.loadError {
            HStack(spacing: 12) {
                Text(L10n.text(error)).font(.subheadline).foregroundColor(Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LinkButton(title: tr("routevpn_retry")) { Task { await vpn.load() } }
            }
            .padding(.horizontal, 18).padding(.vertical, 6)
            .card()
        } else if let plan = state.subscription {
            Button(action: openMenu) {
                HStack(spacing: 12) {
                    Text(state.access == .none ? tr("account_plan_none") : L10n.planName(plan.plan)).font(.subheadline)
                    Spacer(minLength: 0)
                    Text(end(of: plan)).font(.footnote).foregroundColor(isEnding(plan) ? Palette.warning : Palette.secondary)
                    Icon("chevron", size: 20).foregroundColor(Palette.secondary)
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .card()
        } else if state.loading {
            ProgressView().frame(minHeight: 54).accessibilityLabel(tr("routevpn_loading"))
        }
    }

    private func isEnding(_ plan: Subscription) -> Bool {
        guard plan.active, let days = VPNFormat.daysLeft(plan.expiresAt, from: Date()) else { return false }
        return days <= 3
    }

    private func end(of plan: Subscription) -> String {
        let date = L10n.date(plan.expiresAt)
        if !plan.active { return date.isEmpty ? "" : tr("vpn_plan_ended", date) }
        guard isEnding(plan), let days = VPNFormat.daysLeft(plan.expiresAt, from: Date()) else { return date }
        return days <= 0 ? tr("vpn_plan_ends_today") : L10n.plural("vpn_plan_days_left", days)
    }
}

private struct PowerButton: View {
    let look: VPNLook
    let action: () -> Void
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                if look == .connecting {
                    Circle().stroke(Palette.border, lineWidth: 5).frame(width: 127, height: 127)
                    Circle().trim(from: 0, to: 0.25)
                        .stroke(Palette.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .frame(width: 127, height: 127)
                        .rotationEffect(.degrees(turning ? 270 : -90))
                        .onAppear {
                            guard !reduceMotion else { return }
                            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { turning = true }
                        }
                        .onDisappear { turning = false }
                }
                Icon("power", size: 52).foregroundColor(look == .expired ? Palette.secondary : .white)
                    .frame(width: look == .connecting ? 112 : 128, height: look == .connecting ? 112 : 128)
                    .background(color)
                    .clipShape(Circle())
            }
            .frame(width: 132, height: 132)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(look == .expired)
        .accessibilityLabel(label)
    }

    private var color: Color {
        switch look {
        case .off: return Palette.primary
        case .connecting: return Palette.raised
        case .on: return Palette.connected
        case .expired: return Palette.disabled
        }
    }

    private var label: String {
        switch look {
        case .off, .expired: return tr("vpn_button_connect")
        case .connecting: return tr("vpn_button_cancel")
        case .on: return tr("vpn_button_disconnect")
        }
    }
}

private struct TrafficColumn: View {
    let icon: String
    let color: Color
    let title: String
    let speed: UInt64
    let total: UInt64

    var body: some View {
        let speed = VPNFormat.dataSize(self.speed, locale: L10n.locale)
        let total = VPNFormat.dataSize(self.total, locale: L10n.locale)
        VStack(spacing: 1) {
            HStack(spacing: 6) {
                Icon(icon, size: 16).foregroundColor(color)
                Text(title).font(.footnote).foregroundColor(Palette.secondary)
            }
            (Text(speed.value).font(.title3.weight(.bold))
                + Text(" " + tr("vpn_traffic_per_second", speed.unit)).font(.footnote).foregroundColor(Palette.secondary))
                .monospacedDigit()
            Text(tr("vpn_traffic_total", total.value + " " + total.unit)).font(.footnote).monospacedDigit()
                .foregroundColor(Palette.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
