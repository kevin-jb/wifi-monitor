import Foundation

public struct RecordingEvent: Identifiable, Equatable, Sendable {
    public struct Roam: Equatable, Sendable {
        public var from: String
        public var to: String
        /// False when only the band changed on the same access point.
        public var betweenAccessPoints: Bool
        public var rssiBefore: Int
        public var rssiAfter: Int
        public var lostProbes: Int

        /// The Mac held a weak signal although a much better one was available.
        public var wasLate: Bool { betweenAccessPoints && rssiBefore <= -73 && rssiAfter - rssiBefore >= 8 }
    }

    /// Connected, but slow or losing replies for minutes on end.
    public struct Degraded: Equatable, Sendable {
        /// Unknown if the router never answers.
        public enum Side: String, Sendable { case wifi, internet, unknown }
        public enum Problem: Equatable, Sendable {
            case patchy(lossPercent: Double)
            case slow(delayMs: Double)
        }
        public var side: Side
        public var problem: Problem
    }

    public enum Kind: Equatable, Sendable {
        case roam(Roam)
        /// Wi-Fi itself was disconnected.
        case disconnected
        /// Wi-Fi was connected but the router did not answer.
        case routerUnreachable
        /// The router answered but the internet did not.
        case internetDown
        /// The internet did not answer, and the router never answers pings on this
        /// network, so there is no telling which side failed.
        case unexplainedOutage
        /// The internet answered, but no DNS server did.
        case namesFailing
        case degraded(Degraded)
    }

    public var kind: Kind
    public var start: Date
    public var end: Date
    /// Signal when it happened, if connected.
    public var rssi: Int?
    public var spotID: UUID?

    public var id: String { "\(start.timeIntervalSince1970)-\(kind)" }
    public var duration: TimeInterval { end.timeIntervalSince(start) }

    /// Switching access points is normal unless it was late or interrupted traffic.
    var isTrouble: Bool {
        if case .roam(let roam) = kind { return roam.wasLate || roam.lostProbes >= 2 }
        return true
    }
}

/// An unbroken stretch of a walk spent in one room.
public struct RoomVisit: Identifiable, Equatable, Sendable {
    public struct Switch: Equatable, Sendable {
        /// Seconds since entering the room.
        public var after: TimeInterval
        public var roam: RecordingEvent.Roam
    }

    public var spotID: UUID
    public var start: Date
    public var end: Date
    /// Nil if Wi-Fi was never connected during the visit.
    public var typical: Int?
    public var weakest: Int?
    /// The access point in use at the end.
    public var lastBSSID: String?
    /// Moves to another access point, not between bands of the same one.
    public var switches: [Switch]
    public var scan: RoomScan?

    public var id: Date { start }
}

public enum RecordingAnalysis {
    /// `events` are the recording's own, from `events(in:directory:)`.
    public static func visits(in recording: Recording, events: [RecordingEvent]) -> [RoomVisit] {
        var stretches: [(room: UUID, points: [RecordingPoint], end: Date)] = []
        var previous: UUID?
        for point in recording.points {
            // A visit lasts until the next room is chosen.
            if previous != nil { stretches[stretches.count - 1].end = point.date }
            if let room = point.spotID {
                if room == previous { stretches[stretches.count - 1].points.append(point) } else { stretches.append((room, [point], point.date)) }
            }
            previous = point.spotID
        }
        return stretches.map { room, points, end in
            let start = points[0].date, last = points[points.count - 1].date
            let samples = points.compactMap(\.sample)
            return RoomVisit(
                spotID: room, start: start, end: end,
                typical: Stats.median(samples.map(\.rssi)), weakest: samples.map(\.rssi).min(), lastBSSID: samples.last?.bssid,
                switches: events.compactMap { event in
                    guard case .roam(let roam) = event.kind, roam.betweenAccessPoints, (start...last).contains(event.end) else { return nil }
                    return .init(after: event.end.timeIntervalSince(start), roam: roam)
                },
                scan: recording.scans?.last { $0.spotID == room && (start...end).contains($0.date) })
        }
    }

    public static func events(in recording: Recording, directory: APDirectory = APDirectory()) -> [RecordingEvent] {
        let answers = Answers(recording)
        return segments(of: recording)
            .flatMap { points in
                let outages = outages(in: points, interval: recording.intervalSeconds, answers: answers)
                return roams(in: points, directory: directory) + outages
                    + degraded(judge(points, in: recording, outages: outages, answers: answers), interval: recording.intervalSeconds, answers: answers)
            }
            .sorted { $0.start < $1.start }
    }

    /// The sides for which this recording could have shown a slow or patchy stretch.
    static func judgedSides(in recording: Recording) -> Set<RecordingEvent.Degraded.Side> {
        let answers = Answers(recording)
        return Set(segments(of: recording).flatMap { points in
            judge(points, in: recording, outages: outages(in: points, interval: recording.intervalSeconds, answers: answers), answers: answers).flatMap(\.judged)
        })
    }

    /// Who answered at least once in a recording. Silence from anyone else says nothing.
    private struct Answers {
        var router: Bool
        var names: Bool
        /// The pinged servers on the internet.
        var servers: [(RecordingPoint) -> Probe?]

        init(_ recording: Recording) {
            router = recording.points.contains { $0.gateway.ms != nil }
            names = recording.points.contains { $0.dns?.ms != nil }
            servers = [{ $0.internet }, { $0.secondInternet }].filter { server in recording.points.contains { server($0)?.ms != nil } }
        }
    }

    /// How long it really recorded, without the time the Mac slept.
    static func activeTime(of recording: Recording) -> TimeInterval {
        segments(of: recording).map { $0.last!.date.timeIntervalSince($0[0].date) }.reduce(0, +)
    }

    /// Split where readings stopped, such as during sleep, so that a gap isn't
    /// mistaken for an outage or a roam.
    private static func segments(of recording: Recording) -> [[RecordingPoint]] {
        var segments: [[RecordingPoint]] = []
        for point in recording.points {
            if let last = segments.last?.last,
               point.date.timeIntervalSince(last.date) <= max(recording.intervalSeconds * 5, 10) {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
        }
        return segments
    }

    private static func roams(in points: [RecordingPoint], directory: APDirectory) -> [RecordingEvent] {
        let linked = points.indices.filter { points[$0].sample?.bssid != nil }
        return zip(linked, linked.dropFirst()).compactMap { i, j in
            let old = points[i].sample!, new = points[j].sample!
            // A different network name is a network switch, not a roam.
            guard old.bssid != new.bssid, old.ssid == new.ssid else { return nil }
            let before = points[max(0, i - 2)...i].compactMap(\.sample).filter { $0.bssid == old.bssid }.map(\.rssi)
            let after = points[j...min(points.count - 1, j + 2)].compactMap(\.sample).filter { $0.bssid == new.bssid }.map(\.rssi)
            let lost = points[i...min(points.count - 1, j + 1)].filter(\.routerLost).count
            let roam = RecordingEvent.Roam(
                from: old.bssid!, to: new.bssid!,
                betweenAccessPoints: directory.identity(old.bssid!) != directory.identity(new.bssid!),
                rssiBefore: Stats.median(before) ?? old.rssi, rssiAfter: Stats.median(after) ?? new.rssi, lostProbes: lost)
            return RecordingEvent(kind: .roam(roam), start: points[i].date, end: points[j].date, rssi: old.rssi, spotID: points[j].spotID)
        }
    }

    private static func outages(in points: [RecordingPoint], interval: Double, answers: Answers) -> [RecordingEvent] {
        func state(_ p: RecordingPoint) -> RecordingEvent.Kind? {
            if p.sample == nil { return .disconnected }
            // If neither the router nor DNS ever answers, macOS may be blocking the local network.
            if p.internetWorks, p.dns == .lost, answers.router || answers.names { return .namesFailing }
            guard answers.router else { return p.internetLost ? .unexplainedOutage : nil }
            if p.routerLost { return .routerUnreachable }
            if p.internetLost, p.gateway.ms != nil { return .internetDown }
            return nil
        }
        var events: [RecordingEvent] = []
        var index = 0
        while index < points.count {
            guard let kind = state(points[index]) else { index += 1; continue }
            var last = index
            while last + 1 < points.count, state(points[last + 1]) == kind { last += 1 }
            // One lost ping is normal on Wi-Fi. A disconnect always counts.
            if last > index || kind == .disconnected {
                events.append(RecordingEvent(kind: kind, start: points[index].date,
                                             end: points[last].date.addingTimeInterval(interval),
                                             rssi: Stats.median(points[index...last].compactMap { $0.sample?.rssi }),
                                             spotID: points[index].spotID))
            }
            index = last + 1
        }
        return events
    }

    // MARK: Slow or patchy

    /// Long enough to tell a bad patch from a few unlucky pings.
    private static let stretchLength: TimeInterval = 300
    /// Half a stretch of the drop monitor. With fewer, one lost ping weighs too much.
    private static let minimumPoints = 30
    /// The odd lost ping is normal on Wi-Fi. From here on calls and games suffer.
    private static let patchyLoss = 5.0
    /// An idle Mac's Wi-Fi naps between checks and answers late, so the 25 ms used for
    /// rooms would be too strict.
    private static let slowDelay = 100.0
    /// Below this, the internet lost practically nothing.
    private static let cleanLoss = 1.0

    private struct Stretch {
        /// All of them, for the times.
        var points: [RecordingPoint]
        /// Those outside outages.
        var usable: [RecordingPoint]
        var judged: Set<RecordingEvent.Degraded.Side> = []
        var trouble: RecordingEvent.Degraded?
    }

    /// Five-minute stretches of a segment. Only the drop monitor is judged, because a walk
    /// passes through places where nobody sits.
    private static func judge(_ points: [RecordingPoint], in recording: Recording, outages: [RecordingEvent], answers: Answers) -> [Stretch] {
        guard recording.kind == .watch, let start = points.first?.date else { return [] }
        // While only names fail, pings still tell how good the connection is.
        let down = outages.filter { $0.kind != .namesFailing }
        return Dictionary(grouping: points) { Int($0.date.timeIntervalSince(start) / stretchLength) }.sorted { $0.key < $1.key }.map { _, points in
            let down = down.filter { $0.start <= points.last!.date && points[0].date < $0.end }
            var stretch = Stretch(points: points, usable: points.filter { point in !down.contains { $0.start <= point.date && point.date < $0.end } })
            for side in answers.router ? [RecordingEvent.Degraded.Side.wifi, .internet] : [.unknown] {
                // Nothing can be said about the internet while the way to it is in trouble.
                guard stretch.trouble == nil, let (loss, delay) = quality(of: side, in: stretch.usable, answers: answers) else { break }
                stretch.judged.insert(side)
                if loss >= patchyLoss {
                    stretch.trouble = .init(side: side, problem: .patchy(lossPercent: loss))
                } else if let delay, delay >= slowDelay {
                    stretch.trouble = .init(side: side, problem: .slow(delayMs: delay))
                }
            }
            return stretch
        }
    }

    /// Nil if too little was tried to tell.
    private static func quality(of side: RecordingEvent.Degraded.Side, in points: [RecordingPoint], answers: Answers) -> (loss: Double, delay: Double?)? {
        func measure(_ probes: [Probe]) -> (loss: Double, delay: Double?)? {
            let tried = probes.filter { $0 != .notRun }
            guard tried.count >= minimumPoints else { return nil }
            return (100 * Double(tried.filter { $0 == .lost }.count) / Double(tried.count), Stats.median(tried.compactMap(\.ms)))
        }
        /// The better of the servers, so that one server's trouble isn't blamed on your provider.
        func internet(_ points: [RecordingPoint]) -> (loss: Double, delay: Double?)? {
            let servers = answers.servers.compactMap { server in measure(points.compactMap(server)) }
            return servers.map(\.loss).min().map { ($0, servers.compactMap(\.delay).min()) }
        }
        switch side {
        case .unknown: return internet(points)
        case .wifi:
            guard let router = measure(points.map(\.gateway)) else { return nil }
            // The internet is reached over the same Wi-Fi. If it answers well, the router
            // merely has better things to do than answer pings.
            guard let beyond = internet(points) else { return router }
            return (beyond.loss < cleanLoss ? 0 : router.loss, (beyond.delay ?? slowDelay) < slowDelay ? nil : router.delay)
        case .internet:
            // What gets lost when the router doesn't answer either was lost on Wi-Fi.
            let reached = points.filter { $0.gateway.ms != nil }
            guard let router = measure(reached.map(\.gateway)), let beyond = internet(reached) else { return nil }
            return (beyond.loss, beyond.delay.flatMap { delay in router.delay.map { delay - $0 } })
        }
    }

    /// Joins neighbouring stretches with the same trouble.
    private static func degraded(_ stretches: [Stretch], interval: Double, answers: Answers) -> [RecordingEvent] {
        func isSame(_ a: Stretch, _ b: Stretch) -> Bool {
            guard let a = a.trouble, let b = b.trouble, a.side == b.side else { return false }
            switch (a.problem, b.problem) {
            case (.patchy, .patchy), (.slow, .slow): return true
            default: return false
            }
        }
        var joined: [Stretch] = []
        for stretch in stretches {
            if let last = joined.last, isSame(last, stretch) {
                joined[joined.count - 1].points += stretch.points
                joined[joined.count - 1].usable += stretch.usable
            } else {
                joined.append(stretch)
            }
        }
        return joined.compactMap { stretch in
            guard var trouble = stretch.trouble, let whole = quality(of: trouble.side, in: stretch.usable, answers: answers) else { return nil }
            switch trouble.problem {
            case .patchy: trouble.problem = .patchy(lossPercent: whole.loss)
            case .slow(let delay): trouble.problem = .slow(delayMs: whole.delay ?? delay)
            }
            return RecordingEvent(kind: .degraded(trouble), start: stretch.points[0].date, end: stretch.points.last!.date.addingTimeInterval(interval),
                                  rssi: Stats.median(stretch.usable.compactMap { $0.sample?.rssi }), spotID: nil)
        }
    }
}
