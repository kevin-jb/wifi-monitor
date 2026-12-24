import Foundation
import SystemConfiguration

/// How this Mac reaches the network, read from the system's own state.
struct Route: Equatable, Sendable {
    var gateway: String?
    var localIP: String?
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
        let service = keys.compactMap(value).first { $0["InterfaceName"] as? String == interface }
        let primaryInterface = primary?["PrimaryInterface"] as? String
        return Route(
            gateway: service?["Router"] as? String ?? (primaryInterface == interface ? primary?["Router"] as? String : nil),
            localIP: (service?["Addresses"] as? [String])?.first,
            otherRouteActive: primaryInterface != nil && primaryInterface != interface)
    }
}
