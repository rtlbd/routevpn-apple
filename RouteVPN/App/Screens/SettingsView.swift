// SPDX-License-Identifier: MIT

import SwiftUI

struct SettingsView: View {
    @ObservedObject var main: MainModel
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(text: tr("ios_section_connection"))
                Toggle(isOn: Binding(get: { main.autoConnect }, set: set)) {
                    MenuRow(icon: "bolt", title: tr("ios_auto_connect"))
                }
                .tint(Palette.primary)
                .padding(.trailing, 16)
                .card(radius: 20)
                Text(failed ? tr("ios_setting_failed") : tr("ios_auto_connect_note")).font(.footnote)
                    .foregroundColor(failed ? Palette.error : Palette.secondary)
                    .padding(.horizontal, 16).padding(.top, 8)
                SectionTitle(text: tr("account_section_help"))
                NavigationLink(destination: LogsView()) {
                    MenuRow(icon: "logs", title: tr("settings_logs_title"), detail: tr("settings_logs_summary"), chevron: true)
                }
                .buttonStyle(.plain).card(radius: 20)
            }
            .screenColumn()
        }
        .screen(title: tr("settings_title"))
    }

    private func set(_ isOn: Bool) {
        failed = false
        Task {
            do {
                try await main.setAutoConnect(isOn)
            } catch {
                failed = true
            }
        }
    }
}
