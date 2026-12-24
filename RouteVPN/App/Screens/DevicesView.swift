// SPDX-License-Identifier: MIT

import SwiftUI

/// The account's devices; removing one frees a place in the plan.
struct DevicesView: View {
    @ObservedObject var main: MainModel
    /// Opened because connecting failed on the plan's device limit.
    let limitReached: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var devices: [AccountDevice]?
    @State private var error: APIError?
    @State private var asked: AccountDevice?
    @State private var removing: String?

    private var limit: Int { main.vpn.state.subscription?.deviceLimit ?? 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if limitReached { Hint(text: tr("devices_limit_reached"), warning: true) }
                if let devices = devices {
                    if limit > 0 { usage(devices.count) }
                    if devices.isEmpty {
                        Text(tr("devices_empty")).font(.subheadline).foregroundColor(Palette.secondary).padding(.vertical, 24)
                    }
                    ForEach(devices) { row($0) }
                    if !limitReached {
                        Hint(text: limit > 0 ? L10n.plural("devices_info", limit) : tr("devices_info_no_limit"), warning: false)
                    }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200).accessibilityLabel(tr("routevpn_loading"))
                }
                if let error = error {
                    Text(L10n.text(error)).font(.subheadline).foregroundColor(Palette.error)
                    LinkButton(title: tr("routevpn_retry")) { Task { await load() } }
                }
            }
            .padding(16)
            .padding(.bottom, limitReached ? 0 : MainView.barSpace)
            .column()
        }
        .foregroundColor(Palette.text)
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(tr("devices_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if limitReached { Button(tr("vpn_location_close")) { dismiss() } }
            }
        }
        .task { await load() }
        .alert(
            tr("devices_remove_title", asked?.name ?? ""),
            isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked
        ) { device in
            Button(tr("routevpn_cancel"), role: .cancel) {}
            Button(tr("devices_remove"), role: .destructive) { Task { await remove(device) } }
        } message: { _ in
            Text(tr("devices_remove_message"))
        }
    }

    private func usage(_ used: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("devices_usage", used, limit)).font(.footnote).foregroundColor(Palette.label)
            ProgressView(value: Double(min(used, limit)), total: Double(limit)).tint(Palette.accent).accessibilityHidden(true)
        }
    }

    private func row(_ device: AccountDevice) -> some View {
        HStack(spacing: 14) {
            Icon("devices").foregroundColor(Palette.onChip).frame(width: 44, height: 44).background(Palette.chip)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: device.name).font(.callout.weight(.semibold))
                let date = L10n.date(device.lastUsedAt)
                Text(date.isEmpty ? tr("devices_never_used") : tr("devices_last_used", date))
                    .font(.footnote).foregroundColor(Palette.secondary)
                if device.current {
                    Text(tr("devices_this_device")).font(.caption.weight(.semibold)).foregroundColor(Palette.onChip)
                        .padding(.horizontal, 8).padding(.vertical, 2).background(Palette.chip).clipShape(Capsule())
                }
            }
            Spacer(minLength: 0)
            // The phone in hand is removed by logging out.
            if !device.current {
                Button { asked = device } label: {
                    Text(tr("devices_remove")).font(.footnote.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.dangerBorder))
                        .contentShape(Rectangle())
                }
                .foregroundColor(Palette.danger)
                .disabled(removing != nil)
                .accessibilityLabel(tr("devices_remove_description", device.name))
            }
        }
        .padding(16)
        .card(radius: 20)
    }

    private func load() async {
        error = nil
        do {
            // This phone first, then the most recently used.
            devices = try await main.devices().sorted {
                $0.current != $1.current ? $0.current : ($0.lastUsedAt ?? "") > ($1.lastUsedAt ?? "")
            }
        } catch {
            if !error.isCancellation { self.error = APIError.from(error) }
        }
    }

    private func remove(_ device: AccountDevice) async {
        removing = device.id
        error = nil
        do {
            try await main.removeDevice(id: device.id)
            devices?.removeAll { $0.id == device.id }
            await main.vpn.load()
        } catch {
            self.error = APIError.from(error)
        }
        removing = nil
    }
}

private struct Hint: View {
    let text: String
    let warning: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Icon("info", size: 20).foregroundColor(warning ? Palette.noticeText : Palette.link)
            Text(text).font(.footnote).foregroundColor(warning ? Palette.noticeText : Palette.label)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(warning ? Palette.noticeSurface : Palette.raised)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
