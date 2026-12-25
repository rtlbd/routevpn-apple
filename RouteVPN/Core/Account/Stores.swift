// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation

/// What the app keeps in the Keychain.
enum SecretKey: String, CaseIterable {
    case session
    case deviceKey = "device_key"
    case device
}

/// Secrets at rest: the Keychain in the app, memory in tests. A value that cannot be read counts as
/// missing. Implementations never log values.
protocol SecretStore {
    func data(for key: SecretKey) -> Data?
    func set(_ data: Data, for key: SecretKey)
    func remove(_ key: SecretKey)
}

extension SecretStore {
    func value<T: Decodable>(_ type: T.Type, for key: SecretKey) -> T? {
        data(for: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func set<T: Encodable>(_ value: T, for key: SecretKey) {
        if let data = try? JSONEncoder().encode(value) { set(data, for: key) }
    }
}

/// This phone's WireGuard key pair, both keys in Base64. The private key never leaves the phone.
struct DeviceKeyPair: Codable, Equatable {
    let privateKey: String
    let publicKey: String

    static func generate() -> DeviceKeyPair {
        var bytes = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        // Clamped as WireGuard stores keys; the public key is the same either way.
        bytes[bytes.startIndex] &= 248
        bytes[bytes.endIndex - 1] = (bytes[bytes.endIndex - 1] & 127) | 64
        // 32 bytes are always a valid Curve25519 private key.
        guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes) else {
            preconditionFailure("not a 32-byte key")
        }
        return DeviceKeyPair(
            privateKey: bytes.base64EncodedString(),
            publicKey: key.publicKey.rawRepresentation.base64EncodedString()
        )
    }
}

/// This phone as a device of the account: the Core's id and the public key it was registered with.
struct RegisteredDevice: Codable, Equatable {
    let id: String
    let publicKey: String
}

/// What the screens showed last for the signed-in account, shown again at once and offline.
struct AccountSnapshot: Codable, Equatable {
    let accountId: String
    var subscription: Subscription?
    var regions: [Region]?
    var lastServer: ServerInfo?
}

/// Settings without secrets: UserDefaults in the app and in tests.
final class LocalStore {
    static let recentMax = 3

    private enum Key {
        static let snapshot = "account_snapshot"
        static let location = "selected_location"
        static let recent = "recent_locations"
        static let pages = "app_pages"
        static let autoConnect = "auto_connect"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var snapshot: AccountSnapshot? {
        get { defaults.data(forKey: Key.snapshot).flatMap { try? JSONDecoder().decode(AccountSnapshot.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.snapshot) }
    }

    /// The pages written in the Core; public, kept after sign-out.
    var pages: [AppPage: PageContent] {
        get {
            let stored = defaults.data(forKey: Key.pages).flatMap { try? JSONDecoder().decode([PageContent].self, from: $0) } ?? []
            return Dictionary(stored.map { ($0.page, $0) }) { first, _ in first }
        }
        set { defaults.set(try? JSONEncoder().encode(Array(newValue.values)), forKey: Key.pages) }
    }

    /// The VPN comes back by itself after a restart or a network change. Kept after sign-out.
    var autoConnect: Bool {
        get { defaults.bool(forKey: Key.autoConnect) }
        set { defaults.set(newValue, forKey: Key.autoConnect) }
    }

    /// AUTO or a region code.
    var location: String {
        RegionCode.normalize(defaults.string(forKey: Key.location))
    }

    /// Regions picked before, newest first.
    var recentLocations: [String] {
        defaults.stringArray(forKey: Key.recent) ?? []
    }

    func select(location code: String) {
        defaults.set(code, forKey: Key.location)
        defaults.set(Self.pushRecent(recentLocations, code), forKey: Key.recent)
    }

    func clearLocation() {
        defaults.removeObject(forKey: Key.location)
        defaults.removeObject(forKey: Key.recent)
    }

    /// `recent` after picking `code`; AUTO leaves it as it is.
    static func pushRecent(_ recent: [String], _ code: String) -> [String] {
        guard code != RegionCode.auto else { return recent }
        return Array(([code] + recent.filter { $0 != code }).prefix(recentMax))
    }
}
