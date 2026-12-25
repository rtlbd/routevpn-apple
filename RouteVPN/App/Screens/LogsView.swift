// SPDX-License-Identifier: MIT

import SwiftUI

/// The app's and the tunnel's log, for troubleshooting with support.
struct LogsView: View {
    @StateObject private var log = LogReader()
    @State private var file: SharedFile?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(log.lines) { line in
                        Text(verbatim: line.text).font(.caption.monospaced()).textSelection(.enabled).id(line.id)
                    }
                    Color.clear.frame(height: MainView.barSpace).id(-1)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }
            .onChange(of: log.lines.count) { _ in
                proxy.scrollTo(-1, anchor: .bottom)
            }
        }
        .foregroundColor(Palette.text)
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(tr("settings_log_viewer_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { file = log.export() } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel(tr("ios_share_logs"))
            }
        }
        .sheet(item: $file) { ShareSheet(url: $0.url) }
        .task {
            while !Task.isCancelled {
                log.fetch()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

@MainActor
private final class LogReader: ObservableObject {
    struct Line: Identifiable {
        let id: Int
        let text: String
    }

    @Published private(set) var lines: [Line] = []
    private let helper = LogViewHelper(logFilePath: FileManager.logFileURL?.path)
    private var next = 0

    func fetch() {
        helper?.fetchLogEntriesSinceLastFetch { [weak self] entries in
            guard let self = self, !entries.isEmpty else { return }
            self.lines += entries.enumerated().map { Line(id: self.next + $0.offset, text: $0.element.text()) }
            self.next += entries.count
        }
    }

    func export() -> SharedFile? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("routevpn-log.txt")
        try? FileManager.default.removeItem(at: url)
        guard Logger.global?.writeLog(to: url.path) == true else { return nil }
        return SharedFile(url: url)
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
