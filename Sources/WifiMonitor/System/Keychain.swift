import Foundation
import Security

/// Stores the UniFi API keys in the login keychain. One for each route, so that the
/// console's own key is never sent to the cloud, or the other way round.
enum Keychain {
    private static func query(_ route: ConsoleRoute) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "WiFi Monitor",
            kSecAttrAccount: route == .cloud ? "UniFi cloud API key" : "UniFi API key",
        ]
    }

    static func read(_ route: ConsoleRoute) -> String? {
        var item: CFTypeRef?
        let lookup = query(route).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ key: String, for route: ConsoleRoute) -> Bool {
        delete(route)
        return SecItemAdd(query(route).merging([kSecValueData: Data(key.utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ route: ConsoleRoute) { SecItemDelete(query(route) as CFDictionary) }
}
