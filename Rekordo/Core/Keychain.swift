import Foundation
import Security

/// The refresh token, kept exactly where the earlier app kept it (expo-secure-store), so an
/// update of the app is still signed in.
enum Keychain {
    static let refreshKey = "mc.refreshToken"
    private static let services = ["app:no-auth", "app:auth", "app"]

    private static func query(_ key: String, service: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrGeneric: Data(key.utf8), kSecAttrAccount: Data(key.utf8)]
    }

    enum Reading: Equatable { case found(String), absent, locked }

    static func read(_ key: String = refreshKey) -> Reading {
        for service in services {
            var q = query(key, service: service)
            q[kSecReturnData] = true
            q[kSecMatchLimit] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &item)
            if status == errSecSuccess, let data = item as? Data, let value = String(data: data, encoding: .utf8) { return .found(value) }
            // A phone that has not been unlocked yet still has the token. It is not signed out.
            if status == errSecInteractionNotAllowed { return .locked }
        }
        return .absent
    }

    @discardableResult
    static func write(_ value: String, _ key: String = refreshKey) -> Bool {
        var q = query(key, service: services[0])
        let data = [kSecValueData: Data(value.utf8)] as CFDictionary
        let updated = SecItemUpdate(q as CFDictionary, data)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        q[kSecValueData] = Data(value.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ key: String = refreshKey) {
        for service in services { SecItemDelete(query(key, service: service) as CFDictionary) }
    }
}
