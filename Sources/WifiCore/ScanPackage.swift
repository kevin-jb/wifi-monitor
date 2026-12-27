import Foundation

/// A value that is written as "unknown" when it's missing, so that a gap never looks like an
/// answer and every field is always there.
public enum Known<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    case known(Value)
    case unknown

    public init(_ value: Value?) { self = value.map(Known.known) ?? .unknown }

    public var value: Value? { if case .known(let value) = self { return value } else { return nil } }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        self = c.decodeNil() || (try? c.decode(String.self)) == "unknown" ? .unknown : .known(try c.decode(Value.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .known(let value): try c.encode(value)
        case .unknown: try c.encode("unknown")
        }
    }
}

extension KeyedDecodingContainer {
    /// Packages made by earlier versions may lack a field.
    func decode<Value>(_ type: Known<Value>.Type, forKey key: Key) throws -> Known<Value> {
        try decodeIfPresent(type, forKey: key) ?? .unknown
    }
}

/// Everything an AI gets to see. It's a separate set of types on purpose: none of them holds
/// a `WifiSample`, `HeardNetwork`, `AccessPoint` or `PingResult`, which carry addresses and
/// network names. IDs such as `m-3` belong to one package only.
public struct ScanPackage: Codable, Equatable, Sendable {
    public var version = 1
    /// Such as "package-7".
    public var package: String
    public var madeAt: String
    public var instructions = AgentInstructions.text
    /// The kinds of data in here.
    public var contains: [String]
    public var scan: Scan
    public var home: Home
    public var limits: Limits
    public var problems: [Problem]
    public var rooms: [Room]
    public var measurements: [Measurement]
    public var accessPoints: [AccessPoint]
    public var unifi: Known<[UniFiReading]>
    public var networks: Known<[WifiNetwork]>
    public var otherDevices: Known<[OtherDevice]>
    public var walk: Known<Walk>
    public var drops: Known<Drops>
    public var findings: Known<[Finding]>
    /// By kind of finding, what the app's rule for it is, with its threshold.
    public var rules: Known<[String: String]>
    public var history: [Fix]
    public var gaps: [Gap]

    // MARK: What you filled in

    public struct Scan: Codable, Equatable, Sendable {
        /// "separate" if spots were measured one at a time, possibly weeks apart.
        public var kind: String
        public var startedAt: Known<String>
        public var finishedAt: Known<String>
        public var warnings: Known<[String]>
    }

    public struct Home: Codable, Equatable, Sendable {
        public var type: Known<String>
        public var areaM2: Known<Double>
        public var floors: Known<Int>
        public var walls: Known<String>
        public var internetPlanMbps: Plan
        public var routerModel: Known<String>
        public var accessPointModels: Known<String>
    }

    public struct Plan: Codable, Equatable, Sendable {
        public var down: Known<Double>
        public var up: Known<Double>
    }

    public struct Limits: Codable, Equatable, Sendable {
        /// "own" or "rent".
        public var ownership: Known<String>
        public var drillingPossible: Known<Bool>
        public var newCablePossible: Known<Bool>
        public var budget: Known<String>
        public var mustStay: Known<String>
    }

    public struct Problem: Codable, Equatable, Sendable {
        public var id: String
        public var text: Known<String>
        public var rooms: [String]
        public var when: Known<String>
        public var devices: Known<String>
        public var connectionDrops: Bool
    }

    public struct Room: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var floor: Known<String>
        public var use: Known<String>
        public var hasRouter: Known<Bool>
        public var hasAccessPoint: Known<Bool>
        public var hasNetworkSocket: Known<Bool>
        public var spots: [Spot]
    }

    public struct Spot: Codable, Equatable, Sendable {
        /// Starts with its room's number: `spot-3a` is in `room-3`.
        public var id: String
        /// Unknown if it's the room's only one.
        public var name: Known<String>
    }

    // MARK: What was measured

    public struct Numbers: Codable, Equatable, Sendable {
        /// The median.
        public var typical: Double
        /// The weakest signal or link rate, the highest noise, or the 95th percentile of delay.
        public var worst: Double
        /// From the 10th to the 90th percentile.
        public var spread: Double
    }

    public struct Ping: Codable, Equatable, Sendable {
        public var sent: Int
        public var lostPercent: Double
        public var delayMs: Known<Numbers>
        public var jitterMs: Known<Double>
    }

    public struct Speed: Codable, Equatable, Sendable {
        public var downMbps: Double
        public var upMbps: Double
        public var responsivenessRpm: Known<Double>
        public var idleDelayMs: Known<Double>
    }

    public struct Measurement: Codable, Equatable, Sendable {
        public var id: String
        public var room: String
        public var spot: String
        public var measuredAt: String
        public var score: Int
        public var accessPoint: Known<String>
        public var band: Known<String>
        public var channel: Known<Int>
        public var widthMhz: Known<Int>
        public var wifiGeneration: Known<String>
        public var signalDbm: Known<Numbers>
        public var noiseDbm: Known<Numbers>
        public var linkRateMbps: Known<Numbers>
        public var routerPing: Known<Ping>
        public var internetPing: Known<Ping>
        public var nameLookups: Known<Ping>
        public var speed: Known<Speed>
        public var heard: Known<Heard>
        public var onEthernetOrVpn: Bool
        public var justJoinedWifi: Known<Bool>
        public var notTested: [String]
    }

    public struct Heard: Codable, Equatable, Sendable {
        public var accessPoints: [HeardAccessPoint]
        public var neighbours: [Neighbours]
    }

    public struct HeardAccessPoint: Codable, Equatable, Sendable {
        public var accessPoint: String
        public var band: String
        public var channel: Int
        public var signalDbm: Int
    }

    /// How many access points of other people were heard on one channel.
    public struct Neighbours: Codable, Equatable, Sendable {
        public var band: String
        public var channel: Int
        public var count: Int
        public var strongestDbm: Int
    }

    // MARK: Access points

    public struct AccessPoint: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var model: Known<String>
        public var online: Known<Bool>
        /// "cable" or "mesh".
        public var connectedBy: Known<String>
        public var updateAvailable: Known<Bool>
    }

    public struct UniFiReading: Codable, Equatable, Sendable {
        public var id: String
        public var readAt: String
        public var radios: [Radio]
        public var thisMac: Known<ThisMac>
    }

    public struct Radio: Codable, Equatable, Sendable {
        public var accessPoint: String
        public var band: String
        public var channel: Known<Int>
        public var widthMhz: Known<Int>
        public var powerDbm: Known<Int>
        public var powerSetting: Known<String>
        public var airtimePercent: Known<Double>
        public var retriesPercent: Known<Double>
        public var devices: Known<Int>
        /// "off" or a limit, below which the access point sends a device away.
        public var minimumRssi: Known<String>
    }

    /// Settings of one of your Wi-Fi networks.
    public struct WifiNetwork: Codable, Equatable, Sendable {
        public var id: String
        public var isOn: Known<Bool>
        public var usedByThisMac: Known<Bool>
        public var forSmartHome: Known<Bool>
        public var bands: Known<[String]>
        public var security: Known<String>
        public var fastRoaming: Known<Bool>
        public var bssTransition: Known<Bool>
        public var bandSteering: Known<Bool>
    }

    /// Another device on Wi-Fi, by type only.
    public struct OtherDevice: Codable, Equatable, Sendable {
        public var id: String
        public var type: Known<String>
        public var accessPoint: Known<String>
        public var band: Known<String>
        /// How strongly the access point hears it.
        public var signalDbm: Known<Int>
    }

    /// How strongly the access point hears this Mac, which is often weaker than the reverse.
    public struct ThisMac: Codable, Equatable, Sendable {
        public var accessPoint: Known<String>
        public var signalDbm: Known<Int>
    }

    // MARK: Recordings

    public struct Walk: Codable, Equatable, Sendable {
        public var id: String
        public var startedAt: String
        public var minutes: Double
        public var visits: [Visit]
        public var problems: [Trouble]
    }

    public struct Visit: Codable, Equatable, Sendable {
        public var id: String
        public var room: String
        public var spot: String
        public var startedAt: String
        public var seconds: Int
        public var typicalSignalDbm: Known<Int>
        public var weakestSignalDbm: Known<Int>
        /// In use at the end.
        public var accessPoint: Known<String>
        public var switches: [Switch]
        /// Empty if the Mac was on a good one.
        public var strongerAccessPoint: Known<[Stronger]>
    }

    public struct Switch: Codable, Equatable, Sendable {
        public var afterSeconds: Int
        public var from: String
        public var to: String
        public var signalBeforeDbm: Int
        public var signalAfterDbm: Int
        public var lostReplies: Int
        public var late: Bool
    }

    public struct Stronger: Codable, Equatable, Sendable {
        public var accessPoint: String
        public var band: String
        public var signalDbm: Int
        public var strongerByDb: Int
    }

    public struct Drops: Codable, Equatable, Sendable {
        public var id: String
        public var startedAt: String
        /// Without the time the Mac slept.
        public var minutes: Double
        public var problems: [Trouble]
    }

    public struct Trouble: Codable, Equatable, Sendable {
        public var id: String
        public var startedAt: String
        public var seconds: Double
        public var cause: String
        public var signalDbm: Known<Int>
        public var lostPercent: Known<Double>
        public var delayMs: Known<Double>
    }

    // MARK: What the app made of it

    public struct Finding: Codable, Equatable, Sendable {
        public var id: String
        public var kind: String
        public var severity: String
        /// Spots or an access point.
        public var about: [String]
        /// "any" if it isn't about one band.
        public var band: String
        /// Records in this package that show it. Empty if it was last seen in one that isn't here.
        public var evidence: [String]
        public var seen: Int
        public var checks: Int
        public var cameBack: Bool
        public var lastSeen: String
    }

    public struct Fix: Codable, Equatable, Sendable {
        public var id: String
        public var fixedAt: String
        public var kind: String
        public var about: [String]
        public var note: Known<String>
        public var cameBack: Bool
        public var spots: [Change]
    }

    /// One spot before and after a fix.
    public struct Change: Codable, Equatable, Sendable {
        public var spot: String
        public var scoreBefore: Int
        public var scoreAfter: Int
        public var signalBeforeDbm: Int
        public var signalAfterDbm: Int
        public var result: String
    }

    public struct Gap: Codable, Equatable, Sendable {
        public var what: String
        /// An ID, or "home".
        public var `where`: String
        public var why: String

        public init(what: String, where place: String, why: String) {
            self.what = what
            self.where = place
            self.why = why
        }
    }

    // MARK: As a file

    /// The same package always gives the same bytes.
    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public init(json: Data) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self = try decoder.decode(ScanPackage.self, from: json)
    }
}

extension ScanPackage {
    init(package: String, madeAt: String, contains: [String], scan: Scan, home: Home, limits: Limits, problems: [Problem], rooms: [Room],
         measurements: [Measurement], accessPoints: [AccessPoint], unifi: Known<[UniFiReading]>, networks: Known<[WifiNetwork]>, otherDevices: Known<[OtherDevice]>,
         walk: Known<Walk>, drops: Known<Drops>,
         findings: Known<[Finding]>, rules: Known<[String: String]>, history: [Fix], gaps: [Gap]) {
        self.package = package
        self.madeAt = madeAt
        self.contains = contains
        self.scan = scan
        self.home = home
        self.limits = limits
        self.problems = problems
        self.rooms = rooms
        self.measurements = measurements
        self.accessPoints = accessPoints
        self.unifi = unifi
        self.networks = networks
        self.otherDevices = otherDevices
        self.walk = walk
        self.drops = drops
        self.findings = findings
        self.rules = rules
        self.history = history
        self.gaps = gaps
    }
}
