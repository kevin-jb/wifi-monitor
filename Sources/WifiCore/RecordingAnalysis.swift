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
    }

    public var kind: Kind
    public var start: Date
    public var end: Date
    /// Signal when it happened, if connected.
    public var rssi: Int?
    public var roomID: UUID?

    public var id: String { "\(start.timeIntervalSince1970)-\(kind)" }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// An unbroken stretch of a walk spent in one room.
public struct RoomVisit: Equatable, Sendable {
    public var roomID: UUID
    public var start: Date
    public var end: Date
}

/// All of a walk's readings in one room, however often it was entered.
public struct RoomSignal: Identifiable, Equatable, Sendable {
    public var roomID: UUID
    /// Nil if Wi-Fi was never connected there.
    public var typical: Int?
    public var weakest: Int?
    /// In the order used.
    public var bssids: [String]

    public var id: UUID { roomID }
}

public enum RecordingAnalysis {
    public static func visits(in recording: Recording) -> [RoomVisit] {
        var visits: [RoomVisit] = [], previous: UUID?
        for point in recording.points {
            // A visit lasts until the next room is chosen.
            if let previous, !visits.isEmpty, previous == visits[visits.count - 1].roomID { visits[visits.count - 1].end = point.date }
            if let room = point.roomID, room != previous { visits.append(RoomVisit(roomID: room, start: point.date, end: point.date)) }
            previous = point.roomID
        }
        return visits
    }

    /// In the order first visited.
    public static func roomSignals(in recording: Recording) -> [RoomSignal] {
        let samples = Dictionary(grouping: recording.points.filter { $0.roomID != nil }, by: { $0.roomID! })
            .mapValues { $0.compactMap(\.sample) }
        var seen: Set<UUID> = []
        return recording.points.compactMap(\.roomID).filter { seen.insert($0).inserted }.map { room in
            let here = samples[room] ?? []
            return RoomSignal(roomID: room, typical: Stats.median(here.map(\.rssi)), weakest: here.map(\.rssi).min(),
                              bssids: here.compactMap(\.bssid).reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
        }
    }

    public static func events(in recording: Recording, directory: APDirectory = APDirectory()) -> [RecordingEvent] {
        // Split where readings stopped, such as during sleep, so that a gap isn't
        // mistaken for an outage or a roam.
        var segments: [[RecordingPoint]] = []
        for point in recording.points {
            if let last = segments.last?.last,
               point.date.timeIntervalSince(last.date) <= max(recording.intervalSeconds * 5, 10) {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
        }
        let routerAnswers = recording.points.contains { $0.gateway.ms != nil }
        return segments
            .flatMap { roams(in: $0, directory: directory) + outages(in: $0, interval: recording.intervalSeconds, routerAnswers: routerAnswers) }
            .sorted { $0.start < $1.start }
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
            return RecordingEvent(kind: .roam(roam), start: points[i].date, end: points[j].date, rssi: old.rssi, roomID: points[j].roomID)
        }
    }

    private static func outages(in points: [RecordingPoint], interval: Double, routerAnswers: Bool) -> [RecordingEvent] {
        func state(_ p: RecordingPoint) -> RecordingEvent.Kind? {
            if p.sample == nil { return .disconnected }
            guard routerAnswers else { return p.internet == .lost ? .unexplainedOutage : nil }
            if p.routerLost { return .routerUnreachable }
            if p.internet == .lost, p.gateway.ms != nil { return .internetDown }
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
                                             roomID: points[index].roomID))
            }
            index = last + 1
        }
        return events
    }
}
