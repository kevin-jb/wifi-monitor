import Foundation
import SystemConfiguration

/// How this Mac reaches the network, read from the system's own state.
struct Route: Equatable, Sendable {
    var gateway: String?
    var localIP: String?
    /// The servers that look up names for the Wi-Fi network, in the order macOS uses them.
    var dnsServers: [String] = []
    /// True when Ethernet or a VPN carries traffic instead of Wi-Fi.
    var otherRouteActive: Bool

    static func current(interface: String) -> Route {
        guard let store = SCDynamicStoreCreate(nil, "WifiMonitor" as CFString, nil, nil) else {
            return Route(otherRouteActive: false)
        }
        func value(_ key: String) -> [String: Any]? {
            SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
        }
        let primary = value("State:/Network/Global/IPv4")
        let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPv4" as CFString) as? [String] ?? []
        let match = keys.lazy.compactMap { key in value(key).map { (key: key, value: $0) } }.first { $0.value["InterfaceName"] as? String == interface }
        let service = match?.value
        // One set by hand takes the place of the network's own.
        let dns = match.flatMap { match in
            ["Setup:", "State:"].lazy.compactMap { value($0 + match.key.dropFirst("State:".count).dropLast("IPv4".count) + "DNS")?["ServerAddresses"] as? [String] }
                .first { !$0.isEmpty }
        }
        let primaryInterface = primary?["PrimaryInterface"] as? String
        return Route(
            gateway: service?["Router"] as? String ?? (primaryInterface == interface ? primary?["Router"] as? String : nil),
            localIP: (service?["Addresses"] as? [String])?.first,
            dnsServers: dns ?? [],
            otherRouteActive: primaryInterface != nil && primaryInterface != interface)
    }
}
