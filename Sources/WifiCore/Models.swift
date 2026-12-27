import Foundation

public enum Band: String, Codable, CaseIterable, Sendable {
    case ghz2 = "2.4 GHz"
    case ghz5 = "5 GHz"
    case ghz6 = "6 GHz"
}

/// One reading of the Mac's current Wi-Fi link.
public struct WifiSample: Codable, Equatable, Sendable {
    public var date: Date
    /// Nil when macOS hides it because Location permission is missing.
    public var ssid: String?
    public var bssid: String?
    public var rssi: Int
    public var noise: Int?
    public var txRateMbps: Double?
    public var channel: Int?
    public var band: Band?
    public var widthMHz: Int?
    public var phyMode: String?

    public init(date: Date, ssid: String? = nil, bssid: String? = nil, rssi: Int, noise: Int? = nil,
                txRateMbps: Double? = nil, channel: Int? = nil, band: Band? = nil,
                widthMHz: Int? = nil, phyMode: String? = nil) {
        self.date = date
        self.ssid = ssid
        self.bssid = bssid.flatMap(MACAddress.normalize)
        self.rssi = rssi
        self.noise = noise
        self.txRateMbps = txRateMbps
        self.channel = channel
        self.band = band
        self.widthMHz = widthMHz
        self.phyMode = phyMode
    }

    public var snr: Int? { noise.map { rssi - $0 } }
}

/// A network heard during a scan, including the user's own access points.
public struct HeardNetwork: Codable, Equatable, Sendable {
    public var ssid: String?
    public var bssid: String?
    public var rssi: Int
    public var channel: Int
    public var band: Band
    public var widthMHz: Int?

    public init(ssid: String?, bssid: String?, rssi: Int, channel: Int, band: Band, widthMHz: Int? = nil) {
        self.ssid = ssid
        self.bssid = bssid.flatMap(MACAddress.normalize)
        self.rssi = rssi
        self.channel = channel
        self.band = band
        self.widthMHz = widthMHz
    }
}

public struct PingResult: Codable, Equatable, Sendable {
    public var host: String
    public var sent: Int
    public var received: Int
    public var timesMs: [Double]

    public init(host: String, sent: Int, received: Int, timesMs: [Double]) {
        self.host = host
        self.sent = sent
        self.received = received
        self.timesMs = timesMs
    }

    public var lossPercent: Double {
        sent > 0 ? 100 * Double(max(0, sent - received)) / Double(sent) : 0
    }
    public var medianMs: Double? { Stats.median(timesMs) }
    public var p95Ms: Double? { Stats.percentile(timesMs, 0.95) }
    /// Mean change between consecutive replies.
    public var jitterMs: Double? { Stats.jitter(timesMs) }
}

public struct SpeedResult: Codable, Equatable, Sendable {
    public var downMbps: Double
    public var upMbps: Double
    /// Round trips per minute while the link is busy. Higher is better.
    public var responsivenessRPM: Double?
    public var idleLatencyMs: Double?

    public init(downMbps: Double, upMbps: Double, responsivenessRPM: Double? = nil, idleLatencyMs: Double? = nil) {
        self.downMbps = downMbps
        self.upMbps = upMbps
        self.responsivenessRPM = responsivenessRPM
        self.idleLatencyMs = idleLatencyMs
    }
}

public struct RoomMeasurement: Codable, Identifiable, Equatable, Sendable {
    /// Saved as `roomID` since before rooms had spots.
    enum CodingKeys: String, CodingKey {
        case id, spotID = "roomID", date, samples, gatewayPing, internetPing, speed, heard, otherRouteActive, problems, dns, afterReconnect
    }

    public var id: UUID
    public var spotID: UUID
    public var date: Date
    public var samples: [WifiSample]
    public var gatewayPing: PingResult?
    public var internetPing: PingResult?
    public var speed: SpeedResult?
    public var heard: [HeardNetwork]
    /// True when traffic was not using Wi-Fi by default (Ethernet or a VPN), so
    /// internet results may not describe the Wi-Fi link.
    public var otherRouteActive: Bool
    /// Tests that did not produce a result, in words the user can act on.
    public var problems: [String]
    // Optional, because measurements saved by earlier versions have neither.
    /// Lookups of a name through the DNS servers of the Wi-Fi network.
    public var dns: PingResult?
    /// The Mac had joined Wi-Fi in the last few minutes, so it had only just picked an
    /// access point. That can hide a roaming problem.
    public var afterReconnect: Bool?

    public init(id: UUID = UUID(), spotID: UUID, date: Date, samples: [WifiSample],
                gatewayPing: PingResult? = nil, internetPing: PingResult? = nil,
                speed: SpeedResult? = nil, heard: [HeardNetwork] = [],
                otherRouteActive: Bool = false, problems: [String] = []) {
        self.id = id
        self.spotID = spotID
        self.date = date
        self.samples = samples
        self.gatewayPing = gatewayPing
        self.internetPing = internetPing
        self.speed = speed
        self.heard = heard
        self.otherRouteActive = otherRouteActive
        self.problems = problems
    }
}

public enum Probe: Codable, Equatable, Sendable {
    case notRun
    case lost
    case reply(ms: Double)

    public var ms: Double? { if case .reply(let ms) = self { return ms } else { return nil } }
}

public struct RecordingPoint: Codable, Equatable, Sendable {
    enum CodingKeys: String, CodingKey { case date, sample, gateway, internet, spotID = "roomID", secondInternet, web, dns }

    public var date: Date
    /// Nil when the Mac was not connected to Wi-Fi.
    public var sample: WifiSample?
    public var gateway: Probe
    public var internet: Probe
    public var spotID: UUID?
    // Optional, because recordings saved by earlier versions have none of these.
    /// A ping to a second server, so that one server's trouble isn't mistaken for an outage.
    public var secondInternet: Probe?
    /// A web connection, only tried when neither server answers.
    public var web: Probe?
    /// A lookup through the DNS servers of the Wi-Fi network.
    public var dns: Probe?

    public init(date: Date, sample: WifiSample?, gateway: Probe = .notRun, internet: Probe = .notRun, spotID: UUID? = nil,
                secondInternet: Probe? = nil, web: Probe? = nil, dns: Probe? = nil) {
        self.secondInternet = secondInternet
        self.web = web
        self.dns = dns
        self.date = date
        self.sample = sample
        self.gateway = gateway
        self.internet = internet
        self.spotID = spotID
    }

    /// Neither the router nor anything beyond it answered. If the internet replied,
    /// the router is merely ignoring pings or macOS is blocking them. The router isn't
    /// pinged when the Mac has no address for it, which is an outage too.
    public var routerLost: Bool { gateway.ms == nil && !internetWorks && (gateway == .lost || internet == .lost) }

    /// Something on the internet answered.
    public var internetWorks: Bool { [internet, secondInternet, web].contains { $0?.ms != nil } }
    /// The internet was tried in every way, and nothing answered.
    public var internetLost: Bool { internet == .lost && !internetWorks }
}

/// The access points heard from one spot during a walk.
public struct RoomScan: Codable, Equatable, Sendable {
    enum CodingKeys: String, CodingKey { case date, spotID = "roomID", link, heard }

    /// When the scan started.
    public var date: Date
    public var spotID: UUID
    /// The Mac's link just before the scan, which can itself make the Mac switch.
    public var link: WifiSample
    /// Empty if the scan failed.
    public var heard: [HeardNetwork]

    public init(date: Date, spotID: UUID, link: WifiSample, heard: [HeardNetwork]) {
        self.date = date
        self.spotID = spotID
        self.link = link
        self.heard = heard
    }
}

/// A continuous recording: a walk through the house, or a long watch for drops.
public struct Recording: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case walk, watch }

    public var id: UUID
    public var kind: Kind
    public var intervalSeconds: Double
    public var points: [RecordingPoint]
    /// Optional, because recordings saved by earlier versions have none.
    public var scans: [RoomScan]?

    public init(id: UUID = UUID(), kind: Kind, intervalSeconds: Double, points: [RecordingPoint] = []) {
        self.id = id
        self.kind = kind
        self.intervalSeconds = intervalSeconds
        self.points = points
    }

    public var start: Date? { points.first?.date }
    public var duration: TimeInterval {
        guard let a = points.first?.date, let b = points.last?.date else { return 0 }
        return b.timeIntervalSince(a)
    }
}
