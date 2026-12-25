import Foundation

/// Which access point each device used, for as long as the app has been watching.
/// Kept in memory only.
public struct DeviceHistory: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        var accessPointID: String?
        var since: Date
        var switches = 0
        /// Checks in a row with a weak signal on the same access point.
        var weakChecks = 0
    }

    /// Weaker than this, a device should be looking for another access point.
    static let weakSignal = -70
    /// About ten minutes of checks. A device passing through the garden isn't stuck.
    static let weakChecksWhenStuck = 10

    private(set) var entries: [String: Entry] = [:]
    public private(set) var started: Date?

    public init() {}

    public mutating func record(_ devices: [WirelessDevice], at date: Date) {
        if started == nil { started = date }
        for device in devices {
            var entry = entries[device.id] ?? Entry(accessPointID: device.accessPointID, since: date)
            if entry.accessPointID != device.accessPointID {
                entry = Entry(accessPointID: device.accessPointID, since: date, switches: entry.switches + 1)
            }
            // A missing reading says nothing either way.
            if let signal = device.signal { entry.weakChecks = signal <= Self.weakSignal ? entry.weakChecks + 1 : 0 }
            entries[device.id] = entry
        }
    }

    func isStuck(_ device: WirelessDevice) -> Bool { (entries[device.id]?.weakChecks ?? 0) >= Self.weakChecksWhenStuck }
}

/// Puts three things side by side: where the Mac was on the wrong access point, the UniFi
/// settings that affect that, and where the other devices are. Every rule is a plain threshold.
public struct RoamingAnalysis: Sendable {
    public struct RoomRow: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var room: String
        public var date: Date
        public var accessPoint: String
        public var signal: Int
        /// A clearly stronger access point that the Mac ignored.
        public var better: String?
        public var betterSignal: Int?
        /// In how many of this room's checks the Mac was on the wrong one, whenever they were.
        public var wrongChecks: Int
        public var checks: Int
    }

    public struct Advice: Identifiable, Equatable, Sendable {
        public var id: String
        /// A warning if measurements show the problem it helps with.
        public var severity: Finding.Severity
        public var title: String
        public var reason: String
        public var steps: String
    }

    public struct Setting: Identifiable, Equatable, Sendable {
        public enum Verdict: Equatable, Sendable { case fine, consider, unknown }
        public var id: String { name }
        public var name: String
        public var value: String
        public var verdict: Verdict
        public var meaning: String
    }

    public struct NetworkSettings: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var isForSmartHome: Bool
        public var settings: [Setting]
    }

    public struct DeviceRow: Identifiable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var accessPoint: String
        public var signal: Int?
        public var band: Band?
        public var since: Date?
        public var switches: Int
        public var isStuck: Bool
    }

    public let rooms: [RoomRow]
    public let advice: [Advice]
    public let networks: [NetworkSettings]
    public let devices: [DeviceRow]
    /// False if UniFi gave no signal strengths, so stuck devices can't be found.
    public let knowsSignals: Bool

    /// `measurements` are all that count, not only the newest of each room.
    public init(rooms summaries: [RoomSummary], allRooms: [Room] = [], measurements: [RoomMeasurement] = [], recordings: [Recording] = [], unifi: UniFiSnapshot?,
                directory: APDirectory, history: DeviceHistory = DeviceHistory()) {
        let diagnosis = Diagnosis(rooms: summaries, allRooms: allRooms, recordings: recordings, unifi: unifi, directory: directory)

        // Rooms: the newest scan of each, from a measurement or a walk.
        var links: [UUID: (date: Date, link: WifiSample, heard: [HeardNetwork])] = [:]
        for room in summaries where !room.measurement.heard.isEmpty { links[room.id] = (room.measurement.date, room.typicalLink, room.measurement.heard) }
        for (scan, _) in diagnosis.walkScans where !scan.heard.isEmpty && scan.date > links[scan.roomID]?.date ?? .distantPast {
            links[scan.roomID] = (scan.date, scan.link, scan.heard)
        }
        // The newest one alone can look fine just because the Mac had rejoined Wi-Fi.
        var checks: [UUID: (wrong: Int, all: Int)] = [:]
        func count(_ room: UUID, _ link: WifiSample, _ heard: [HeardNetwork]) {
            guard link.bssid != nil, !heard.isEmpty else { return }
            let isWrong = Diagnosis.betterAccessPoint(than: link, heard: heard, directory: directory) != nil
            let old = checks[room] ?? (0, 0)
            checks[room] = (old.wrong + (isWrong ? 1 : 0), old.all + 1)
        }
        for measurement in measurements.isEmpty ? summaries.map(\.measurement) : measurements {
            guard let summary = RoomSummary(room: Room(id: measurement.roomID, name: ""), measurement: measurement, bestDownMbps: nil) else { continue }
            count(measurement.roomID, summary.typicalLink, measurement.heard)
        }
        for (scan, _) in diagnosis.walkScans { count(scan.roomID, scan.link, scan.heard) }

        let order = allRooms.isEmpty ? summaries.map(\.room) : allRooms
        var stuckOn: [String: [Band]] = [:]
        var stuckNetworks: Set<String> = []
        rooms = order.compactMap { room in
            guard let (date, link, heard) = links[room.id], link.bssid != nil else { return nil }
            let better = Diagnosis.betterAccessPoint(than: link, heard: heard, directory: directory)
            let on = directory.label(link.bssid)
            if better != nil {
                if let band = link.band, stuckOn[on]?.contains(band) != true { stuckOn[on, default: []].append(band) }
                if let ssid = link.ssid { stuckNetworks.insert(ssid) }
            }
            return RoomRow(id: room.id, room: room.name, date: date, accessPoint: on, signal: link.rssi,
                           better: better.map { directory.label($0.bssid) }, betterSignal: better?.rssi,
                           wrongChecks: checks[room.id]?.wrong ?? 0, checks: checks[room.id]?.all ?? 0)
        }

        // Devices
        let accessPoints = unifi?.accessPoints ?? []
        let names = Dictionary(accessPoints.map { ($0.id, $0.name) }, uniquingKeysWith: { $1 })
        devices = (unifi?.devices ?? []).map { device in
            let entry = history.entries[device.id]
            return DeviceRow(id: device.id, name: device.name, accessPoint: device.accessPointID.flatMap { names[$0] } ?? "Unknown",
                             signal: device.signal, band: device.band, since: entry?.since, switches: entry?.switches ?? 0, isStuck: history.isStuck(device))
        }.sorted { a, b in
            if a.isStuck != b.isStuck { return a.isStuck }
            if a.accessPoint != b.accessPoint { return a.accessPoint < b.accessPoint }
            return (a.signal ?? 0, a.name, a.id) < (b.signal ?? 0, b.name, b.id)
        }
        knowsSignals = devices.contains { $0.signal != nil }

        // Settings
        let enabled = (unifi?.networks ?? []).filter(\.isEnabled)
        networks = enabled.map { NetworkSettings(id: $0.id, name: $0.name, isForSmartHome: $0.isForSmartHome, settings: Self.settings($0)) }

        // Advice
        let stuckRooms = rooms.filter { $0.better != nil }
        let stuckDevices = devices.filter(\.isStuck)
        let used = Set(links.values.compactMap(\.link.ssid))
        // The networks you measured, or all of them if none was.
        let standard = enabled.filter { !$0.isForSmartHome }
        let focus = standard.filter { used.contains($0.name) }.isEmpty ? standard : standard.filter { used.contains($0.name) }
        let seen = Self.evidence(stuckRooms, stuckDevices)
        let losesTraffic = diagnosis.findings().contains { $0.topic == .roamGap }
        var advice: [Advice] = []

        for (name, bands) in stuckOn.sorted(by: { $0.key < $1.key }) {
            let radios = accessPoints.first { $0.name == name }?.radios ?? []
            for band in bands {
                let mode = radios.first { $0.band == band }?.powerMode
                guard mode != "low", mode != "disabled" else { continue }
                let where_ = stuckRooms.filter { $0.accessPoint == name }
                    .map { "\($0.room) (\($0.signal) dBm, while \($0.better!) was at \($0.betterSignal!) dBm)" }
                advice.append(Advice(
                    id: "power-\(name)-\(band.rawValue)", severity: .warning,
                    title: "Turn down the \(band.rawValue) power of \(name)",
                    reason: "Your Mac held on to it in \(Self.list(where_)). Macs only start looking for another access point at about -75 dBm, so one that's heard well everywhere is never let go."
                        + (mode.map { " Its power is set to \($0.capitalized)." } ?? ""),
                    steps: "In UniFi, open UniFi Devices, choose \(name), then its radio settings. Set \(band.rawValue) transmit power one step lower, such as \(mode == "medium" ? "Medium to Low" : "High or Auto to Medium"). Go back if a room it should cover becomes weak."))
            }
        }

        func settingsAdvice(_ id: String, _ networks: [WifiNetwork], severity: Finding.Severity, title: String, reason: String, steps: String) {
            guard !networks.isEmpty else { return }
            advice.append(Advice(id: id, severity: severity, title: title + " for " + Self.list(networks.map(\.name)), reason: reason,
                                 steps: "In UniFi, open Settings > WiFi, choose the network, then its advanced settings. " + steps))
        }
        func isMeasured(_ networks: [WifiNetwork]) -> Bool { !stuckDevices.isEmpty || networks.contains { stuckNetworks.contains($0.name) } }

        let noTransition = focus.filter { $0.bssTransition == false }
        settingsAdvice("bss-transition", noTransition, severity: isMeasured(noTransition) ? .warning : .info, title: "Turn on BSS Transition",
                       reason: "It lets access points suggest a better one to a device. Most phones and laptops listen." + (isMeasured(noTransition) ? seen : ""),
                       steps: "Turn on BSS Transition.")

        let limited = focus.filter(\.isLimitedToSomeAccessPoints)
        settingsAdvice("limited", limited, severity: isMeasured(limited) ? .warning : .info, title: "Check which access points are chosen",
                       reason: "Only some access points carry this network. Devices can't move to one that doesn't.",
                       steps: "Unless you did this on purpose, let all access points broadcast it.")

        let noHandoff = focus.filter { $0.handoffThreshold5 == nil }
        // Only when something is stuck, because it's off on most healthy networks too.
        if isMeasured(noHandoff) {
            settingsAdvice("handoff", noHandoff, severity: .info, title: "Try handoff suggestions",
                           reason: "UniFi can suggest a move once a device's 5 GHz signal falls below a level you choose. Try it if lower power and BSS Transition aren't enough.",
                           steps: "Turn on handoff suggestions for 5 GHz, starting at about -70 dBm. Not every version shows this setting.")
        }

        let noFast = focus.filter { $0.fastRoaming == false }
        settingsAdvice("fast-roaming", noFast, severity: losesTraffic ? .warning : .info, title: "Try Fast Roaming",
                       reason: "It shortens the gap when a device switches. It doesn't make a device switch sooner."
                           + (losesTraffic ? " Your last walk lost traffic during a switch, so it could help." : ""),
                       steps: "Turn on Fast Roaming. Some older smart home devices can't join with it on, so check yours afterwards.")

        for band in [Band.ghz5, .ghz6, .ghz2] {
            let sharing = Self.sharing(accessPoints, band)
            if sharing.count > 1 {
                advice.append(Advice(
                    id: "channel-\(band.rawValue)", severity: .warning, title: "Give your access points different \(band.rawValue) channels",
                    reason: "\(Self.list(sharing.map { "\($0.name) (\($0.channel))" })) use overlapping channels, so they take turns. This doesn't stop roaming, but it slows every one of them.",
                    steps: "In UniFi, open UniFi Devices and set each one's \(band.rawValue) channel by hand. "
                        + (band == .ghz2 ? "Use 1, 6 and 11, at 20 MHz." : "If there aren't enough free ones, reduce the channel width first.")
                        + " Access points linked by wireless mesh have to share one."))
            }
        }
        self.advice = advice.enumerated().sorted { ($1.element.severity, $0.offset) < ($0.element.severity, $1.offset) }.map(\.element)
    }

    static func settings(_ network: WifiNetwork) -> [Setting] {
        func onOff(_ value: Bool?) -> String { value.map { $0 ? "On" : "Off" } ?? "Not reported" }
        func verdict(_ value: Bool?) -> Setting.Verdict { value.map { $0 ? .fine : .consider } ?? .unknown }
        let slow = network.minimumRate2.map { $0 < 6 }
        let reach = Setting(name: "Access points", value: network.isLimitedToSomeAccessPoints ? "Only some" : "All", verdict: network.isLimitedToSomeAccessPoints ? .consider : .fine,
                            meaning: "Which access points carry this network. Devices can only move between those.")
        let rate = Setting(name: "Slowest 2.4 GHz rate", value: network.minimumRate2.map { "\($0.formatted(.number.locale(Locale(identifier: "en_US")))) Mbps" } ?? "Not reported",
                           verdict: slow.map { $0 ? .consider : .fine } ?? .unknown,
                           meaning: "The lowest speed the network allows for basic traffic. At 1 or 2 Mbps, devices can stay connected from very far away. 6 Mbps ends that sooner, but devices with only old 802.11b radios can't join.")
        // UniFi doesn't offer the others for this kind.
        if network.isForSmartHome { return [reach, rate] }
        return [
            Setting(name: "BSS Transition", value: onOff(network.bssTransition), verdict: verdict(network.bssTransition),
                    meaning: "Lets access points suggest a better one to a device. The device still decides."),
            Setting(name: "Fast Roaming", value: onOff(network.fastRoaming), verdict: verdict(network.fastRoaming),
                    meaning: "Shortens the gap when a device switches. It doesn't make it switch sooner. Some older smart home devices can't join with it on."),
            Setting(name: "Handoff suggestions", value: network.handoffThreshold5.map { "Below \($0) dBm" } ?? "Off", verdict: network.handoffThreshold5 == nil ? .consider : .fine,
                    meaning: "UniFi suggests a move once a device's 5 GHz signal falls below this level."),
            Setting(name: "Band Steering", value: onOff(network.bandSteering), verdict: verdict(network.bandSteering),
                    meaning: "Nudges devices from 2.4 GHz to the faster bands. It's about the band, not the access point."),
            rate, reach,
        ]
    }

    /// Working access points on overlapping channels. Those linked by mesh have no choice.
    private static func sharing(_ accessPoints: [AccessPoint], _ band: Band) -> [(name: String, channel: Int)] {
        let radios = accessPoints.filter { $0.online && $0.wirelessUplink != true }.compactMap { ap -> (name: String, channel: Int, width: Int?)? in
            guard let radio = ap.radios.first(where: { $0.band == band }), radio.powerMode != "disabled", let channel = radio.channel else { return nil }
            return (ap.name, channel, radio.widthMHz)
        }
        return radios.enumerated().filter { index, radio in
            radios.enumerated().contains { $0.offset != index && Channels.overlap((radio.channel, band, radio.width), ($0.element.channel, band, $0.element.width)) }
        }.map { ($0.element.name, $0.element.channel) }
    }

    private static func evidence(_ rooms: [RoomRow], _ devices: [DeviceRow]) -> String {
        var parts: [String] = []
        if !rooms.isEmpty { parts.append("Your Mac was on the wrong access point in \(list(rooms.map(\.room)))") }
        if !devices.isEmpty { parts.append("\(devices.count == 1 ? "one device has" : "\(devices.count) devices have") had a weak signal for ten checks in a row") }
        guard let first = parts.first else { return "" }
        let text = parts.count == 2 ? first + ", and " + parts[1] : first
        return " " + text.prefix(1).uppercased() + text.dropFirst() + "."
    }

    private static func list(_ items: [String]) -> String { Diagnosis.list(items) }
}
