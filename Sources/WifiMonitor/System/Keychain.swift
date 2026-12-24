import Foundation
import Security

/// Stores the UniFi API key in the login keychain.
enum Keychain {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "WiFi Monitor",
        kSecAttrAccount: "UniFi API key",
    ]

    static func read() -> String? {
        var item: CFTypeRef?
        let lookup = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        delete()
        return SecItemAdd(query.merging([kSecValueData: Data(key.utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}
