import Foundation

public struct AccessPoint: Codable, Equatable, Identifiable, Sendable {
    public struct Radio: Codable, Equatable, Sendable {
        public var band: Band
        public var channel: Int?
        public var widthMHz: Int?
        public var retriesPercent: Double?
        // The rest come from the older endpoints and may be missing.
        public var txPowerDBm: Int?
        public var powerMode: String?
        public var utilizationPercent: Double?
        public var clientCount: Int?

        public init(band: Band, channel: Int? = nil, widthMHz: Int? = nil, retriesPercent: Double? = nil,
                    txPowerDBm: Int? = nil, powerMode: String? = nil, utilizationPercent: Double? = nil, clientCount: Int? = nil) {
            self.band = band
            self.channel = channel
            self.widthMHz = widthMHz
            self.retriesPercent = retriesPercent
            self.txPowerDBm = txPowerDBm
            self.powerMode = powerMode
            self.utilizationPercent = utilizationPercent
            self.clientCount = clientCount
        }
    }

    public var id: String
    public var name: String
    public var model: String?
    public var mac: String?
    public var online: Bool
    public var firmwareUpdatable: Bool
    public var radios: [Radio]
    public var bssids: [String]
    public var wirelessUplink: Bool?

    public init(id: String, name: String, model: String? = nil, mac: String? = nil, online: Bool = true,
                firmwareUpdatable: Bool = false, radios: [Radio] = [], bssids: [String] = [], wirelessUplink: Bool? = nil) {
        self.id = id
        self.name = name
        self.model = model
        self.mac = mac.flatMap(MACAddress.normalize)
        self.online = online
        self.firmwareUpdatable = firmwareUpdatable
        self.radios = radios
        self.bssids = bssids.compactMap(MACAddress.normalize)
        self.wirelessUplink = wirelessUplink
    }
}

/// The settings of one Wi-Fi network that affect roaming. Everything else UniFi says about
/// it, which can include the password, is dropped while reading.
public struct WifiNetwork: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var isEnabled: Bool
    /// UniFi's simplified kind for smart home devices, without most of these settings.
    public var isForSmartHome: Bool
    // Nil means that UniFi doesn't say, not that it's off.
    public var fastRoaming: Bool?
    public var bssTransition: Bool?
    public var bandSteering: Bool?
    /// In dBm. Nil means off, where UniFi offers it.
    public var handoffThreshold5: Int?
    /// The slowest speed for basic traffic, in Mbps.
    public var minimumRate2: Double?
    /// True when only chosen access points carry this network.
    public var isLimitedToSomeAccessPoints: Bool

    public init(id: String, name: String, isEnabled: Bool = true, isForSmartHome: Bool = false, fastRoaming: Bool? = nil, bssTransition: Bool? = nil,
                bandSteering: Bool? = nil, handoffThreshold5: Int? = nil, minimumRate2: Double? = nil, isLimitedToSomeAccessPoints: Bool = false) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.isForSmartHome = isForSmartHome
        self.fastRoaming = fastRoaming
        self.bssTransition = bssTransition
        self.bandSteering = bandSteering
        self.handoffThreshold5 = handoffThreshold5
        self.minimumRate2 = minimumRate2
        self.isLimitedToSomeAccessPoints = isLimitedToSomeAccessPoints
    }
}

/// A device on Wi-Fi, as UniFi sees it.
public struct WirelessDevice: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var mac: String?
    public var accessPointID: String?
    /// How strongly the access point hears it. Only the older endpoints say.
    public var signal: Int?
    public var band: Band?

    public init(id: String, name: String, mac: String? = nil, accessPointID: String? = nil, signal: Int? = nil, band: Band? = nil) {
        self.id = id
        self.name = name
        self.mac = mac.flatMap(MACAddress.normalize)
        self.accessPointID = accessPointID
        self.signal = signal
        self.band = band
    }
}

public struct UniFiSnapshot: Codable, Equatable, Sendable {
    public var date: Date
    public var siteName: String
    public var accessPoints: [AccessPoint]
    /// The access point UniFi says this Mac is connected to.
    public var thisMacAccessPointID: String?
    /// How strongly the access point hears this Mac. Often weaker than the reverse.
    public var thisMacSignalAtAP: Int?
    public var hasExtendedStats: Bool
    public var networks: [WifiNetwork] = []
    public var devices: [WirelessDevice] = []

    public init(date: Date, siteName: String, accessPoints: [AccessPoint], thisMacAccessPointID: String? = nil,
                thisMacSignalAtAP: Int? = nil, hasExtendedStats: Bool = false) {
        self.date = date
        self.siteName = siteName
        self.accessPoints = accessPoints
        self.thisMacAccessPointID = thisMacAccessPointID
        self.thisMacSignalAtAP = thisMacSignalAtAP
        self.hasExtendedStats = hasExtendedStats
    }

    /// The cloud answers from any network, and away from home another device can have this
    /// Mac's IP address. So drop the match unless the Mac uses one of these access points.
    public mutating func forgetThisMac(unlessOn bssid: String?) {
        guard APDirectory(snapshot: self).name(bssid.flatMap(MACAddress.normalize)) == nil else { return }
        thisMacAccessPointID = nil
        thisMacSignalAtAP = nil
    }
}

/// The only way the app talks to UniFi. It can GET and nothing else, so no code
/// path can change a setting even if the API key would allow it.
public protocol ReadOnlyTransport: Sendable {
    func get(_ url: URL, headers: [String: String]) async throws -> (status: Int, body: Data)
}

public enum UniFiError: LocalizedError, Equatable {
    case badAddress, unauthorized, notFound, http(Int), unexpectedResponse, noSites
    case cloudUnauthorized, cloudForbidden, cloudBusy, cloudCannotReachConsole, noConsoles

    public var errorDescription: String? {
        switch self {
        case .badAddress: return "Enter your console's local address, such as 192.168.1.1."
        case .unauthorized: return "The console rejected the API key. Check that you copied all of it and that it hasn't been revoked."
        case .notFound: return "This console doesn't offer the UniFi Network API. Update the UniFi Network application, then try again."
        case .http(let code): return "The console answered with error \(code)."
        case .unexpectedResponse: return "The console's answer wasn't in the expected format. Check that this address is your UniFi console."
        case .noSites: return "The API key can't see any UniFi sites."
        case .cloudUnauthorized: return "UniFi rejected the API key. The cloud needs one made at unifi.ui.com, not one made on the console."
        case .cloudForbidden: return "This API key can't reach the Network app on your console. Make one at unifi.ui.com that includes your console and Network, with the account that owns the console."
        case .cloudBusy: return "UniFi's cloud is limiting requests. Wait a minute, then try again."
        case .cloudCannotReachConsole: return "UniFi's cloud couldn't reach your console. Check that it's online and that remote access is turned on."
        case .noConsoles: return "The API key can't see any UniFi consoles. Make it with the account that owns the console."
        }
    }
}

/// A console that a key from unifi.ui.com can see.
public struct CloudConsole: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
}

/// The same Network API is offered by the console itself and, through Ubiquiti's
/// connector, by api.ui.com. Only the start of the address and the key differ.
public struct UniFiClient: Sendable {
    public static let cloud = URL(string: "https://api.ui.com")!

    let base: URL
    /// Comes before every path. Set for the connector only.
    var prefix = ""
    var isCloud = false
    let apiKey: String
    let transport: any ReadOnlyTransport

    public init(address: String, apiKey: String, transport: any ReadOnlyTransport) throws {
        self.base = try Self.baseURL(from: address)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.transport = transport
    }

    private init(cloudKey: String, transport: any ReadOnlyTransport) {
        base = Self.cloud
        isCloud = true
        apiKey = cloudKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.transport = transport
    }

    public init(cloudConsole id: String, apiKey: String, transport: any ReadOnlyTransport) {
        self.init(cloudKey: apiKey, transport: transport)
        prefix = "v1/connector/consoles/\(id)/"
    }

    public static func cloudConsoles(apiKey: String, transport: any ReadOnlyTransport) async throws -> [CloudConsole] {
        let client = UniFiClient(cloudKey: apiKey, transport: transport)
        var consoles: [CloudConsole] = []
        var next: String?
        repeat {
            let page = try await client.request("v1/hosts", query: next.map { "nextToken=\($0)" })
            guard case .array(let hosts) = page["data"] else { throw UniFiError.unexpectedResponse }
            for host in hosts where host["isBlocked"].bool != true {
                guard let id = host["id"].string else { continue }
                let state = host["reportedState"]
                consoles.append(CloudConsole(id: id, name: state["name"].string ?? state["hostname"].string ?? "Console \(id.prefix(12))"))
            }
            // A page without hosts ends it, so that a repeated token can't loop forever.
            next = hosts.isEmpty ? nil : page["nextToken"].string
        } while next != nil && consoles.count < 1000
        if consoles.isEmpty { throw UniFiError.noConsoles }
        return consoles
    }

    /// Whether the key could change settings on a console. "Read Only" at unifi.ui.com covers
    /// Site Manager, not the connector, so ask. Nil if UniFi doesn't say.
    public static func cloudKeyCanWrite(apiKey: String, transport: any ReadOnlyTransport) async -> Bool? {
        let answer = try? await UniFiClient(cloudKey: apiKey, transport: transport).request("v1/whoami")
        return answer?["data"]["reach"].array.first { $0["surface"].string == "connector" }?["writes"].bool
    }

    /// Accepts "192.168.1.1", "unifi.local:8443" or an https URL. Plain http is
    /// refused because it would expose the API key.
    public static func baseURL(from address: String) throws -> URL {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil
        else { throw UniFiError.badAddress }
        var clean = URLComponents()
        clean.scheme = "https"
        clean.host = host
        clean.port = parts.port
        guard let url = clean.url else { throw UniFiError.badAddress }
        return url
    }

    private func site() async throws -> (id: String, reference: String, name: String?) {
        let sites = try await list("sites")
        guard let site = sites.first(where: { $0["internalReference"].string == "default" }) ?? sites.first,
              let id = site["id"].string
        else { throw UniFiError.noSites }
        return (id, site["internalReference"].string ?? "default", site["name"].string)
    }

    public func snapshot(localIP: String?, now: Date = Date()) async throws -> UniFiSnapshot {
        let site = try await site()
        let siteID = site.id

        var accessPoints: [AccessPoint] = []
        for device in try await list("sites/\(siteID)/devices") {
            guard let id = device["id"].string,
                  device["features"].names.contains("accessPoint") || device["interfaces"].names.contains("radios")
            else { continue }
            let path = "sites/\(siteID)/devices/\(id)"
            // Offline devices and older versions may not answer these.
            let details = try? await get(path)
            var stats = try? await get(path + "/statistics/latest")
            if stats == nil { stats = try? await get(path + "/statistics") }
            accessPoints.append(Self.accessPoint(id: id, device: device, details: details ?? .null, stats: stats ?? .null))
        }

        // Names tell access points apart, but UniFi names new ones after their model.
        let sameName = Dictionary(grouping: accessPoints, by: \.name)
        for (index, ap) in accessPoints.enumerated() where sameName[ap.name]!.count > 1 {
            accessPoints[index].name += " (\((ap.mac ?? ap.id).suffix(5)))"
        }

        var snapshot = UniFiSnapshot(date: now, siteName: site.name ?? "UniFi", accessPoints: accessPoints)
        snapshot.networks = await networks(siteID: siteID)
        if let clients = try? await list("sites/\(siteID)/clients") {
            snapshot.devices = Self.devices(clients)
            if let localIP { snapshot.thisMacAccessPointID = clients.first { $0["ipAddress"].string == localIP }?["uplinkDeviceId"].string }
        }
        await addExtendedStats(to: &snapshot, site: site.reference, localIP: localIP)
        return snapshot
    }

    /// Only the devices, for checking often. Three requests.
    public func devices() async throws -> [WirelessDevice] {
        let site = try await site()
        var devices = Self.devices(try await list("sites/\(site.id)/clients"))
        if let stats = try? await clientStats(site: site.reference) { Self.addSignals(stats, to: &devices) }
        return devices
    }

    private static func devices(_ clients: [JSONValue]) -> [WirelessDevice] {
        clients.compactMap { client in
            guard client["type"].string == "WIRELESS", let id = client["id"].string else { return nil }
            return WirelessDevice(id: id, name: client["name"].string ?? client["macAddress"].string ?? "Unnamed device",
                                  mac: client["macAddress"].string, accessPointID: client["uplinkDeviceId"].string)
        }
    }

    private static func addSignals(_ stats: [JSONValue], to devices: inout [WirelessDevice]) {
        let byMAC = Dictionary(stats.compactMap { stat in stat["mac"].string.flatMap(MACAddress.normalize).map { ($0, stat) } }, uniquingKeysWith: { $1 })
        for index in devices.indices {
            guard let stat = devices[index].mac.flatMap({ byMAC[$0] }) else { continue }
            devices[index].signal = stat["signal"].int
            devices[index].band = band(code: stat["radio"].string)
        }
    }

    /// Older versions of UniFi Network don't offer this, which leaves the list empty.
    private func networks(siteID: String) async -> [WifiNetwork] {
        var networks: [WifiNetwork] = []
        for overview in (try? await list("sites/\(siteID)/wifi/broadcasts")) ?? [] {
            guard let id = overview["id"].string, let details = try? await get("sites/\(siteID)/wifi/broadcasts/\(id)") else { continue }
            networks.append(Self.network(id: id, details))
        }
        return networks
    }

    static func network(id: String, _ json: JSONValue) -> WifiNetwork {
        WifiNetwork(
            id: id, name: json["name"].string ?? "Wi-Fi",
            isEnabled: json["enabled"].bool ?? true,
            isForSmartHome: json["type"].string == "IOT_OPTIMIZED",
            fastRoaming: json["securityConfiguration"]["fastRoamingEnabled"].bool,
            bssTransition: json["bssTransitionEnabled"].bool,
            bandSteering: json["bandSteeringEnabled"].bool,
            handoffThreshold5: json["handoffSuggestionsConfiguration"]["band5GHzRssiThreshold"].int,
            minimumRate2: json["basicDataRateKbpsByFrequencyGHz"]["2.4"].double.map { $0 / 1000 },
            isLimitedToSomeAccessPoints: json["broadcastingDeviceFilter"]["type"].string != nil)
    }

    static func accessPoint(id: String, device: JSONValue, details: JSONValue, stats: JSONValue) -> AccessPoint {
        var radios: [AccessPoint.Radio] = details["interfaces"]["radios"].array.compactMap { radio in
            guard let band = band(gigahertz: radio["frequencyGHz"].double) else { return nil }
            return .init(band: band, channel: radio["channel"].int, widthMHz: radio["channelWidthMHz"].int,
                         powerMode: radio["txPowerMode"].string?.lowercased())
        }
        for radio in stats["interfaces"]["radios"].array {
            guard let band = band(gigahertz: radio["frequencyGHz"].double),
                  let index = radios.firstIndex(where: { $0.band == band }) else { continue }
            radios[index].retriesPercent = radio["txRetriesPct"].double
        }
        return AccessPoint(
            id: id,
            name: device["name"].string ?? device["model"].string ?? "Access point",
            model: device["model"].string,
            mac: device["macAddress"].string,
            online: device["state"].string.map { $0.uppercased() == "ONLINE" } ?? true,
            firmwareUpdatable: device["firmwareUpdatable"].bool ?? false,
            radios: radios
        )
    }

    /// Airtime use, transmit power and BSSIDs exist only in the older endpoints.
    /// Ubiquiti doesn't document API keys for them, so failure is expected on some
    /// consoles and leaves the snapshot as it was.
    private func addExtendedStats(to snapshot: inout UniFiSnapshot, site: String, localIP: String?) async {
        guard let devices = try? await olderEndpoint("device", site: site),
              !devices.isEmpty
        else { return }
        snapshot.hasExtendedStats = Self.mergeExtended(devices, into: &snapshot)

        guard let clients = try? await clientStats(site: site) else { return }
        Self.addSignals(clients, to: &snapshot.devices)
        guard let localIP, let me = clients.first(where: { $0["ip"].string == localIP })
        else { return }
        snapshot.thisMacSignalAtAP = me["signal"].int
        if snapshot.thisMacAccessPointID == nil, let apMAC = me["ap_mac"].string.flatMap(MACAddress.normalize) {
            snapshot.thisMacAccessPointID = snapshot.accessPoints.first { $0.mac == apMAC }?.id
        }
    }

    private func clientStats(site: String) async throws -> [JSONValue] { try await olderEndpoint("sta", site: site) }

    private func olderEndpoint(_ name: String, site: String) async throws -> [JSONValue] {
        guard let site = site.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { throw UniFiError.unexpectedResponse }
        return try await request("proxy/network/api/s/\(site)/stat/\(name)")["data"].array
    }

    static func mergeExtended(_ devices: [JSONValue], into snapshot: inout UniFiSnapshot) -> Bool {
        var matched = false
        for device in devices {
            guard let mac = device["mac"].string.flatMap(MACAddress.normalize),
                  let index = snapshot.accessPoints.firstIndex(where: { $0.mac == mac }) else { continue }
            matched = true
            var ap = snapshot.accessPoints[index]
            ap.bssids = device["vap_table"].array.compactMap { $0["bssid"].string.flatMap(MACAddress.normalize) }
            if let uplink = device["uplink"]["type"].string { ap.wirelessUplink = uplink == "wireless" }
            for (table, isStats) in [("radio_table", false), ("radio_table_stats", true)] {
                for entry in device[table].array {
                    guard let band = band(code: entry["radio"].string) else { continue }
                    if !ap.radios.contains(where: { $0.band == band }) { ap.radios.append(.init(band: band)) }
                    let r = ap.radios.firstIndex { $0.band == band }!
                    // "auto" is a valid channel setting, so only take numbers.
                    ap.radios[r].channel = ap.radios[r].channel ?? entry["channel"].int
                    if isStats {
                        ap.radios[r].txPowerDBm = entry["tx_power"].int
                        ap.radios[r].utilizationPercent = entry["cu_total"].double
                        ap.radios[r].clientCount = entry["num_sta"].int
                    } else {
                        ap.radios[r].powerMode = ap.radios[r].powerMode ?? entry["tx_power_mode"].string
                        ap.radios[r].widthMHz = ap.radios[r].widthMHz ?? entry["ht"].int
                    }
                }
            }
            snapshot.accessPoints[index] = ap
        }
        return matched
    }

    private static func band(gigahertz: Double?) -> Band? {
        switch gigahertz {
        case 2.4: return .ghz2
        case 5: return .ghz5
        case 6: return .ghz6
        default: return nil
        }
    }

    private static func band(code: String?) -> Band? {
        switch code {
        case "ng": return .ghz2
        case "na": return .ghz5
        case "6e": return .ghz6
        default: return nil
        }
    }

    // MARK: Requests

    private func get(_ path: String, query: String? = nil) async throws -> JSONValue {
        try await request("proxy/network/integration/v1/" + path, query: query)
    }

    private func list(_ path: String) async throws -> [JSONValue] {
        var items: [JSONValue] = []
        while true {
            let page = try await get(path, query: "offset=\(items.count)&limit=100")
            guard case .array(let data) = page["data"] else { throw UniFiError.unexpectedResponse }
            items += data
            if data.isEmpty || items.count >= (page["totalCount"].int ?? 0) { return items }
        }
    }

    private func request(_ path: String, query: String? = nil) async throws -> JSONValue {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        parts.path = "/" + prefix + path
        parts.query = query
        guard let url = parts.url else { throw UniFiError.badAddress }
        let (status, body) = try await transport.get(url, headers: ["X-API-KEY": apiKey, "Accept": "application/json"])
        switch status {
        case 200..<300: break
        case 401 where isCloud: throw UniFiError.cloudUnauthorized
        case 403 where isCloud: throw UniFiError.cloudForbidden
        case 429 where isCloud: throw UniFiError.cloudBusy
        case 408 where isCloud, 502 where isCloud: throw UniFiError.cloudCannotReachConsole
        case 401, 403: throw UniFiError.unauthorized
        case 404: throw UniFiError.notFound
        default: throw UniFiError.http(status)
        }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: body) else { throw UniFiError.unexpectedResponse }
        return json
    }
}

/// Turns BSSIDs into access point names.
public struct APDirectory: Equatable, Sendable {
    private struct Base: Equatable, Sendable {
        var octets: [UInt8]
        var name: String
    }

    private var byBSSID: [String: String] = [:]
    private var bases: [Base] = []

    /// `learned` holds BSSIDs seen while UniFi reported which access point this Mac was on.
    /// `known` stands in for the snapshot while there is none.
    public init(snapshot: UniFiSnapshot? = nil, known: [AccessPoint] = [], learned: [String: String] = [:]) {
        let accessPoints = snapshot?.accessPoints ?? (known.isEmpty ? nil : known)
        bases = (accessPoints ?? []).compactMap { ap in ap.mac.flatMap(Self.octets).map { Base(octets: $0, name: ap.name) } }
        // A learned name that UniFi no longer lists is from before a rename.
        let current = accessPoints.map { Set($0.map(\.name)) }
        byBSSID = learned.filter { current?.contains($0.value) ?? true }
        for ap in accessPoints ?? [] { ap.bssids.forEach { byBSSID[$0] = ap.name } }
    }

    public func name(_ bssid: String?) -> String? {
        guard let bssid else { return nil }
        return byBSSID[bssid] ?? Self.octets(bssid).flatMap(nameByHardware)
    }

    private static func octets(_ mac: String) -> [UInt8]? {
        MACAddress.normalize(mac)?.split(separator: ":").compactMap { UInt8($0, radix: 16) }
    }

    /// UniFi access points derive each BSSID from their own address. All change the first
    /// octet or count up the last. Some change the fourth too, so that is the second choice.
    /// Nil if two access points fit equally well.
    private func nameByHardware(_ bssid: [UInt8]) -> String? {
        var fits = bases.filter { $0.octets[1...4] == bssid[1...4] }
        if fits.isEmpty {
            fits = bases.filter { base in
                [1, 2, 4].allSatisfy { base.octets[$0] == bssid[$0] } && bssid[5] &- base.octets[5] < 16
            }
        }
        return fits.count == 1 ? fits[0].name : nil
    }

    /// Same value for every radio and network of one access point.
    public func identity(_ bssid: String) -> String {
        name(bssid) ?? MACAddress.hardwareKey(bssid) ?? bssid
    }

    /// A name for display, falling back to the end of the BSSID.
    public func label(_ bssid: String?) -> String {
        guard let bssid else { return "Unknown access point" }
        return name(bssid) ?? "AP …\(bssid.suffix(8))"
    }
}
