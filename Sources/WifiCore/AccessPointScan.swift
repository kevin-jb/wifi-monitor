import Foundation

public enum RoomRoaming: Equatable, Sendable {
    /// This access point was at least 10 dB stronger than the one in use.
    case stronger(name: String, difference: Int)
    case fine

    /// Nil if the scan can't tell, because it failed or macOS hid the names.
    public init?(link: WifiSample, heard: [HeardNetwork], directory: APDirectory) {
        guard let ssid = link.ssid, link.bssid != nil, link.band != nil,
              heard.contains(where: { $0.ssid == ssid && $0.bssid != nil }) else { return nil }
        if let better = Diagnosis.betterAccessPoint(than: link, heard: heard, directory: directory) {
            self = .stronger(name: directory.label(better.bssid), difference: better.rssi - link.rssi)
        } else {
            self = .fine
        }
    }

    public init?(room: RoomSummary, directory: APDirectory) {
        self.init(link: room.typicalLink, heard: room.measurement.heard, directory: directory)
    }
}

/// One scan for the access points of the network this Mac is on.
public struct AccessPointScan: Equatable, Sendable {
    /// One band of one access point.
    public struct Radio: Identifiable, Equatable, Sendable {
        public var name: String
        public var band: Band
        public var channel: Int
        public var rssi: Int
        /// The Mac was connected to it when the scan finished.
        public var isInUse: Bool
        public var bssid: String
        public var id: String
    }

    public var date: Date
    public var heard: [HeardNetwork]
    public var link: WifiSample

    public init(date: Date, heard: [HeardNetwork], link: WifiSample) {
        self.date = date
        self.heard = heard
        self.link = link
    }

    /// Your own access points, strongest first. Neighbours are left out.
    public func radios(directory: APDirectory) -> [Radio] {
        var networks = heard
        // Scans sometimes miss the access point in use.
        if let bssid = link.bssid, let channel = link.channel, let band = link.band, !heard.contains(where: { $0.bssid == bssid }) {
            networks.append(HeardNetwork(ssid: link.ssid, bssid: bssid, rssi: link.rssi, channel: channel, band: band))
        }
        func id(_ bssid: String, _ band: Band) -> String { directory.identity(bssid) + "|" + band.rawValue }
        let inUse = link.bssid.flatMap { bssid in link.band.map { id(bssid, $0) } }
        // Guest and smart home networks come from the same radio, so keep its strongest reading.
        var strongest: [String: Radio] = [:]
        for network in networks {
            guard let bssid = network.bssid else { continue }
            let isSameNetwork = network.ssid != nil && network.ssid == link.ssid
            guard isSameNetwork || directory.name(bssid) != nil else { continue }
            let id = id(bssid, network.band)
            if let known = strongest[id], known.rssi >= network.rssi { continue }
            strongest[id] = Radio(name: directory.label(bssid), band: network.band, channel: network.channel, rssi: network.rssi, isInUse: id == inUse, bssid: bssid, id: id)
        }
        return strongest.values.sorted { ($1.rssi, $0.id) < ($0.rssi, $1.id) }
    }

    /// Access points UniFi knows that this scan didn't hear. Empty if some radio couldn't
    /// be named, because it could belong to one of them.
    public func notHeard(snapshot: UniFiSnapshot?, directory: APDirectory) -> [AccessPoint] {
        let own = heard.filter { $0.ssid != nil && $0.ssid == link.ssid }.compactMap(\.bssid) + [link.bssid].compactMap { $0 }
        guard own.allSatisfy({ directory.name($0) != nil }) else { return [] }
        let names = Set(radios(directory: directory).map(\.name))
        return (snapshot?.accessPoints ?? []).filter { !names.contains($0.name) }
    }
}
