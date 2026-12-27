import Foundation

public enum Grade: String, Codable, Sendable {
    case good = "Good", fair = "Fair", poor = "Poor"

    public init(score: Int) { self = score >= 80 ? .good : score >= 60 ? .fair : .poor }

    /// The weakest signal, in dBm, that still counts as good or fair.
    public static let goodSignal = -65, fairSignal = -72

    public static func signal(_ rssi: Int) -> Grade { rssi >= goodSignal ? .good : rssi >= fairSignal ? .fair : .poor }
}

/// One spot's measurement reduced to the numbers people compare.
public struct RoomSummary: Identifiable, Equatable, Sendable {
    public var place: Place
    public var measurement: RoomMeasurement
    public var rssi: Int
    public var noise: Int?
    public var txRateMbps: Double?
    public var link: WifiSample
    public var score: Int

    public var id: UUID { place.id }
    public var grade: Grade { Grade(score: score) }
    public var snr: Int? { noise.map { rssi - $0 } }

    /// The link with the typical signal in place of a single reading.
    var typicalLink: WifiSample {
        var link = link
        link.rssi = rssi
        return link
    }

    /// Nil if the measurement has no Wi-Fi readings.
    public init?(place: Place, measurement: RoomMeasurement, bestDownMbps: Double?) {
        let samples = measurement.samples
        guard let rssi = Stats.median(samples.map(\.rssi)) else { return nil }
        self.place = place
        self.measurement = measurement
        self.rssi = rssi
        noise = Stats.median(samples.compactMap(\.noise))
        txRateMbps = Stats.median(samples.compactMap(\.txRateMbps))
        // Describe the access point used for most of the test.
        let bssid = Stats.mostCommon(samples.compactMap(\.bssid))
        link = samples.last { $0.bssid == bssid } ?? samples[samples.count - 1]
        score = Self.score(rssi: rssi, ping: measurement.gatewayPing, down: measurement.speed?.downMbps, bestDown: bestDownMbps)
    }

    /// The newest usable measurement of each spot, in the order of rooms. Tests are skipped.
    public static func latest(rooms: [Room], measurements: [RoomMeasurement], tests: Set<String> = []) -> [RoomSummary] {
        let newest = rooms.flatMap(\.places).compactMap { place -> (Place, RoomMeasurement)? in
            measurements.filter { $0.spotID == place.id && !$0.samples.isEmpty && !tests.contains($0.id.uuidString) }
                .max { $0.date < $1.date }.map { (place, $0) }
        }
        let best = newest.compactMap { $0.1.speed?.downMbps }.max()
        return newest.compactMap { RoomSummary(place: $0.0, measurement: $0.1, bestDownMbps: best) }
    }

    /// A room is as good as its lowest spot, because an average would hide the one bad place.
    public static func lowest(of room: Room, in summaries: [RoomSummary]) -> RoomSummary? {
        summaries.filter { $0.place.roomID == room.id }.min { $0.score < $1.score }
    }

    static func score(rssi: Int, ping: PingResult?, down: Double?, bestDown: Double?) -> Int {
        var parts: [(value: Double, weight: Double)] = [
            (Stats.interpolate(Double(rssi), [(-90, 0), (-80, 15), (-72, 55), (-67, 78), (-60, 92), (-50, 100)]), 0.45),
        ]
        if let ping, ping.sent > 0 {
            let loss = min(ping.lossPercent * 12, 70)
            let jitter = min(max((ping.jitterMs ?? 0) - 5, 0) * 1.5, 25)
            let delay = min(max((ping.medianMs ?? 0) - 10, 0), 25)
            parts.append((max(100 - loss - jitter - delay, 0), 0.35))
        }
        if let down, let bestDown, bestDown > 0 {
            // Half the best room's speed is still comfortable; below that it hurts.
            parts.append((Stats.interpolate(down / bestDown, [(0, 0), (0.25, 40), (0.5, 75), (0.8, 100)]), 0.2))
        }
        var score = parts.map { $0.value * $0.weight }.reduce(0, +) / parts.map(\.weight).reduce(0, +)
        // A very weak link or real packet loss can't be averaged away.
        if rssi <= -75 || (ping?.lossPercent ?? 0) >= 5 { score = min(score, 55) }
        return Int(score.rounded())
    }
}
