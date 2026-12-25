// SPDX-License-Identifier: MIT

import SwiftUI

@main
struct RouteVPNApp: App {
    @StateObject private var model = AppModel.make()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Logger.configureGlobal(tagged: "APP", withFilePath: FileManager.logFileURL?.path)
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(.dark)
                .tint(Palette.link)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { model.becameActive() }
        }
    }
}

struct RootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            switch model.phase {
            case .launching:
                Image("logo").resizable().frame(width: 88, height: 88).accessibilityHidden(true)
            case .signedOut(let flow):
                AuthView(flow: flow, pages: model.pages)
            case .signedIn(let main):
                MainView(main: main, vpn: main.vpn)
            }
        }
        .foregroundColor(Palette.text)
    }
}
