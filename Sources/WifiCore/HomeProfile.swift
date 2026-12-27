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
}
