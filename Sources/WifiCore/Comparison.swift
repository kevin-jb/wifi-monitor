import Foundation

/// One spot before and after a change.
public struct RoomComparison: Identifiable, Equatable, Sendable {
    public enum Verdict: Sendable { case better, same, worse }

    public var place: Place
    /// Scored alike, so that a test only one of them has doesn't look like a change. That
    /// can differ from the score shown elsewhere for the same measurement.
    public var before: RoomSummary
    public var after: RoomSummary
    public var verdict: Verdict

    public var id: UUID { place.id }

    /// Measuring twice in the same spot already differs by a few points.
    static let clearDifference = 8

    static func usable(_ measurements: [RoomMeasurement], tests: Set<String>) -> [RoomMeasurement] {
        measurements.filter { !$0.samples.isEmpty && $0.afterReconnect != true && !tests.contains($0.id.uuidString) }
    }

    /// The measurement of each spot that a change at `date` is compared with.
    public static func before(_ date: Date, in data: SavedData) -> [UUID: RoomMeasurement] {
        let places = Set(data.places.map(\.id)), earlier = usable(data.measurements, tests: data.tests).filter { $0.date < date && places.contains($0.spotID) }
        return Dictionary(earlier.map { ($0.spotID, $0) }) { $0.date > $1.date ? $0 : $1 }
    }

    /// The last usable measurement before `date` against the latest one since, for each spot in
    /// the order of rooms. Spots without both are left out. Right after reconnecting, the Mac has freshly picked
    /// an access point, so those measurements would credit the change with too much.
    public static func around(_ date: Date, rooms: [Room], measurements: [RoomMeasurement], tests: Set<String>) -> [RoomComparison] {
        let usable = usable(measurements, tests: tests)
        let pairs = rooms.flatMap(\.places).compactMap { place -> (place: Place, before: RoomMeasurement, after: RoomMeasurement)? in
            let own = usable.filter { $0.spotID == place.id }
            guard let before = own.filter({ $0.date < date }).max(by: { $0.date < $1.date }),
                  let after = own.filter({ $0.date > date }).max(by: { $0.date < $1.date }) else { return nil }
            return (place, before, after)
        }
        // Over Ethernet or a VPN the test doesn't describe Wi-Fi.
        func down(_ m: RoomMeasurement) -> Double? { m.otherRouteActive ? nil : m.speed?.downMbps }
        func pinged(_ m: RoomMeasurement) -> Bool { (m.gatewayPing?.sent ?? 0) > 0 }
        let best = pairs.flatMap { [down($0.before), down($0.after)] }.compactMap { $0 }.max()

        return pairs.compactMap { place, before, after in
            let bothTested = down(before) != nil && down(after) != nil, bothPinged = pinged(before) && pinged(after)
            func summary(_ measurement: RoomMeasurement) -> RoomSummary? {
                var scored = measurement
                if !bothPinged { scored.gatewayPing = nil }
                var summary = RoomSummary(place: place, measurement: scored, bestDownMbps: bothTested ? best : nil)
                summary?.measurement = measurement
                return summary
            }
            guard let old = summary(before), let new = summary(after) else { return nil }
            let change = new.score - old.score
            return RoomComparison(place: place, before: old, after: new,
                                  verdict: change >= clearDifference ? .better : change <= -clearDifference ? .worse : .same)
        }
    }
}
