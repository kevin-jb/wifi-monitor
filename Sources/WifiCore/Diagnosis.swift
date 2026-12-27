import Foundation

public struct Finding: Codable, Identifiable, Equatable, Sendable {
    public enum Severity: Int, Codable, Comparable, Sendable {
        case info, warning, critical
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    /// The kind of problem. The raw values are saved, so don't change them.
    public enum Topic: String, Codable, CaseIterable, Sendable {
        case sticky, weak, band, noise, link, slow, dns
        case crowded, ownOverlap = "own-overlap", oddChannel = "odd-channel"
        case internetLimit = "internet-limit", bufferbloat, internetLoss = "internet-loss"
        case lateRoam = "late-roam", roamGap = "roam-gap", bouncing, disconnects, routerDrops = "router-drops"
        case internetDrops = "internet-drops", unexplainedDrops = "unexplained-drops", dnsDrops = "dns-drops", patchy, delayed
        case offline, busy, retries, power, width, mesh, firmware

        /// Can disappear just because the Mac joined a different access point.
        var dependsOnAccessPointChoice: Bool { [.sticky, .weak, .band, .link, .slow].contains(self) }
        /// Depends on what other rooms measured, so the verdict on a check can still change.
        var comparesRooms: Bool { self == .slow }
        /// One finding covers every room it was seen in.
        var combinesRooms: Bool { [.dns, .crowded, .ownOverlap, .oddChannel, .internetLimit, .bufferbloat, .internetLoss].contains(self) }

        /// What it takes for the app to report it, for a reader who can't see the code. Keep
        /// it next to the numbers: change one, and change the other.
        var rule: String {
            switch self {
            case .sticky: "The Mac stayed on one access point although another of yours was at least 10 dB stronger on the same or a faster band."
            case .weak: "The signal is -70 dBm or weaker, and no clearly stronger access point of yours was available."
            case .band: "The Mac was on 2.4 GHz although your network was available on a faster band at -70 dBm or better."
            case .noise: "The signal is better than -70 dBm, but less than 20 dB above the noise."
            case .link: "To the router, 2% or more of the pings were lost, jitter was 10 ms or more, or the typical delay was 25 ms or more."
            case .slow: "The download ran at less than half the speed of the fastest spot, although the signal is better than -70 dBm."
            case .dns: "The internet answered pings, but none of the network's DNS servers answered."
            case .crowded: "At least 4 access points of neighbours on 2.4 GHz, or 3 on another band, overlap the channel in use at -80 dBm or stronger."
            case .ownOverlap: "Two of your own access points use overlapping channels, heard at -80 dBm or stronger."
            case .oddChannel: "The 2.4 GHz channel is not 1, 6 or 11."
            case .internetLimit: "Every spot reached at least 75% of the fastest download, and that is less than 35% of the Wi-Fi link rate."
            case .bufferbloat: "While the connection was busy, it managed fewer than 300 round trips per minute, as the median of spots with a signal better than -70 dBm."
            case .internetLoss: "At least 4% of the pings to the internet were lost, but less than 1% of those to the router."
            case .lateRoam: "During a recording, the Mac waited until -73 dBm or weaker before it moved to an access point at least 8 dB stronger."
            case .roamGap: "Two or more replies from the router were lost while the Mac switched access points."
            case .bouncing: "The Mac stayed in one place but switched access points 4 or more times within 5 minutes."
            case .disconnects: "Wi-Fi disconnected during a recording."
            case .routerDrops: "The router and the internet both stopped answering for at least two checks in a row while Wi-Fi was connected."
            case .internetDrops: "The internet stopped answering for at least two checks in a row while the router still answered."
            case .unexplainedDrops: "The internet stopped answering for at least two checks in a row, and this router never answers pings, so the side isn't known."
            case .dnsDrops: "No DNS server answered for at least two checks in a row while the internet did."
            case .patchy: "In a stretch of 5 minutes or longer, 5% or more of the replies were lost. A single stretch counts from 10% or 10 minutes."
            case .delayed: "In a stretch of 5 minutes or longer, replies typically took 100 ms or longer, for the internet on top of the router's delay."
            case .offline: "UniFi reports the access point as offline."
            case .busy: "UniFi reports that the channel is in use at least 60% of the time."
            case .retries: "UniFi reports that at least 20% of the transmissions had to be repeated."
            case .power: "The 2.4 GHz transmit power is set to High."
            case .width: "The 2.4 GHz channel is wider than 20 MHz."
            case .mesh: "The access point is connected by wireless mesh instead of a cable."
            case .firmware: "UniFi offers a firmware update for the access point."
            }
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, topic, severity, title, evidence, suggestions, sources, spotIDs = "roomIDs", accessPointID, band
    }

    /// The topic, and the spot, channel or access point it's about. Stays the same from
    /// one check to the next.
    public var id: String
    public var topic: Topic
    public var severity: Severity
    public var title: String
    /// What was measured.
    public var evidence: String
    /// Things to try, best first. The app never applies them.
    public var suggestions: [String]
    /// The checks that saw it.
    public var sources: [CheckSource]
    /// Empty if it isn't about particular rooms. Saved as `roomIDs` since before rooms had spots.
    public var spotIDs: [UUID]
    public var accessPointID: String?
    public var band: Band?

    init(_ topic: Topic, _ key: String? = nil, severity: Severity, title: String, evidence: String, suggestions: [String],
         sources: [CheckSource], spotIDs: [UUID] = [], accessPointID: String? = nil, band: Band? = nil) {
        id = topic.rawValue + (key.map { "-" + $0 } ?? "")
        self.topic = topic
        self.severity = severity
        self.title = title
        self.evidence = evidence
        self.suggestions = suggestions
        self.sources = sources
        self.spotIDs = spotIDs
        self.accessPointID = accessPointID
        self.band = band
    }

    init(_ topic: Topic, room: RoomSummary, severity: Severity, title: String, evidence: String, suggestions: [String]) {
        self.init(topic, room.id.uuidString, severity: severity, title: title, evidence: evidence, suggestions: suggestions,
                  sources: [CheckSource(room.measurement)], spotIDs: [room.id])
    }
}

/// Turns measurements into findings. Every rule is a plain threshold, so each
/// finding can state the numbers behind it.
public struct Diagnosis {
    let rooms: [RoomSummary]
    /// By spot.
    let placeNames: [UUID: String]
    let recordings: [Recording]
    let unifi: UniFiSnapshot?
    let directory: APDirectory

    /// `allRooms` names the rooms you've walked through but not measured.
    public init(rooms: [RoomSummary], allRooms: [Room] = [], recordings: [Recording] = [], unifi: UniFiSnapshot? = nil, directory: APDirectory? = nil) {
        self.rooms = rooms
        placeNames = Dictionary((allRooms.flatMap(\.places) + rooms.map(\.place)).map { ($0.id, $0.name) }, uniquingKeysWith: { _, new in new })
        self.recordings = recordings
        self.unifi = unifi
        self.directory = directory ?? APDirectory(snapshot: unifi)
    }

    /// Worst first, each problem once.
    public func findings() -> [Finding] {
        var newest: [String: Date] = [:]
        let all = sightings()
        for finding in all { newest[finding.id] = max(newest[finding.id] ?? .distantPast, finding.lastSource) }
        var shown: Set<String> = []
        return all.filter { $0.lastSource == newest[$0.id] && shown.insert($0.id).inserted }.enumerated()
            .sorted { ($1.element.severity, $0.offset) < ($0.element.severity, $1.offset) }
            .map(\.element)
    }

    /// The same problem can be in here twice, if a measurement and a recording both saw it.
    func sightings() -> [Finding] {
        signal() + walked() + interference() + localLink() + speed() + names() + recordings.flatMap(recorded) + accessPoints()
    }

    // MARK: Signal and access point choice

    /// A clearly stronger access point of the same network that the Mac could have used.
    /// Lower bands are ignored: 2.4 GHz almost always looks stronger but is slower.
    static func betterAccessPoint(than link: WifiSample, heard: [HeardNetwork], directory: APDirectory) -> HeardNetwork? {
        guard let ssid = link.ssid, let current = link.bssid, let band = link.band else { return nil }
        let rank: [Band: Int] = [.ghz2: 0, .ghz5: 1, .ghz6: 2]
        return heard
            .filter { heard in
                guard heard.ssid == ssid, let bssid = heard.bssid else { return false }
                return directory.identity(bssid) != directory.identity(current)
                    && rank[heard.band]! >= rank[band]! && heard.rssi - link.rssi >= 10
            }
            .max { $0.rssi < $1.rssi }
    }

    func betterAccessPoint(for room: RoomSummary) -> HeardNetwork? {
        Self.betterAccessPoint(than: room.typicalLink, heard: room.measurement.heard, directory: directory)
    }

    private func signal() -> [Finding] {
        rooms.flatMap { room -> [Finding] in
            var found: [Finding] = []
            let name = room.place.name
            let on = directory.label(room.link.bssid)

            if let better = betterAccessPoint(for: room) {
                found.append(sticky(room.id, on: room.typicalLink, better: better, source: CheckSource(room.measurement)))
            } else if room.rssi <= -70 {
                let dead = room.rssi <= -76
                found.append(Finding(.weak, room: room, severity: dead ? .critical : .warning,
                    title: dead ? "\(name): dead spot" : "\(name): weak signal",
                    evidence: "Signal is \(room.rssi) dBm from \(on)\(room.link.band.map { " on \($0.rawValue)" } ?? ""). Aim for -65 dBm or better.",
                    suggestions: [
                        "Move the nearest access point closer or into the open, away from metal, mirrors, brick and appliances.",
                        "If it can't move, add a wired access point near this room. A wireless mesh one also helps but shares its speed.",
                        "Raising transmit power is a last resort: the access point gets louder, but it doesn't hear your Mac any better.",
                    ]))
            }

            if room.link.band == .ghz2, let ssid = room.link.ssid,
               let fast = room.measurement.heard.filter({ $0.ssid == ssid && $0.band != .ghz2 }).max(by: { $0.rssi < $1.rssi }),
               fast.rssi >= -70 {
                found.append(Finding(.band, room: room, severity: .warning,
                    title: "\(name): stuck on the slow 2.4 GHz band",
                    evidence: "Your network was available here on \(fast.band.rawValue) at \(fast.rssi) dBm, which is strong enough to use.",
                    suggestions: [
                        "Turn on Band Steering for this Wi-Fi network in UniFi, if it's off.",
                        "Set the 2.4 GHz transmit power to Low so that 5 GHz looks more attractive.",
                    ]))
            }

            if let snr = room.snr, let noise = room.noise, snr < 20, room.rssi > -70 {
                found.append(Finding(.noise, room: room, severity: .warning,
                    title: "\(name): too much background noise",
                    evidence: "Signal is fine at \(room.rssi) dBm, but noise is \(noise) dBm, leaving a margin of only \(snr) dB. Aim for 25 dB or more.",
                    suggestions: [
                        "Look for a source nearby: USB 3 hubs and docks, microwaves, baby monitors, wireless cameras. Switch them off one at a time and re-measure.",
                        "Try a different channel on \(on).",
                    ]))
            }
            return found
        }
    }

    private func sticky(_ spotID: UUID, on link: WifiSample, better: HeardNetwork, source: CheckSource) -> Finding {
        let on = directory.label(link.bssid)
        return Finding(
            .sticky, spotID.uuidString, severity: link.rssi <= -70 ? .critical : .warning,
            title: "\(placeNames[spotID] ?? "Room"): your Mac is on the wrong access point",
            evidence: "It was using \(on) at \(link.rssi) dBm while \(directory.label(better.bssid)) was available at \(better.rssi) dBm.",
            suggestions: [
                "Turn Wi-Fi off and on in this room, then measure again. If the score jumps, slow roaming is the problem, not coverage. This suggestion stays open, because reconnecting only helps until you next move around.",
                "Lower the transmit power of \(on) one step (High to Medium, for example) so devices let go of it sooner.",
                "Consider a minimum RSSI on \(on), starting around -75 dBm. Set too high, it disconnects devices at the edge of coverage.",
            ], sources: [source], spotIDs: [spotID])
    }

    /// The last scan of each room you walked through.
    private var walkScans: [(scan: RoomScan, source: CheckSource)] {
        recordings.filter { $0.kind == .walk }.flatMap { walk in
            Dictionary(grouping: walk.scans ?? [], by: \.spotID).values.compactMap { $0.max { $0.date < $1.date } }
                .filter { placeNames[$0.spotID] != nil }
                .map { ($0, CheckSource(walk, date: $0.date)) }
        }.sorted { $0.scan.date < $1.scan.date }
    }

    private func walked() -> [Finding] {
        walkScans.compactMap { scan, source in
            Self.betterAccessPoint(than: scan.link, heard: scan.heard, directory: directory).map {
                sticky(scan.spotID, on: scan.link, better: $0, source: source)
            }
        }
    }

    // MARK: Channels

    /// Networks of other people. Guest and smart home networks from your own access points
    /// aren't. Those without an address are left out, because they could be anyone's.
    static func neighbours(of link: WifiSample, heard: [HeardNetwork], directory: APDirectory) -> [HeardNetwork] {
        let own = Set((heard.filter { $0.ssid != nil && $0.ssid == link.ssid }.map(\.bssid) + [link.bssid]).compactMap { $0.map(directory.identity) })
        return heard.filter { network in network.bssid.map { directory.name($0) == nil && !own.contains(directory.identity($0)) } ?? false }
    }

    private func interference() -> [Finding] {
        struct Key: Hashable { var band: Band; var channel: Int; var width: Int }
        var crowded: [Key: (rooms: [RoomSummary], most: Int)] = [:]
        var ownOverlap: [String: (names: Set<String>, rooms: [RoomSummary], band: Band)] = [:]

        for room in rooms {
            guard let channel = room.link.channel, let band = room.link.band, let ssid = room.link.ssid,
                  let current = room.link.bssid else { continue }
            let link = (channel: channel, band: band, width: room.link.widthMHz)
            let overlapping = room.measurement.heard.filter {
                $0.bssid != nil && $0.bssid != current && $0.rssi >= -80
                    && Channels.overlap(link, ($0.channel, $0.band, $0.widthMHz))
            }
            let neighbours = Set(Self.neighbours(of: room.link, heard: room.measurement.heard, directory: directory).filter(overlapping.contains)
                .compactMap { $0.bssid.map(directory.identity) })
            if neighbours.count >= (band == .ghz2 ? 4 : 3) {
                let key = Key(band: band, channel: channel, width: room.link.widthMHz ?? 20)
                let old = crowded[key]
                crowded[key] = ((old?.rooms ?? []) + [room], max(old?.most ?? 0, neighbours.count))
            }
            for other in overlapping where other.ssid == ssid && directory.identity(other.bssid!) != directory.identity(current) {
                let names: Set = [directory.label(current), directory.label(other.bssid)]
                // Not the names, which change when UniFi connects or you rename one.
                let id = [current, other.bssid!].map { MACAddress.hardwareKey($0) ?? $0 }.sorted().joined(separator: "|") + band.rawValue
                let others = (ownOverlap[id]?.rooms ?? []).filter { $0.id != room.id }
                ownOverlap[id] = (names, others + [room], band)
            }
        }

        var found = crowded.sorted { ($0.key.band.rawValue, $0.key.channel, $0.key.width) < ($1.key.band.rawValue, $1.key.channel, $1.key.width) }.map { key, value in
            Finding(
                .crowded, "\(key.band.rawValue)-\(key.channel)-\(key.width)", severity: .warning,
                title: "Channel \(key.channel) (\(key.band.rawValue)) is crowded",
                evidence: "Up to \(value.most) neighbouring access points overlap it in \(Self.list(Place.roomNames(value.rooms.map(\.place)))).",
                suggestions: key.band == .ghz2
                    ? ["Use 2.4 GHz only on channels 1, 6 or 11, at 20 MHz width. Pick whichever has the fewest strong neighbours.",
                       "Move devices that support it to 5 or 6 GHz."]
                    : [key.width > 40 ? "Reduce channel width from \(key.width) to 40 MHz. Peak speed drops, but there are more clear channels to choose from."
                                      : "Move to another \(key.band.rawValue) channel.",
                       "Run a channel scan in UniFi (Radios or Wi-Fi AI, depending on version) and pick a quieter channel."], sources: value.rooms.map { CheckSource($0.measurement) }, spotIDs: value.rooms.map(\.id), band: key.band)
        }
        found += ownOverlap.sorted { $0.key < $1.key }.map { id, value in
            Finding(
                .ownOverlap, id, severity: .warning,
                title: "Your own access points share a channel",
                evidence: "\(Self.list(value.names.sorted())) overlap on \(value.band.rawValue), heard in \(Self.list(Place.roomNames(value.rooms.map(\.place)).sorted())). They have to take turns transmitting.",
                suggestions: ["Give each access point its own non-overlapping channel.",
                              "If there aren't enough clear channels, reduce the channel width first."], sources: value.rooms.map { CheckSource($0.measurement) }, spotIDs: value.rooms.map(\.id), band: value.band)
        }
        for (key, names) in Dictionary(grouping: rooms.filter { $0.link.band == .ghz2 && ![1, 6, 11].contains($0.link.channel ?? 1) },
                                       by: { $0.link.channel! }).sorted(by: { $0.key < $1.key }) {
            found.append(Finding(
                .oddChannel, "\(key)", severity: .info, title: "2.4 GHz is on channel \(key)",
                evidence: "Seen in \(Self.list(Place.roomNames(names.map(\.place)))). Channels other than 1, 6 and 11 overlap two groups of neighbours instead of one.",
                suggestions: ["Set 2.4 GHz to channel 1, 6 or 11."], sources: names.map { CheckSource($0.measurement) }, spotIDs: names.map(\.id), band: .ghz2))
        }
        return found
    }

    // MARK: Connection to the router

    private func localLink() -> [Finding] {
        rooms.compactMap { room in
            guard let ping = room.measurement.gatewayPing, ping.sent > 0 else { return nil }
            let loss = ping.lossPercent, jitter = ping.jitterMs ?? 0, delay = ping.medianMs ?? 0
            guard loss >= 2 || jitter >= 10 || delay >= 25 else { return nil }
            let evidence = "To your router: \(Self.number(loss))% lost, \(Self.number(delay)) ms typical delay, \(Self.number(jitter)) ms jitter. This is inside your home, so your internet provider isn't the cause."
            if room.rssi <= -70 {
                return Finding(.link, room: room, severity: loss >= 5 ? .critical : .warning,
                               title: "\(room.place.name): weak signal is breaking the connection", evidence: evidence,
                               suggestions: ["Fix the signal in this room first. See the other suggestion for this room."])
            }
            return Finding(.link, room: room, severity: loss >= 5 ? .critical : .warning,
                           title: "\(room.place.name): unstable connection despite good signal", evidence: evidence,
                           suggestions: [
                            "Turn off AirDrop and AirPlay Receiver, then re-measure. They make a Mac hop channels, which causes regular delay spikes.",
                            "Re-measure when nobody is streaming or backing up. If it clears up, the channel is busy: reduce its width or change it.",
                            "If this access point connects by mesh, wire it if you can.",
                           ])
        }
    }

    // MARK: Speed

    private func speed() -> [Finding] {
        var found: [Finding] = []
        // Over Ethernet or a VPN the test doesn't describe Wi-Fi.
        let tested = rooms.filter { $0.measurement.speed != nil && !$0.measurement.otherRouteActive }
        guard let best = tested.max(by: { $0.measurement.speed!.downMbps < $1.measurement.speed!.downMbps }) else { return internetPath() }
        let top = best.measurement.speed!.downMbps

        for room in tested where room.id != best.id {
            let down = room.measurement.speed!.downMbps
            guard down < top * 0.5, betterAccessPoint(for: room) == nil else { continue }
            let evidence = "\(Self.number(down)) Mbps here, against \(Self.number(top)) Mbps in \(best.place.name)."
            let slowLink = room.txRateMbps.map { down > $0 * 0.4 } ?? false
            if room.rssi <= -70 { continue } // The weak signal finding already covers it.
            found.append(Finding(.slow, room: room, severity: .warning, title: "\(room.place.name): slow despite good signal", evidence: evidence,
                suggestions: slowLink
                    ? ["The Wi-Fi link itself is running at only \(Self.number(room.txRateMbps!)) Mbps. A wider channel (80 MHz on 5 GHz) raises that if the channel isn't crowded."]
                    : ["The Wi-Fi link could carry more, so look behind the access point: a mesh uplink, a 100 Mbps switch port or an old cable.",
                       "Repeat the test at a quiet time to rule out other people using the connection."]))
        }

        // The same speed everywhere, well under what Wi-Fi can carry, points upstream.
        let downs = tested.map { $0.measurement.speed!.downMbps }
        let capacities = tested.compactMap(\.txRateMbps)
        if tested.count >= 2, let low = downs.min(), low >= top * 0.75, let capacity = Stats.median(capacities), top < capacity * 0.35 {
            found.append(Finding(
                .internetLimit, severity: .info, title: "Your internet connection sets your speed, not Wi-Fi",
                evidence: "Every room gets \(Self.number(low))–\(Self.number(top)) Mbps, while the Wi-Fi link runs at about \(Self.number(capacity)) Mbps.",
                suggestions: ["Compare \(Self.number(top)) Mbps with the plan you pay for. If they match, Wi-Fi changes won't make downloads faster.",
                              "If your plan is faster, test with a cable straight into the router before calling your provider."], sources: tested.map { CheckSource($0.measurement) }, spotIDs: tested.map(\.id)))
        }

        let usable = tested.filter { $0.rssi > -70 && $0.measurement.speed!.responsivenessRPM != nil }
        let responsiveness = usable.compactMap { $0.measurement.speed!.responsivenessRPM }
        if let rpm = Stats.median(responsiveness), rpm < 300 {
            // A room that has improved is no sign of the problem, even if older results still are.
            let slow = usable.filter { $0.measurement.speed!.responsivenessRPM! < 300 }
            found.append(Finding(
                .bufferbloat, severity: .warning, title: "Calls will suffer when the connection is busy",
                evidence: "Responsiveness under load is \(Self.number(rpm)) round trips per minute in rooms with usable signal, about \(Self.number(60_000 / rpm)) ms per round trip.",
                suggestions: ["Turn on Smart Queues for the internet connection in UniFi, set to about 90% of your measured speeds. On connections above roughly 300 Mbps it can lower top speed on smaller gateways.",
                              "Limit big uploads such as cloud backups during calls."], sources: slow.map { CheckSource($0.measurement) }, spotIDs: slow.map(\.id)))
        }
        return found + internetPath()
    }

    private func internetPath() -> [Finding] {
        let bad = rooms.filter {
            guard let out = $0.measurement.internetPing, let local = $0.measurement.gatewayPing else { return false }
            return out.lossPercent >= 4 && local.received > 0 && local.lossPercent < 1
        }
        guard !bad.isEmpty else { return [] }
        let worst = bad.compactMap { $0.measurement.internetPing?.lossPercent }.max()!
        return [Finding(
            .internetLoss, severity: .critical, title: "The internet connection is dropping packets",
            evidence: "Up to \(Self.number(worst))% lost beyond your router in \(Self.list(Place.roomNames(bad.map(\.place)))), while the link to the router was clean.",
            suggestions: ["Restart the modem and check its cables.", "If it continues, give your provider these results. Changing Wi-Fi won't help."], sources: bad.map { CheckSource($0.measurement) }, spotIDs: bad.map(\.id))]
    }

    // MARK: Looking up names

    private func names() -> [Finding] {
        // Nil if the network blocks pings although the internet works.
        let bad = rooms.filter { $0.measurement.dns?.received == 0 && $0.measurement.internetPing?.received != 0 }
        guard !bad.isEmpty else { return [] }
        return [Finding(
            .dns, severity: .critical, title: "Internet works, but looking up website names fails",
            evidence: "In \(Self.list(Place.roomNames(bad.map(\.place)))), the internet answered but no DNS server did. Websites and apps won't load, although Wi-Fi is fine.",
            suggestions: ["Restart your router, which usually does the lookups.",
                          "If it continues, set the DNS servers in your router to 1.1.1.1 and 9.9.9.9."],
            sources: bad.map { CheckSource($0.measurement) }, spotIDs: bad.map(\.id))]
    }

    // MARK: Recordings

    private func recorded(_ recording: Recording) -> [Finding] {
        var late: [RecordingEvent.Roam] = [], gaps = 0, bouncing = 0
        var disconnects: [RecordingEvent] = [], router: [RecordingEvent] = [], internet: [RecordingEvent] = [], unexplained: [RecordingEvent] = [], names: [RecordingEvent] = []
        var patchy: [RecordingEvent.Degraded.Side: [(event: RecordingEvent, loss: Double)]] = [:]
        var slow: [RecordingEvent.Degraded.Side: [(event: RecordingEvent, delay: Double)]] = [:]
        var recent: [Date] = []
        for event in RecordingAnalysis.events(in: recording, directory: directory) {
            switch event.kind {
            case .roam(let roam):
                if roam.wasLate { late.append(roam) }
                if roam.lostProbes >= 2 { gaps += 1 }
                // Walking causes real roams; only a Mac that stays put should not.
                if recording.kind == .watch, roam.betweenAccessPoints {
                    recent = recent.filter { event.start.timeIntervalSince($0) < 300 } + [event.start]
                    if recent.count >= 4 { bouncing += 1; recent = [] }
                }
            case .disconnected: disconnects.append(event)
            case .routerUnreachable: router.append(event)
            case .internetDown: internet.append(event)
            case .unexplainedOutage: unexplained.append(event)
            case .namesFailing: names.append(event)
            case .degraded(let degraded):
                switch degraded.problem {
                case .patchy(let loss): patchy[degraded.side, default: []].append((event, loss))
                case .slow(let delay): slow[degraded.side, default: []].append((event, delay))
                }
            }
        }

        let sources = [CheckSource(recording)]
        var found: [Finding] = []
        if let worst = late.min(by: { $0.rssiBefore < $1.rssiBefore }) {
            found.append(Finding(
                .lateRoam, severity: .warning, title: "Your Mac holds on to distant access points",
                evidence: "\(Self.count(late.count, "late switch", "late switches")). The worst waited until \(worst.rssiBefore) dBm on \(directory.label(worst.from)) before moving to \(directory.label(worst.to)) at \(worst.rssiAfter) dBm.",
                suggestions: ["Lower transmit power on your access points, 2.4 GHz first, so their coverage overlaps less. Macs start looking for a better one at about -75 dBm.",
                              "Turn on BSS Transition for this Wi-Fi network in UniFi. It lets access points suggest a better one."], sources: sources))
        }
        if gaps > 0 {
            found.append(Finding(
                .roamGap, severity: .warning, title: "Switching access points interrupts traffic",
                evidence: "\(Self.count(gaps, "switch", "switches")) lost two or more replies from the router. That's a noticeable break in a call.",
                suggestions: ["Check that every access point carries the same network name, password and security type.",
                              "Try Fast Roaming in UniFi. Some older smart home devices can't join with it on, so check yours afterwards."], sources: sources))
        }
        if bouncing > 0 {
            found.append(Finding(
                .bouncing, severity: .warning, title: "Your Mac keeps switching access points while sitting still",
                evidence: "Four or more switches within five minutes, \(Self.count(bouncing, "time", "times")).",
                suggestions: ["Two access points reach this spot about equally. Lower the transmit power of the farther one.",
                              "If minimum RSSI is on, relax it by 5 dB. It may be pushing your Mac away."], sources: sources))
        }
        if !disconnects.isEmpty {
            found.append(Finding(
                .disconnects, severity: .critical, title: "Wi-Fi disconnected completely",
                evidence: Self.outageText(disconnects),
                suggestions: ["Check the UniFi log for this Mac at those times.",
                              "If signal was good beforehand, look for access point restarts or automatic channel changes."], sources: sources))
        }
        if !router.isEmpty {
            let weak = Stats.median(router.compactMap(\.rssi)).map { $0 <= -70 } ?? false
            found.append(Finding(
                .routerDrops, severity: .critical, title: "Drops between your Mac and the router",
                evidence: Self.outageText(router) + (weak ? " Signal was weak at the time." : " Signal was fine at the time."),
                suggestions: weak
                    ? ["Improve signal where these happened. Measure that room for details."]
                    : ["Suspect interference or a busy channel. Check whether the times match a microwave, a backup or streaming.",
                       "Check access point uplinks: mesh links and faulty cables cause exactly this."], sources: sources))
        }
        if !internet.isEmpty {
            found.append(Finding(
                .internetDrops, severity: .critical, title: "Your internet service dropped out",
                evidence: Self.outageText(internet) + " Your router kept answering, so Wi-Fi was working.",
                suggestions: ["Restart the modem and check its cables.", "If it continues, send your provider the exact times from the drop monitor."], sources: sources))
        }
        if !unexplained.isEmpty {
            found.append(Finding(
                .unexplainedDrops, severity: .critical, title: "Your connection dropped, cause unknown",
                evidence: Self.outageText(unexplained) + " Your router never answers pings, so the app can't tell Wi-Fi from internet trouble.",
                suggestions: ["Allow WiFi Monitor under System Settings > Privacy & Security > Local Network, then record again.",
                              "If it's already allowed, let the router answer pings from your home network."], sources: sources))
        }
        if !names.isEmpty {
            found.append(Finding(
                .dnsDrops, severity: .critical, title: "Looking up website names failed while the internet worked",
                evidence: Self.outageText(names) + " Websites and apps can't load at such times, although Wi-Fi is fine.",
                suggestions: ["Restart your router, which usually does the lookups.",
                              "If it continues, set the DNS servers in your router to 1.1.1.1 and 9.9.9.9."], sources: sources))
        }
        for side in [RecordingEvent.Degraded.Side.wifi, .internet, .unknown] {
            let subject = side == .wifi ? "Your Wi-Fi" : side == .internet ? "Your internet connection" : "Your connection"
            let unknown = side == .unknown ? ", cause unknown" : ""
            // A few unlucky pings can make one stretch look bad, so a single mild one is only
            // listed with the recording.
            if let stretches = patchy[side], let worst = stretches.map(\.loss).max(),
               worst >= 10 || stretches.map(\.event.duration).reduce(0, +) >= 600 {
                found.append(Finding(
                    .patchy, side.rawValue, severity: .warning, title: "\(subject) is patchy\(unknown)",
                    evidence: Self.stretchText(stretches.map(\.event)) + " At worst, \(Self.number(worst))% of replies were lost." + Self.sideText(side),
                    suggestions: Self.degradedAdvice(side, stretches.map(\.event)), sources: sources))
            }
            if let stretches = slow[side], let worst = stretches.map(\.delay).max() {
                found.append(Finding(
                    .delayed, side.rawValue, severity: .warning, title: "\(subject) is slow to respond\(unknown)",
                    evidence: Self.stretchText(stretches.map(\.event)) + " At worst, replies typically took \(Self.number(worst)) ms" + (side == .internet ? " longer than from your router." : ".") + Self.sideText(side),
                    suggestions: Self.degradedAdvice(side, stretches.map(\.event)), sources: sources))
            }
        }
        return found
    }

    private static func stretchText(_ events: [RecordingEvent]) -> String {
        "\(count(events.count, "stretch", "stretches")), about \(number((events.map(\.duration).reduce(0, +) / 60).rounded())) min in total."
    }

    private static func sideText(_ side: RecordingEvent.Degraded.Side) -> String {
        switch side {
        case .wifi: return " This is between your Mac and the router, so your internet provider isn't the cause."
        case .internet: return " Your router answered well at those times, so Wi-Fi wasn't the cause."
        case .unknown: return " Your router never answers pings, so the app can't tell Wi-Fi from internet trouble."
        }
    }

    private static func degradedAdvice(_ side: RecordingEvent.Degraded.Side, _ events: [RecordingEvent]) -> [String] {
        switch side {
        case .wifi:
            let weak = Stats.median(events.compactMap(\.rssi)).map { $0 <= -70 } ?? false
            return (weak ? ["Improve the signal where your Mac was, which was weak at the time. Measure that room for details."] : [])
                + ["The channel may be busy. Check whether the times match streaming or a backup, then try another channel or a narrower one.",
                   "Check how your access point is connected: a wireless mesh link or a faulty cable causes exactly this."]
        case .internet:
            return ["Check whether the times match a big upload or download. If not, restart the modem and check its cables.",
                    "If it continues, send your provider the exact times from the drop monitor. Changing Wi-Fi won't help."]
        case .unknown:
            return ["Allow WiFi Monitor under System Settings > Privacy & Security > Local Network, then record again.",
                    "If it's already allowed, let the router answer pings from your home network."]
        }
    }

    // MARK: UniFi

    private func accessPoints() -> [Finding] {
        guard let unifi else { return [] }
        let sources = [CheckSource(unifi)]
        var found: [Finding] = []
        for ap in unifi.accessPoints {
            guard ap.online else {
                found.append(Finding(
                    .offline, ap.id, severity: .critical, title: "\(ap.name) is offline",
                                     evidence: "UniFi reports that this access point isn't connected.",
                                     suggestions: ["Check its power and network cable."], sources: sources, accessPointID: ap.id))
                continue
            }
            for radio in ap.radios {
                let tag = "\(ap.id)-\(radio.band.rawValue)"
                if let used = radio.utilizationPercent, used >= 60 {
                    found.append(Finding(
                        .busy, tag, severity: used >= 80 ? .critical : .warning,
                        title: "\(ap.name): \(radio.band.rawValue) airtime is nearly used up",
                        evidence: "Channel \(radio.channel.map(String.init) ?? "?") is busy \(Self.number(used))% of the time\(radio.clientCount.map { ", with \(Self.count($0, "device", "devices"))" } ?? "").",
                        suggestions: ["Change to a quieter channel, or a narrower one.", "Move busy devices to another band, or wire them."], sources: sources, accessPointID: ap.id, band: radio.band))
                }
                if let retries = radio.retriesPercent, retries >= 20 {
                    found.append(Finding(
                        .retries, tag, severity: .warning, title: "\(ap.name): many repeated transmissions on \(radio.band.rawValue)",
                        evidence: "\(Self.number(retries))% of transmissions had to be sent again. Under 10% is healthy.",
                        suggestions: ["This comes from interference or distant devices. Try another channel first, then check which devices have weak signal."], sources: sources, accessPointID: ap.id, band: radio.band))
                }
                if radio.band == .ghz2, radio.powerMode == "high" {
                    found.append(Finding(
                        .power, tag, severity: .info, title: "\(ap.name): 2.4 GHz power is on High",
                        evidence: "Strong 2.4 GHz tempts devices to stay on the slow band and on distant access points.",
                        suggestions: ["Try Low or Medium. Check afterwards that smart home devices at the edges still connect."], sources: sources, accessPointID: ap.id, band: radio.band))
                }
                if radio.band == .ghz2, let width = radio.widthMHz, width > 20 {
                    found.append(Finding(
                        .width, tag, severity: .warning, title: "\(ap.name): 2.4 GHz channel is too wide",
                        evidence: "It's set to \(width) MHz, which covers most of the band.", suggestions: ["Set 2.4 GHz to 20 MHz."], sources: sources, accessPointID: ap.id, band: radio.band))
                }
            }
            if ap.wirelessUplink == true {
                found.append(Finding(
                    .mesh, ap.id, severity: .info, title: "\(ap.name) connects by wireless mesh",
                    evidence: "Its traffic crosses the air twice, which can halve speed and adds delay.",
                    suggestions: ["Run a network cable to it if you can. Over coax wiring, MoCA adapters work well."], sources: sources, accessPointID: ap.id))
            }
            if ap.firmwareUpdatable {
                found.append(Finding(
                    .firmware, ap.id, severity: .info, title: "\(ap.name) has a firmware update",
                                     evidence: "Reported by UniFi.", suggestions: ["Read the release notes, then update when nobody needs the network."], sources: sources, accessPointID: ap.id))
            }
        }
        return found
    }

    // MARK: What a check can tell

    /// Long enough for a problem that comes and goes to show up.
    public static let conclusiveRecording: TimeInterval = 1800

    /// The current checks that would have seen this problem if it were still there. One that
    /// skipped the test, or was made elsewhere, says nothing about it.
    func sources(ableToSee finding: Finding) -> [CheckSource] {
        func measured(_ canTell: (RoomSummary) -> Bool) -> [CheckSource] {
            rooms.filter { (finding.spotIDs.isEmpty || finding.spotIDs.contains($0.id)) && canTell($0) }.map { CheckSource($0.measurement) }
        }
        func tested(_ room: RoomSummary) -> Bool { room.measurement.speed != nil && !room.measurement.otherRouteActive }
        func recordings(_ canTell: (Recording) -> Bool) -> [CheckSource] { self.recordings.filter(canTell).map { CheckSource($0) } }
        func watched(_ canTell: (Recording) -> Bool = { _ in true }) -> [CheckSource] {
            recordings { $0.kind == .watch && RecordingAnalysis.activeTime(of: $0) >= Self.conclusiveRecording && canTell($0) }
        }
        func radio(_ canTell: (AccessPoint, AccessPoint.Radio?) -> Bool) -> [CheckSource] {
            guard let unifi, let ap = unifi.accessPoints.first(where: { $0.id == finding.accessPointID }) else { return [] }
            return canTell(ap, ap.radios.first { $0.band == finding.band }) ? [CheckSource(unifi)] : []
        }

        switch finding.topic {
        case .sticky:
            return measured { RoomRoaming(room: $0, directory: directory) != nil }
                + walkScans.filter { finding.spotIDs.contains($0.scan.spotID) && RoomRoaming(link: $0.scan.link, heard: $0.scan.heard, directory: directory) != nil }.map(\.source)
        // Being on the wrong access point takes the place of a weak signal.
        case .weak: return measured { betterAccessPoint(for: $0) == nil }
        case .band: return measured { room in room.link.band.map { $0 != .ghz2 } ?? false || room.measurement.heard.contains { $0.ssid != nil && $0.ssid == room.link.ssid } }
        case .noise: return measured { $0.noise != nil && $0.rssi > -70 }
        case .link: return measured { ($0.measurement.gatewayPing?.sent ?? 0) > 0 }
        // It takes another room to compare with.
        case .slow: return measured { tested($0) && rooms.filter(tested).count >= 2 && $0.rssi > -70 && betterAccessPoint(for: $0) == nil }
        case .dns: return measured { $0.measurement.dns != nil && $0.measurement.internetPing?.received != 0 }
        case .crowded, .ownOverlap: return measured { $0.link.band != nil && $0.link.bssid != nil && !$0.measurement.heard.isEmpty }
        case .oddChannel: return measured { $0.link.channel != nil }
        case .internetLimit:
            // Any room can show that the connection is faster than it seemed.
            let all = rooms.filter(tested)
            return all.count >= 2 ? all.map { CheckSource($0.measurement) } : []
        case .bufferbloat: return rooms.filter { tested($0) && $0.rssi > -70 && $0.measurement.speed?.responsivenessRPM != nil }.map { CheckSource($0.measurement) }
        case .internetLoss:
            return measured {
                guard let out = $0.measurement.internetPing, let local = $0.measurement.gatewayPing, local.received > 0 else { return false }
                // If both lost some, there is no telling where.
                return out.lossPercent < 4 || local.lossPercent < 1
            }
        case .lateRoam, .roamGap:
            return recordings { recording in
                recording.kind == .walk && RecordingAnalysis.events(in: recording, directory: directory).contains {
                    if case .roam(let roam) = $0.kind { return roam.betweenAccessPoints } else { return false }
                }
            }
        case .bouncing, .disconnects: return watched()
        case .routerDrops, .internetDrops: return watched { $0.points.contains { $0.gateway.ms != nil } }
        case .unexplainedDrops: return watched { $0.points.contains { $0.internet != .notRun } }
        case .patchy, .delayed:
            return watched {
                let judged = RecordingAnalysis.judgedSides(in: $0)
                // Once the router answers, trouble that had no known side would show on one of them.
                return judged.contains { finding.id.hasSuffix("-" + $0.rawValue) } || (finding.id.hasSuffix("-unknown") && judged.isSuperset(of: [.wifi, .internet]))
            }
        case .dnsDrops: return watched { $0.points.contains { $0.dns?.ms != nil } }
        case .offline, .firmware: return radio { _, _ in true }
        case .mesh: return radio { ap, _ in ap.online && ap.wirelessUplink != nil }
        case .busy: return radio { ap, radio in ap.online && radio?.utilizationPercent != nil }
        case .retries: return radio { ap, radio in ap.online && radio?.retriesPercent != nil }
        case .power: return radio { ap, radio in ap.online && radio?.powerMode != nil }
        case .width: return radio { ap, radio in ap.online && radio?.widthMHz != nil }
        }
    }

    // MARK: Wording

    static func number(_ value: Double) -> String {
        value < 10 && value != value.rounded() ? String(format: "%.1f", value) : String(Int(value.rounded()))
    }

    public static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    private static func outageText(_ events: [RecordingEvent]) -> String {
        let longest = events.map(\.duration).max() ?? 0
        return "\(count(events.count, "time", "times")), the longest for about \(number(longest)) seconds."
    }
}

private extension Finding {
    var lastSource: Date { sources.map(\.date).max() ?? .distantPast }
}
