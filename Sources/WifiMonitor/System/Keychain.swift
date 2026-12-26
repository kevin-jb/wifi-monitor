import Foundation
import Security

/// Stores the UniFi API keys in the login keychain. One for each route, so that the
/// console's own key is never sent to the cloud, or the other way round.
///
/// macOS may ask for the keychain password at every read, because each build of the app
/// counts as a different one. So a key is read once and then remembered until the app quits.
@MainActor
enum Keychain {
    private static var known: [ConsoleRoute: String] = [:]

    private static func query(_ route: ConsoleRoute) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "WiFi Monitor",
            kSecAttrAccount: route == .cloud ? "UniFi cloud API key" : "UniFi API key",
        ]
    }

    /// Never makes macOS ask, because it doesn't touch the key itself.
    static func hasKey(_ route: ConsoleRoute) -> Bool {
        known[route] != nil || SecItemCopyMatching(query(route) as CFDictionary, nil) == errSecSuccess
    }

    static func read(_ route: ConsoleRoute) -> String? {
        if let key = known[route] { return key }
        var item: CFTypeRef?
        let lookup = query(route).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        known[route] = String(data: data, encoding: .utf8)
        return known[route]
    }

    /// False if this key was already in use.
    @discardableResult
    static func save(_ key: String, for route: ConsoleRoute) -> Bool {
        if known[route] == key { return false }
        delete(route)
        if SecItemAdd(query(route).merging([kSecValueData: Data(key.utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess { known[route] = key }
        return true
    }

    static func delete(_ route: ConsoleRoute) {
        known[route] = nil
        SecItemDelete(query(route) as CFDictionary)
    }
}
