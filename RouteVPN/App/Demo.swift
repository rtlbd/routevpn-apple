// SPDX-License-Identifier: MIT

#if DEBUG
import Foundation
import SwiftUI

/// The app with a made-up server and tunnel, for looking at the screens in a simulator, where
/// packet tunnels do not run. Debug builds only, with the launch argument `-demo <screen>` (the
/// names are in `arrange` and `make`). Nothing goes to the network or the Keychain.
@MainActor
enum Demo {
    private static let signedOut: Set<String> = ["login", "register", "password", "code", "reset"]
    private static var screen: String? { UserDefaults.standard.string(forKey: "demo") }

    static func make() -> AppModel? {
        guard let screen = screen, let defaults = UserDefaults(suiteName: "demo") else { return nil }
        defaults.removePersistentDomain(forName: "demo")
        let secrets = DemoSecrets()
        if !signedOut.contains(screen) {
            let user = AccountUser(id: "demo", kind: .email, email: "you@example.com", name: "Your Name")
            secrets.set(StoredSession(refreshToken: "demo", user: user), for: .session)
            let key = DeviceKeyPair.generate()
            secrets.set(key, for: .deviceKey)
            secrets.set(RegisteredDevice(id: "d1", publicKey: key.publicKey), for: .device)
        }
        let tunnel = DemoTunnel()
        if screen == "connected" { tunnel.turnOn(since: Date().addingTimeInterval(-765)) }
        return AppModel(
            transport: DemoTransport(active: screen != "expired"), secrets: secrets,
            local: LocalStore(defaults: defaults), tunnel: tunnel
        )
    }

    /// Goes on to the sign-in screen that was asked for.
    static func arrange(_ flow: AuthFlow) {
        let email = "you@example.com"
        Task {
            switch screen {
            case "register":
                flow.openRegister()
            case "password":
                await flow.submit(identifier: email)
            case "code":
                flow.openRegister()
                await flow.submitRegistration(
                    name: "Your Name", email: "new@example.com", password: "demo-password", confirmation: "demo-password"
                )
            case "reset":
                await flow.submit(identifier: email)
                flow.openForgot()
                await flow.submitForgot(email: email)
            default:
                break
            }
        }
    }

    static func arrange(_ main: MainModel) {
        let pages: [String: MenuPage?] = [
            "menu": nil, "devices": .devices, "settings": .settings, "faq": .page(.faq), "about": .about
        ]
        if let screen = screen, let page = pages[screen] {
            main.tab = .menu
            // The menu has to be on screen, and the pages loaded, before it can open one.
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                main.menuPage = page
            }
        }
        if screen == "locations" { main.showsLocations = true }
    }
}

private final class DemoSecrets: SecretStore {
    private var values: [SecretKey: Data] = [:]
    func data(for key: SecretKey) -> Data? { values[key] }
    func set(_ data: Data, for key: SecretKey) { values[key] = data }
    func remove(_ key: SecretKey) { values[key] = nil }
}

private final class DemoTunnel: AppTunnel {
    func turnOn(since: Date) {
        let traffic = Traffic(
            downloaded: 1_200_000_000, uploaded: 186_000_000, downloadPerSecond: 12_400_000, uploadPerSecond: 2_100_000
        )
        show(status: .connected, since: since, traffic: traffic)
    }

    override func start(config: String) async throws {
        show(status: .connecting, since: nil, traffic: nil)
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        turnOn(since: Date())
    }

    override func stop() async {
        show(status: .down, since: nil, traffic: nil)
    }
}

private struct DemoTransport: HTTPTransport {
    let active: Bool

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: nil
        ) else { throw URLError(.badURL) }
        try await Task.sleep(nanoseconds: 300_000_000)
        return (Data("{\"data\":\(answer(to: url.lastPathComponent, request))}".utf8), response)
    }

    private func answer(to path: String, _ request: URLRequest) -> String {
        let tokens = #"{"access_token":"demo","refresh_token":"demo"}"#
        let day = ISO8601DateFormatter()
        let end = day.string(from: Date().addingTimeInterval(active ? 29 * 86_400 : -86_400))
        let plan = #"{"id":"s","status":"\#(active ? "active" : "expired")","plan":{"code":"monthly","name":"monthly"},"device_limit":3,"devices_used":2,"ends_at":"\#(end)"}"#
        switch path {
        case "identify":
            let isNew = String(data: request.httpBody ?? Data(), encoding: .utf8)?.contains("new@") == true
            return isNew ? #"{"exists":false}"# : #"{"exists":true,"email_verified":true}"#
        case "login": return #"{"mfa_required":false,"tokens":\#(tokens)}"#
        case "refresh": return tokens
        case "profile": return #"{"id":"demo","kind":"email","email":"you@example.com","display_name":"Your Name"}"#
        case "current": return active ? plan : "null"
        case "subscriptions": return "[\(plan)]"
        case "servers": return """
            [{"region_code":"sg","country_code":"SG","cities":["Singapore"],"load":"low","allowed":true},
             {"region_code":"de","country_code":"DE","cities":["Frankfurt"],"load":"medium","allowed":true},
             {"region_code":"in","country_code":"IN","cities":["Mumbai"],"load":"low","allowed":true},
             {"region_code":"us-east","country_code":"US","cities":["New York"],"load":"low","allowed":true},
             {"region_code":"us-west","country_code":"US","cities":["Los Angeles"],"load":"high","allowed":true}]
            """
        case "devices" where request.httpMethod == "POST": return #"{"id":"d1","name":"iPhone"}"#
        case "devices": return """
            [{"id":"d1","name":"iPhone","last_seen_at":"2026-12-20T08:00:00Z"},{"id":"d2","name":"Pixel 8","last_seen_at":"2026-12-18T08:00:00Z"}]
            """
        case "faq", "privacy", "terms": return """
            {"page":"\(path)","version":1,"updated_at":"2026-12-20T10:00:00Z","sections":[
             {"title":{"en":"How do I connect?","bn":"কীভাবে কানেক্ট করব?"},
              "text":{"en":"Tap the round button.\\n- Allow the VPN the first time.","bn":"গোল বাটনটি চাপুন।\\n- প্রথমবার ভিপিএনের অনুমতি দিন।"}},
             {"title":{"en":"Can I choose a country?","bn":"দেশ বেছে নেওয়া যায়?"},
              "text":{"en":"Yes, under Locations.","bn":"হ্যাঁ, লোকেশন থেকে।"}}]}
            """
        case "connect": return """
            {"id":"c","status":"active","server":{"region_code":"sg","country_code":"SG","city":"Singapore"},"config":{"text":"[Interface]"}}
            """
        default: return "{}"
        }
    }
}
#endif
