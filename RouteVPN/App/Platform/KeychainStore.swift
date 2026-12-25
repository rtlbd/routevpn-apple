// SPDX-License-Identifier: MIT

import Foundation
import Security

/// `SecretStore` in the app's own Keychain group: this phone only (never in a backup or iCloud),
/// readable after the first unlock. Never logs values.
final class KeychainStore: SecretStore {
    private let service: String

    init(service: String) {
        self.service = service
    }

    private func query(_ key: SecretKey) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key.rawValue]
    }

    func data(for key: SecretKey) -> Data? {
        var query = self.query(key)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status != errSecSuccess && status != errSecItemNotFound {
            wg_log(.error, message: "Keychain: could not read \(key.rawValue): \(status)")
        }
        return result as? Data
    }

    func set(_ data: Data, for key: SecretKey) {
        let status = Self.upsert(query(key), data: data)
        if status != errSecSuccess { wg_log(.error, message: "Keychain: could not store \(key.rawValue): \(status)") }
    }

    func remove(_ key: SecretKey) {
        SecItemDelete(query(key) as CFDictionary)
    }

    fileprivate static func upsert(_ query: [CFString: Any], data: Data) -> OSStatus {
        let values: [CFString: Any] = [
            kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        return SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
    }
}

/// The tunnel configuration (it holds the private key), in the Keychain group shared with the
/// tunnel extension. One item, updated in place, so the reference in the VPN profile stays valid.
enum TunnelConfigStore {
    private static var query: [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "RouteVPN tunnel", kSecAttrAccount: "RouteVPN"
        ]
        query[kSecAttrAccessGroup] = FileManager.appGroupId
        return query
    }

    /// Stores `config` and returns the reference for `passwordReference`.
    static func save(_ config: String) -> Data? {
        let status = KeychainStore.upsert(query, data: Data(config.utf8))
        guard status == errSecSuccess else {
            wg_log(.error, message: "Keychain: could not store the tunnel configuration: \(status)")
            return nil
        }
        return reference()
    }

    static func reference() -> Data? {
        var query = self.query
        query[kSecReturnPersistentRef] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func remove() {
        SecItemDelete(query as CFDictionary)
    }
}
