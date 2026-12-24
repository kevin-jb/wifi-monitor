import Foundation

public struct Finding: Identifiable, Equatable, Sendable {
    public enum Severity: Int, Comparable, Sendable {
        case info, warning, critical
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    public var id: String
    public var severity: Severity
    public var title: String
    /// What was measured.
    public var evidence: String
    /// Things to try, best first. The app never applies them.
    public var suggestions: [String]
}

/// Turns measurements into findings. Every rule is a plain threshold, so each
/// finding can state the numbers behind it.
public struct Diagnosis {
    let rooms: [RoomSummary]
    let recordings: [Recording]
    let unifi: UniFiSnapshot?
    let directory: APDirectory

    public init(rooms: [RoomSummary], recordings: [Recording] = [], unifi: UniFiSnapshot? = nil, directory: APDirectory? = nil) {
        self.rooms = rooms
        self.recordings = recordings
        self.unifi = unifi
        self.directory = directory ?? APDirectory(snapshot: unifi)
    }

    public func findings() -> [Finding] {
        let all = signal() + interference() + localLink() + speed() + recorded() + accessPoints()
        return all.enumerated()
            .sorted { ($1.element.severity, $0.offset) < ($0.element.severity, $1.offset) }
            .map(\.element)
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
            let name = room.room.name
            let on = directory.label(room.link.bssid)

            if let better = betterAccessPoint(for: room) {
                found.append(Finding(
                    id: "sticky-\(room.id)", severity: room.rssi <= -70 ? .critical : .warning,
                    title: "\(name): your Mac is on the wrong access point",
                    evidence: "It was using \(on) at \(room.rssi) dBm while \(directory.label(better.bssid)) was available at \(better.rssi) dBm.",
                    suggestions: [
                        "Turn Wi-Fi off and on in this room, then measure again. If the score jumps, slow roaming is the problem, not coverage.",
                        "Lower the transmit power of \(on) one step (High to Medium, for example) so devices let go of it sooner.",
                        "Consider a minimum RSSI on \(on), starting around -75 dBm. Set too high, it disconnects devices at the edge of coverage.",
                    ]))
            } else if room.rssi <= -70 {
                let dead = room.rssi <= -76
                found.append(Finding(
                    id: "weak-\(room.id)", severity: dead ? .critical : .warning,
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
                found.append(Finding(
                    id: "band-\(room.id)", severity: .warning,
                    title: "\(name): stuck on the slow 2.4 GHz band",
                    evidence: "Your network was available here on \(fast.band.rawValue) at \(fast.rssi) dBm, which is strong enough to use.",
                    suggestions: [
                        "Turn on Band Steering for this Wi-Fi network in UniFi, if it's off.",
                        "Set the 2.4 GHz transmit power to Low so that 5 GHz looks more attractive.",
                    ]))
            }

            if let snr = room.snr, let noise = room.noise, snr < 20, room.rssi > -70 {
                found.append(Finding(
                    id: "noise-\(room.id)", severity: .warning,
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

    // MARK: Channels

    private func interference() -> [Finding] {
        struct Key: Hashable { var band: Band; var channel: Int; var width: Int }
        var crowded: [Key: (rooms: [String], most: Int)] = [:]
        var ownOverlap: [String: (names: Set<String>, rooms: Set<String>, band: Band)] = [:]

        for room in rooms {
            guard let channel = room.link.channel, let band = room.link.band, let ssid = room.link.ssid,
                  let current = room.link.bssid else { continue }
            let link = (channel: channel, band: band, width: room.link.widthMHz)
            let overlapping = room.measurement.heard.filter {
                $0.bssid != nil && $0.bssid != current && $0.rssi >= -80
                    && Channels.overlap(link, ($0.channel, $0.band, $0.widthMHz))
            }
            let mine = Set(room.measurement.heard.filter { $0.ssid == ssid }.compactMap { $0.bssid.map(directory.identity) })
                .union([directory.identity(current)])
            // Guest and IoT networks from the same access points are not neighbours.
            let neighbours = Set(overlapping.compactMap { $0.bssid.map(directory.identity) }).subtracting(mine)
            if neighbours.count >= (band == .ghz2 ? 4 : 3) {
                let key = Key(band: band, channel: channel, width: room.link.widthMHz ?? 20)
                let old = crowded[key]
                crowded[key] = ((old?.rooms ?? []) + [room.room.name], max(old?.most ?? 0, neighbours.count))
            }
            for other in overlapping where other.ssid == ssid && directory.identity(other.bssid!) != directory.identity(current) {
                let names: Set = [directory.label(current), directory.label(other.bssid)]
                let id = names.sorted().joined(separator: "|") + band.rawValue
                ownOverlap[id] = (names, (ownOverlap[id]?.rooms ?? []).union([room.room.name]), band)
            }
        }

        var found = crowded.sorted { ($0.key.band.rawValue, $0.key.channel, $0.key.width) < ($1.key.band.rawValue, $1.key.channel, $1.key.width) }.map { key, value in
            Finding(
                id: "crowded-\(key.band.rawValue)-\(key.channel)-\(key.width)", severity: .warning,
                title: "Channel \(key.channel) (\(key.band.rawValue)) is crowded",
                evidence: "Up to \(value.most) neighbouring access points overlap it in \(Self.list(value.rooms)).",
                suggestions: key.band == .ghz2
                    ? ["Use 2.4 GHz only on channels 1, 6 or 11, at 20 MHz width. Pick whichever has the fewest strong neighbours.",
                       "Move devices that support it to 5 or 6 GHz."]
                    : [key.width > 40 ? "Reduce channel width from \(key.width) to 40 MHz. Peak speed drops, but there are more clear channels to choose from."
                                      : "Move to another \(key.band.rawValue) channel.",
                       "Run a channel scan in UniFi (Radios or Wi-Fi AI, depending on version) and pick a quieter channel."])
        }
        found += ownOverlap.sorted { $0.key < $1.key }.map { id, value in
            Finding(
                id: "own-overlap-\(id)", severity: .warning,
                title: "Your own access points share a channel",
                evidence: "\(Self.list(value.names.sorted())) overlap on \(value.band.rawValue), heard in \(Self.list(value.rooms.sorted())). They have to take turns transmitting.",
                suggestions: ["Give each access point its own non-overlapping channel.",
                              "If there aren't enough clear channels, reduce the channel width first."])
        }
        for (key, names) in Dictionary(grouping: rooms.filter { $0.link.band == .ghz2 && ![1, 6, 11].contains($0.link.channel ?? 1) },
                                       by: { $0.link.channel! }).sorted(by: { $0.key < $1.key }) {
            found.append(Finding(
                id: "odd-channel-\(key)", severity: .info, title: "2.4 GHz is on channel \(key)",
                evidence: "Seen in \(Self.list(names.map(\.room.name))). Channels other than 1, 6 and 11 overlap two groups of neighbours instead of one.",
                suggestions: ["Set 2.4 GHz to channel 1, 6 or 11."]))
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
                return Finding(id: "link-\(room.id)", severity: loss >= 5 ? .critical : .warning,
                               title: "\(room.room.name): weak signal is breaking the connection", evidence: evidence,
                               suggestions: ["Fix the signal in this room first. See the other suggestion for this room."])
            }
            return Finding(id: "link-\(room.id)", severity: loss >= 5 ? .critical : .warning,
                           title: "\(room.room.name): unstable connection despite good signal", evidence: evidence,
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
            let evidence = "\(Self.number(down)) Mbps here, against \(Self.number(top)) Mbps in \(best.room.name)."
            let slowLink = room.txRateMbps.map { down > $0 * 0.4 } ?? false
            if room.rssi <= -70 { continue } // The weak signal finding already covers it.
            found.append(Finding(
                id: "slow-\(room.id)", severity: .warning, title: "\(room.room.name): slow despite good signal", evidence: evidence,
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
                id: "internet-limit", severity: .info, title: "Your internet connection sets your speed, not Wi-Fi",
                evidence: "Every room gets \(Self.number(low))–\(Self.number(top)) Mbps, while the Wi-Fi link runs at about \(Self.number(capacity)) Mbps.",
                suggestions: ["Compare \(Self.number(top)) Mbps with the plan you pay for. If they match, Wi-Fi changes won't make downloads faster.",
                              "If your plan is faster, test with a cable straight into the router before calling your provider."]))
        }

        let responsiveness = tested.filter { $0.rssi > -70 }.compactMap { $0.measurement.speed!.responsivenessRPM }
        if let rpm = Stats.median(responsiveness), rpm < 300 {
            found.append(Finding(
                id: "bufferbloat", severity: .warning, title: "Calls will suffer when the connection is busy",
                evidence: "Responsiveness under load is \(Self.number(rpm)) round trips per minute in rooms with usable signal, about \(Self.number(60_000 / rpm)) ms per round trip.",
                suggestions: ["Turn on Smart Queues for the internet connection in UniFi, set to about 90% of your measured speeds. On connections above roughly 300 Mbps it can lower top speed on smaller gateways.",
                              "Limit big uploads such as cloud backups during calls."]))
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
            id: "internet-loss", severity: .critical, title: "The internet connection is dropping packets",
            evidence: "Up to \(Self.number(worst))% lost beyond your router in \(Self.list(bad.map(\.room.name))), while the link to the router was clean.",
            suggestions: ["Restart the modem and check its cables.", "If it continues, give your provider these results. Changing Wi-Fi won't help."])]
    }

    // MARK: Recordings

    private func recorded() -> [Finding] {
        var late: [RecordingEvent.Roam] = [], gaps = 0, bouncing = 0
        var disconnects: [RecordingEvent] = [], router: [RecordingEvent] = [], internet: [RecordingEvent] = [], unexplained: [RecordingEvent] = []
        for recording in recordings {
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
                }
            }
        }

        var found: [Finding] = []
        if let worst = late.min(by: { $0.rssiBefore < $1.rssiBefore }) {
            found.append(Finding(
                id: "late-roam", severity: .warning, title: "Your Mac holds on to distant access points",
                evidence: "\(Self.count(late.count, "late switch", "late switches")). The worst waited until \(worst.rssiBefore) dBm on \(directory.label(worst.from)) before moving to \(directory.label(worst.to)) at \(worst.rssiAfter) dBm.",
                suggestions: ["Lower transmit power on your access points, 2.4 GHz first, so their coverage overlaps less. Macs start looking for a better one at about -75 dBm.",
                              "Turn on BSS Transition for this Wi-Fi network in UniFi. It lets access points suggest a better one."]))
        }
        if gaps > 0 {
            found.append(Finding(
                id: "roam-gap", severity: .warning, title: "Switching access points interrupts traffic",
                evidence: "\(Self.count(gaps, "switch", "switches")) lost two or more replies from the router. That's a noticeable break in a call.",
                suggestions: ["Check that every access point carries the same network name, password and security type.",
                              "Try Fast Roaming in UniFi. Some older smart home devices can't join with it on, so check yours afterwards."]))
        }
        if bouncing > 0 {
            found.append(Finding(
                id: "bouncing", severity: .warning, title: "Your Mac keeps switching access points while sitting still",
                evidence: "Four or more switches within five minutes, \(Self.count(bouncing, "time", "times")).",
                suggestions: ["Two access points reach this spot about equally. Lower the transmit power of the farther one.",
                              "If minimum RSSI is on, relax it by 5 dB. It may be pushing your Mac away."]))
        }
        if !disconnects.isEmpty {
            found.append(Finding(
                id: "disconnects", severity: .critical, title: "Wi-Fi disconnected completely",
                evidence: Self.outageText(disconnects),
                suggestions: ["Check the UniFi log for this Mac at those times.",
                              "If signal was good beforehand, look for access point restarts or automatic channel changes."]))
        }
        if !router.isEmpty {
            let weak = Stats.median(router.compactMap(\.rssi)).map { $0 <= -70 } ?? false
            found.append(Finding(
                id: "router-drops", severity: .critical, title: "Drops between your Mac and the router",
                evidence: Self.outageText(router) + (weak ? " Signal was weak at the time." : " Signal was fine at the time."),
                suggestions: weak
                    ? ["Improve signal where these happened. Measure that room for details."]
                    : ["Suspect interference or a busy channel. Check whether the times match a microwave, a backup or streaming.",
                       "Check access point uplinks: mesh links and faulty cables cause exactly this."]))
        }
        if !internet.isEmpty {
            found.append(Finding(
                id: "internet-drops", severity: .critical, title: "Your internet service dropped out",
                evidence: Self.outageText(internet) + " Your router kept answering, so Wi-Fi was working.",
                suggestions: ["Restart the modem and check its cables.", "If it continues, send your provider the exact times from the drop monitor."]))
        }
        if !unexplained.isEmpty {
            found.append(Finding(
                id: "unexplained-drops", severity: .critical, title: "Your connection dropped, cause unknown",
                evidence: Self.outageText(unexplained) + " Your router never answers pings, so the app can't tell Wi-Fi from internet trouble.",
                suggestions: ["Allow WiFi Monitor under System Settings > Privacy & Security > Local Network, then record again.",
                              "If it's already allowed, let the router answer pings from your home network."]))
        }
        return found
    }

    // MARK: UniFi

    private func accessPoints() -> [Finding] {
        guard let unifi else { return [] }
        var found: [Finding] = []
        for ap in unifi.accessPoints {
            guard ap.online else {
                found.append(Finding(id: "offline-\(ap.id)", severity: .critical, title: "\(ap.name) is offline",
                                     evidence: "UniFi reports that this access point isn't connected.",
                                     suggestions: ["Check its power and network cable."]))
                continue
            }
            for radio in ap.radios {
                let tag = "\(ap.id)-\(radio.band.rawValue)"
                if let used = radio.utilizationPercent, used >= 60 {
                    found.append(Finding(
                        id: "busy-\(tag)", severity: used >= 80 ? .critical : .warning,
                        title: "\(ap.name): \(radio.band.rawValue) airtime is nearly used up",
                        evidence: "Channel \(radio.channel.map(String.init) ?? "?") is busy \(Self.number(used))% of the time\(radio.clientCount.map { ", with \(Self.count($0, "device", "devices"))" } ?? "").",
                        suggestions: ["Change to a quieter channel, or a narrower one.", "Move busy devices to another band, or wire them."]))
                }
                if let retries = radio.retriesPercent, retries >= 20 {
                    found.append(Finding(
                        id: "retries-\(tag)", severity: .warning, title: "\(ap.name): many repeated transmissions on \(radio.band.rawValue)",
                        evidence: "\(Self.number(retries))% of transmissions had to be sent again. Under 10% is healthy.",
                        suggestions: ["This comes from interference or distant devices. Try another channel first, then check which devices have weak signal."]))
                }
                if radio.band == .ghz2, radio.powerMode == "high" {
                    found.append(Finding(
                        id: "power-\(tag)", severity: .info, title: "\(ap.name): 2.4 GHz power is on High",
                        evidence: "Strong 2.4 GHz tempts devices to stay on the slow band and on distant access points.",
                        suggestions: ["Try Low or Medium. Check afterwards that smart home devices at the edges still connect."]))
                }
                if radio.band == .ghz2, let width = radio.widthMHz, width > 20 {
                    found.append(Finding(
                        id: "width-\(tag)", severity: .warning, title: "\(ap.name): 2.4 GHz channel is too wide",
                        evidence: "It's set to \(width) MHz, which covers most of the band.", suggestions: ["Set 2.4 GHz to 20 MHz."]))
                }
            }
            if ap.wirelessUplink == true {
                found.append(Finding(
                    id: "mesh-\(ap.id)", severity: .info, title: "\(ap.name) connects by wireless mesh",
                    evidence: "Its traffic crosses the air twice, which can halve speed and adds delay.",
                    suggestions: ["Run a network cable to it if you can. Over coax wiring, MoCA adapters work well."]))
            }
            if ap.firmwareUpdatable {
                found.append(Finding(id: "firmware-\(ap.id)", severity: .info, title: "\(ap.name) has a firmware update",
                                     evidence: "Reported by UniFi.", suggestions: ["Read the release notes, then update when nobody needs the network."]))
            }
        }
        return found
    }

    // MARK: Wording

    static func number(_ value: Double) -> String {
        value < 10 && value != value.rounded() ? String(format: "%.1f", value) : String(Int(value.rounded()))
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    private static func outageText(_ events: [RecordingEvent]) -> String {
        let longest = events.map(\.duration).max() ?? 0
        return "\(count(events.count, "time", "times")), the longest for about \(number(longest)) seconds."
    }
}
