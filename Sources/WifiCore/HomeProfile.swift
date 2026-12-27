import Foundation

/// What you tell the app about your home, for the AI. Everything is optional.
public struct HomeProfile: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case house, apartment, other }
    public enum Walls: String, Codable, CaseIterable, Sendable { case light = "plasterboard or wood", brick, concrete, mixed }

    public struct Problem: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        /// What happens.
        public var text: String
        public var rooms: [UUID]
        public var when: String
        public var devices: String
        public var connectionDrops: Bool

        public init(id: UUID = UUID(), text: String = "", rooms: [UUID] = [], when: String = "", devices: String = "", connectionDrops: Bool = false) {
            self.id = id
            self.text = text
            self.rooms = rooms
            self.when = when
            self.devices = devices
            self.connectionDrops = connectionDrops
        }
    }

    public struct RoomAnswers: Codable, Equatable, Sendable {
        public var floor = ""
        public var use = ""
        public var hasAccessPoint: Bool?
        public var hasNetworkSocket: Bool?

        public init(floor: String = "", use: String = "", hasAccessPoint: Bool? = nil, hasNetworkSocket: Bool? = nil) {
            self.floor = floor
            self.use = use
            self.hasAccessPoint = hasAccessPoint
            self.hasNetworkSocket = hasNetworkSocket
        }
    }

    public var kind: Kind?
    public var areaM2: Double?
    public var floors: Int?
    public var walls: Walls?
    public var planDownMbps: Double?
    public var planUpMbps: Double?
    public var routerModel = ""
    public var accessPointModels = ""

    /// False if it's rented.
    public var isOwned: Bool?
    public var canDrill: Bool?
    public var canAddCable: Bool?
    public var budget = ""
    /// Equipment that has to stay.
    public var mustStay = ""

    public var problems: [Problem] = []
    public var routerRoom: UUID?
    /// By the ID of the room.
    public var rooms: [UUID: RoomAnswers] = [:]

    public init() {}

    /// Removes what was said about deleted rooms.
    public mutating func keepOnly(_ existing: [Room]) {
        let ids = Set(existing.map(\.id))
        rooms = rooms.filter { ids.contains($0.key) }
        if let router = routerRoom, !ids.contains(router) { routerRoom = nil }
        for index in problems.indices { problems[index].rooms.removeAll { !ids.contains($0) } }
    }

    /// Fills in the models if you haven't.
    public mutating func fillAccessPointModels(from accessPoints: [AccessPoint]) {
        guard accessPointModels.isEmpty else { return }
        accessPointModels = Dictionary(grouping: accessPoints.compactMap(\.model)) { $0 }.sorted { $0.key < $1.key }
            .map { ($0.value.count > 1 ? "\($0.value.count) " : "") + $0.key }.joined(separator: ", ")
    }
}

/// What the app keeps in `home.json`.
public struct HomeFile: Codable, Equatable, Sendable {
    /// Goes up with every new field, because an older app would drop it when it saves.
    static let version = 3

    enum Unreadable: Error { case newerVersion }

    public var profile = HomeProfile()
    /// Whether packages leave out the names of rooms, spots and access points.
    public var hidesNames = false
    /// The highest number a package ever had, so that none is used twice.
    public var lastPackage = 0
    /// The same for guided scans.
    public var lastScan = 0
    public var connector = ConnectorSettings()

    public init() {}

    private enum CodingKeys: CodingKey { case version, profile, hidesNames, lastPackage, lastScan, connector }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(Int.self, forKey: .version) <= Self.version else { throw Unreadable.newerVersion }
        profile = try c.decode(HomeProfile.self, forKey: .profile)
        hidesNames = try c.decodeIfPresent(Bool.self, forKey: .hidesNames) ?? false
        lastPackage = try c.decodeIfPresent(Int.self, forKey: .lastPackage) ?? 0
        lastScan = try c.decodeIfPresent(Int.self, forKey: .lastScan) ?? 0
        connector = try c.decodeIfPresent(ConnectorSettings.self, forKey: .connector) ?? ConnectorSettings()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.version, forKey: .version)
        try c.encode(profile, forKey: .profile)
        try c.encode(hidesNames, forKey: .hidesNames)
        try c.encode(lastPackage, forKey: .lastPackage)
        try c.encode(lastScan, forKey: .lastScan)
        try c.encode(connector, forKey: .connector)
    }
}

public enum AreaUnit: String, CaseIterable, Sendable {
    case squareMetres = "m²", squareFeet = "sq ft"

    private var size: Double { self == .squareMetres ? 1 : 0.09290304 }
    public func squareMetres(_ shown: Double) -> Double { shown * size }
    public func shown(squareMetres: Double) -> Double { squareMetres / size }
}

/// Numbers as people type them, with a point or a comma.
public enum TypedNumber {
    /// Nil if it isn't a number above zero.
    public static func value(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.allSatisfy({ "0123456789.,".contains($0) }) else { return nil }
        let parts = text.split(omittingEmptySubsequences: false) { ".,".contains($0) }
        let isGrouped = parts.count > 1 && parts[1].count == 3 && (1...3).contains(parts[0].count) && parts[0] != "0"
        // "1,200" is over a thousand and "1,20" isn't.
        let whole = isGrouped ? parts[0] + parts[1] : parts[0], rest = parts.dropFirst(isGrouped ? 2 : 1)
        guard rest.count <= 1, let number = Double(String(whole) + "." + (rest.first.map(String.init) ?? "0")), number > 0 else { return nil }
        return number
    }

    /// At most one decimal.
    public static func text(_ number: Double?) -> String {
        guard let number else { return "" }
        let tenth = (number * 10).rounded() / 10
        return tenth == tenth.rounded() ? String(format: "%.0f", tenth) : String(format: "%.1f", tenth)
    }
}
