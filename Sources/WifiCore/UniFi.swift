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
        public var minimumRSSI: MinimumRSSI?

        /// Below it, the access point sends a device away.
        public enum MinimumRSSI: Codable, Equatable, Sendable { case off, dBm(Int) }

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

    /// Added to a name that another access point has too. It's part of the address, so
    /// `ShareNames` takes it out of anything that leaves this Mac.
    var nameEnd: String { " (\((mac ?? id).suffix(5)))" }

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

public struct UniFiSnapshot: Codable, Equatable, Sendable {
    public var date: Date
    public var siteName: String
    public var accessPoints: [AccessPoint]
    /// The access point UniFi says this Mac is connected to.
    public var thisMacAccessPointID: String?
    /// How strongly the access point hears this Mac. Often weaker than the reverse.
    public var thisMacSignalAtAP: Int?
    public var hasExtendedStats: Bool
    // Only read when a scan starts. Nil if it wasn't, or if UniFi refused.
    public var networks: [Network]?
    public var devices: [Device]?
    /// What UniFi didn't send. Nil if an earlier version read this.
    public var refused: [Refusal]?

    /// One of your Wi-Fi networks. UniFi sends its password along, and that isn't kept.
    public struct Network: Codable, Equatable, Sendable {
        /// For showing you which one it is. It never leaves this Mac.
        public var name: String
        public var isOn: Bool?
        public var isForSmartHome: Bool?
        public var bands: [Band]?
        public var security: String?
        public var fastRoaming: Bool?
        public var bssTransition: Bool?
        public var bandSteering: Bool?
    }

    /// Another device on Wi-Fi. Its name isn't kept, because it often holds a person's.
    public struct Device: Codable, Equatable, Sendable {
        /// Such as "Smartphone". Nil if UniFi has no name for it.
        public var type: String?
        public var band: Band?
        public var accessPointID: String?
        /// How strongly the access point hears it.
        public var signalDBm: Int?
    }

    public struct Refusal: Codable, Equatable, Sendable {
        public enum What: String, Codable, Sendable { case channels, retries, thisMac, power, networks, signals, types }
        public var what: What
        /// Such as "error 404".
        public var reason: String

        init(_ what: What, _ reason: String) {
            self.what = what
            self.reason = reason
        }
    }

    public init(date: Date, siteName: String, accessPoints: [AccessPoint], thisMacAccessPointID: String? = nil,
                thisMacSignalAtAP: Int? = nil, hasExtendedStats: Bool = false) {
        self.date = date
        self.siteName = siteName
        self.accessPoints = accessPoints
        self.thisMacAccessPointID = thisMacAccessPointID
        self.thisMacSignalAtAP = thisMacSignalAtAP
        self.hasExtendedStats = hasExtendedStats
    }

    fileprivate func id(ofAccessPoint mac: JSONValue) -> String? {
        mac.string.flatMap(MACAddress.normalize).flatMap { mac in accessPoints.first { $0.mac == mac }?.id }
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

    /// `full` also reads Wi-Fi settings and other devices.
    public func snapshot(localIP: String?, full: Bool = false, now: Date = Date()) async throws -> UniFiSnapshot {
        var refused: [UniFiSnapshot.Refusal] = []
        func note(_ what: UniFiSnapshot.Refusal.What, _ error: Error) {
            if !refused.contains(where: { $0.what == what }) { refused.append(.init(what, Self.refusal(error))) }
        }
        let sites = try await list("sites")
        guard let site = sites.first(where: { $0["internalReference"].string == "default" }) ?? sites.first,
              let siteID = site["id"].string
        else { throw UniFiError.noSites }

        var accessPoints: [AccessPoint] = []
        for device in try await list("sites/\(siteID)/devices") {
            guard let id = device["id"].string,
                  device["features"].names.contains("accessPoint") || device["interfaces"].names.contains("radios")
            else { continue }
            let path = "sites/\(siteID)/devices/\(id)"
            var details = JSONValue.null, stats = JSONValue.null
            // Offline devices and older versions may not answer these.
            let isOnline = device["state"].string?.uppercased() != "OFFLINE"
            do { details = try await get(path) } catch { if isOnline { note(.channels, error) } }
            do { stats = try await get(path + "/statistics/latest") } catch {
                if let older = try? await get(path + "/statistics") { stats = older } else if isOnline { note(.retries, error) }
            }
            accessPoints.append(Self.accessPoint(id: id, device: device, details: details, stats: stats))
        }

        // Names tell access points apart, but UniFi names new ones after their model.
        let sameName = Dictionary(grouping: accessPoints, by: \.name)
        for (index, ap) in accessPoints.enumerated() where sameName[ap.name]!.count > 1 {
            accessPoints[index].name += ap.nameEnd
        }

        var snapshot = UniFiSnapshot(date: now, siteName: site["name"].string ?? "UniFi", accessPoints: accessPoints)
        if let localIP {
            do { snapshot.thisMacAccessPointID = try await list("sites/\(siteID)/clients").first { $0["ipAddress"].string == localIP }?["uplinkDeviceId"].string } catch { note(.thisMac, error) }
        }
        if full {
            let path = "sites/\(siteID)/wifi/broadcasts"
            do {
                var networks: [UniFiSnapshot.Network] = []
                for network in try await list(path).prefix(Self.networkLimit) {
                    var details = JSONValue.null
                    if let id = network["id"].string { do { details = try await get(path + "/" + id) } catch { note(.networks, error) } }
                    networks.append(Self.network(network, details: details))
                }
                snapshot.networks = networks
            } catch { note(.networks, error) }
        }

        // Airtime use, transmit power, BSSIDs and the signal of devices exist only in the older
        // endpoints. Ubiquiti doesn't document API keys for them, so failure is expected on some
        // consoles and leaves the snapshot as it was.
        let older = "proxy/network/api/s/" + (site["internalReference"].string?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "default")
        do { snapshot.hasExtendedStats = Self.mergeExtended(try await request(older + "/stat/device")["data"].array, into: &snapshot) } catch { note(.power, error) }
        if full || localIP != nil && snapshot.hasExtendedStats {
            do {
                let clients = try await request(older + "/stat/sta")["data"].array
                if let localIP, let me = clients.first(where: { $0["ip"].string == localIP }) {
                    snapshot.thisMacSignalAtAP = me["signal"].int
                    snapshot.thisMacAccessPointID = snapshot.thisMacAccessPointID ?? snapshot.id(ofAccessPoint: me["ap_mac"])
                }
                if full {
                    var types: [Int: String] = [:]
                    do { types = try await deviceTypes() } catch { note(.types, error) }
                    snapshot.devices = clients.filter { ($0["ip"].string == nil || $0["ip"].string != localIP) && $0["is_wired"].bool != true && $0["ap_mac"].string != nil }.map {
                        .init(type: $0["dev_cat"].int.flatMap { types[$0] }, band: Self.band(code: $0["radio"].string), accessPointID: snapshot.id(ofAccessPoint: $0["ap_mac"]), signalDBm: $0["signal"].int)
                    }
                }
            } catch { note(.signals, error) }
        }
        snapshot.refused = refused
        return snapshot
    }

    /// Far more than a home has. Each takes a request.
    private static let networkLimit = 20

    /// Picks single fields, because the password is in there too.
    private static func network(_ listed: JSONValue, details: JSONValue) -> UniFiSnapshot.Network {
        func field(_ name: String) -> JSONValue { if case .null = details[name] { listed[name] } else { details[name] } }
        let security = field("securityConfiguration"), bands = field("broadcastingFrequenciesGHz").array.compactMap { band(gigahertz: $0.double) }
        let roaming = [security["fastRoamingEnabled"].bool, security["wpa3FastRoamingEnabled"].bool].compactMap { $0 }
        return .init(name: field("name").string ?? "", isOn: field("enabled").bool, isForSmartHome: field("type").string.map { $0 == "IOT_OPTIMIZED" }, bands: bands.isEmpty ? nil : bands,
                     security: security["type"].string.flatMap { securityTypes[$0] }, fastRoaming: roaming.isEmpty ? nil : roaming.contains(true),
                     bssTransition: field("bssTransitionEnabled").bool, bandSteering: field("bandSteeringEnabled").bool)
    }

    private static let securityTypes = [
        "OPEN": "open", "WPA2_PERSONAL": "WPA2 Personal", "WPA3_PERSONAL": "WPA3 Personal", "WPA2_WPA3_PERSONAL": "WPA2 or WPA3, Personal",
        "WPA2_ENTERPRISE": "WPA2 Enterprise", "WPA3_ENTERPRISE": "WPA3 Enterprise", "WPA2_WPA3_ENTERPRISE": "WPA2 or WPA3, Enterprise",
    ]

    /// UniFi numbers the types of devices, and only the console's own list says what the
    /// numbers mean.
    private func deviceTypes() async throws -> [Int: String] {
        guard case .object(let types) = try await request("proxy/network/v2/api/fingerprint_devices/0")["dev_type_ids"] else { throw UniFiError.unexpectedResponse }
        var names: [Int: String] = [:]
        for (number, name) in types {
            // Plain words only, so that nothing else can get in here.
            guard let number = Int(number), let name = name.string, name.count <= 40, name.contains(where: \.isLetter),
                  name.unicodeScalars.allSatisfy({ $0.value < 128 && ($0.properties.isAlphabetic || " /&-,()".unicodeScalars.contains($0)) }) else { continue }
            names[number] = name
        }
        return names
    }

    static func accessPoint(id: String, device: JSONValue, details: JSONValue, stats: JSONValue) -> AccessPoint {
        var radios: [AccessPoint.Radio] = details["interfaces"]["radios"].array.compactMap { radio in
            guard let band = band(gigahertz: radio["frequencyGHz"].double) else { return nil }
            return .init(band: band, channel: radio["channel"].int, widthMHz: radio["channelWidthMHz"].int)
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
                        ap.radios[r].powerMode = entry["tx_power_mode"].string
                        ap.radios[r].widthMHz = ap.radios[r].widthMHz ?? entry["ht"].int
                        ap.radios[r].minimumRSSI = entry["min_rssi_enabled"].bool.flatMap { $0 ? entry["min_rssi"].int.map { .dBm($0) } : .off }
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

    // MARK: The check

    /// Which fields this key can read, for deciding what the app can use. It names fields and
    /// their types, so that no password, name or address can be in it.
    public func check() async throws -> String {
        let sites = try await list("sites")
        guard let site = sites.first(where: { $0["internalReference"].string == "default" }) ?? sites.first, let id = site["id"].string else { throw UniFiError.noSites }
        let safeSite = (site["internalReference"].string ?? "default").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "default"
        var lines: [String] = []

        /// Several addresses of one kind share an outline.
        func add(_ title: String, _ shown: String, _ paths: [String]) async -> [JSONValue] {
            var outline = FieldOutline(), refused: Set<String> = [], answers: [JSONValue] = []
            for path in paths {
                do {
                    let answer = try await request(path)
                    outline.add(answer)
                    answers.append(answer)
                } catch { refused.insert(Self.refusal(error)) }
            }
            lines += ["", "\(title), \(shown)"]
            if paths.isEmpty { lines.append("  Not asked, because there's nothing to ask for") }
            lines += refused.sorted().map { "  Refused: " + $0 } + outline.lines.map { "  " + $0 }
            return answers
        }
        let official = "proxy/network/integration/v1/sites/\(id)/", older = "proxy/network/api/s/\(safeSite)/", limit = 20
        func ids(_ answers: [JSONValue]) -> [String] { answers.flatMap { $0["data"].array }.compactMap { $0["id"].string }.prefix(limit).map { $0 } }

        let devices = ids(await add("Devices", "sites/…/devices", [official + "devices"]))
        _ = await add("Details of each device", "devices/…", devices.map { official + "devices/" + $0 })
        _ = await add("Readings of each device", "devices/…/statistics/latest", devices.map { official + "devices/\($0)/statistics/latest" })
        _ = await add("Connected devices", "sites/…/clients", [official + "clients"])
        let networks = ids(await add("Wi-Fi networks", "sites/…/wifi/broadcasts", [official + "wifi/broadcasts"]))
        _ = await add("Settings of each Wi-Fi network", "wifi/broadcasts/…", networks.map { official + "wifi/broadcasts/" + $0 })
        _ = await add("Older device list", "stat/device", [older + "stat/device"])
        let clients = await add("Older list of connected devices", "stat/sta", [older + "stat/sta"])
        _ = await add("Older Wi-Fi settings", "rest/wlanconf", [older + "rest/wlanconf"])
        // Its numbers would fill pages, so only what the app makes of them.
        lines += ["", "Names of device types, v2/api/fingerprint_devices/0"]
        do {
            let types = try await deviceTypes(), used = Set(clients.flatMap { $0["data"].array }.compactMap { $0["dev_cat"].int }), unnamed = used.filter { types[$0] == nil }.sorted()
            lines += ["  \(types.count) names", "  In use without a name: " + (unnamed.isEmpty ? "none" : unnamed.map(String.init).joined(separator: ", "))]
        } catch { lines.append("  Refused: " + Self.refusal(error)) }
        return lines.dropFirst().joined(separator: "\n")
    }

    /// Only the kind of error, because others can name an address.
    private static func refusal(_ error: Error) -> String {
        switch error as? UniFiError {
        case .http(let code): "error \(code)"
        case .unauthorized, .cloudUnauthorized, .cloudForbidden: "error 401 or 403"
        case .notFound: "error 404"
        case .cloudBusy: "too many requests"
        case .cloudCannotReachConsole: "the console can't be reached"
        case .unexpectedResponse: "the answer isn't as expected"
        default: "no answer"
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
    /// Those UniFi lists, or listed last.
    public let accessPoints: [AccessPoint]

    /// `learned` holds BSSIDs seen while UniFi reported which access point this Mac was on.
    /// `known` stands in for the snapshot while there is none.
    public init(snapshot: UniFiSnapshot? = nil, known: [AccessPoint] = [], learned: [String: String] = [:]) {
        let accessPoints = snapshot?.accessPoints ?? (known.isEmpty ? nil : known)
        self.accessPoints = accessPoints ?? []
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
        return name(bssid) ?? Self.unnamedLabel(bssid)
    }

    static func unnamedLabel(_ bssid: String) -> String { "AP …\(bssid.suffix(8))" }
}
