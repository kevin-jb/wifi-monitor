import Foundation

/// One guided round through the home. It's saved after every step, so that it survives
/// quitting. What's being measured right now isn't in here.
public struct HomeScan: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case quick, full, recheck }

    public struct Step: Codable, Equatable, Sendable {
        public enum Task: Codable, Equatable, Sendable { case spot(UUID, speedTest: Bool), walk }
        /// `done` holds the ID of the measurement or recording.
        public enum State: Codable, Equatable, Sendable { case pending, done(UUID), skipped, failed(String) }

        public var task: Task
        public var state = State.pending

        public var spotID: UUID? { if case .spot(let id, _) = task { id } else { nil } }
    }

    /// What can make the results less certain, as it was when the scan started.
    public enum Warning: String, Codable, CaseIterable, Sendable {
        /// Traffic used Ethernet or a VPN.
        case otherRoute = "on_ethernet_or_vpn"
        case noLocation = "no_location_permission"
        case justJoined = "just_joined_wifi"
        /// The app had only just opened, so it can't tell.
        case joinTimeUnknown = "time_of_joining_wifi_unknown"
    }

    /// After this, the first steps no longer describe the same situation as the last.
    static let patience: TimeInterval = 86_400

    public var id = UUID()
    public var number: Int
    public var kind: Kind
    public var started: Date
    /// Set by Finish, or once everything is done.
    public private(set) var finished: Date?
    /// The router's room first, and the spots of a room together.
    public private(set) var steps: [Step]
    /// A Drop Monitor recording that goes with it.
    public private(set) var watch: UUID?
    public var unifiAtStart: UniFiSnapshot?
    public private(set) var unifiAtEnd: UniFiSnapshot?
    public var warnings: Set<Warning>
    /// When the change was made that a re-scan checks. Nil if an AI asked for the measurements.
    public private(set) var fix: Date?
    /// How many steps went because their spot was deleted.
    public private(set) var deletedSpots = 0

    /// With `only`, just these spots are measured.
    public init(number: Int, kind: Kind, rooms: [Room], routerRoom: UUID?, speedTests: Set<UUID>, only: Set<UUID>? = nil,
                warnings: Set<Warning>, unifi: UniFiSnapshot?, fix: Date? = nil, now: Date = Date()) {
        self.number = number
        self.kind = kind
        started = now
        self.warnings = warnings
        unifiAtStart = unifi
        self.fix = fix
        let spots = (rooms.filter { $0.id == routerRoom } + rooms.filter { $0.id != routerRoom }).flatMap(\.spots).map(\.id).filter { only?.contains($0) ?? true }
        steps = spots.map { Step(task: .spot($0, speedTest: speedTests.contains($0))) }
        if kind == .full, spots.count > 1 { steps.append(Step(task: .walk)) }
    }

    /// One in each room, which is enough for a speed test.
    public static func firstSpots(_ rooms: [Room]) -> Set<UUID> { Set(rooms.compactMap(\.spots.first?.id)) }

    // MARK: Before it starts

    /// Just after joining Wi-Fi, the choice of access point says little about roaming.
    public static let settling: TimeInterval = 600

    public static func warnings(otherRoute: Bool, hasLocation: Bool, lastJoin: Date?, launched: Date, now: Date = Date()) -> Set<Warning> {
        var found: Set<Warning> = []
        if otherRoute { found.insert(.otherRoute) }
        if !hasLocation { found.insert(.noLocation) }
        if let lastJoin {
            if now.timeIntervalSince(lastJoin) < settling { found.insert(.justJoined) }
        } else if now.timeIntervalSince(launched) < settling {
            found.insert(.joinTimeUnknown)
        }
        return found
    }

    /// When a measurement counts again for comparing before and after. Nil if it does already.
    public static func waitEnds(lastJoin: Date?, now: Date = Date()) -> Date? { lastJoin.map { $0.addingTimeInterval(settling) }.flatMap { $0 > now ? $0 : nil } }

    /// What to measure again after a fix: the spots it's about, or all if it doesn't say. Only
    /// spots with an earlier measurement can show a difference.
    public static func recheck(_ wanted: Set<UUID>, after fix: Date, in data: SavedData) -> (spots: Set<UUID>, speedTests: Set<UUID>) {
        let before = RoomComparison.before(fix, in: data), possible = Set(before.keys), about = wanted.intersection(possible)
        let spots = about.isEmpty ? possible : about
        return (spots, spots.filter { before[$0]?.speed != nil && before[$0]?.otherRouteActive == false })
    }

    /// Without the way from room to room.
    public static func minutes(spots: Int, speedTests: Int, hasWalk: Bool) -> Int {
        max(1, Int((Double(spots * 20 + speedTests * 40 + (hasWalk ? spots * 40 : 0)) / 60).rounded()))
    }

    // MARK: While it runs

    /// The first step that nothing has been decided about.
    public var next: Int? { steps.firstIndex { $0.state == .pending } }
    /// Skipped and failed steps can still be done, so with one of those you decide when it's over.
    public var isComplete: Bool { steps.allSatisfy { if case .done = $0.state { true } else { false } } }

    public func canResume(at now: Date = Date()) -> Bool { finished == nil && now.timeIntervalSince(started) < Self.patience }

    /// A finished scan is a record and stays as it is.
    public mutating func set(_ state: Step.State, for index: Int) {
        guard finished == nil, steps.indices.contains(index) else { return }
        steps[index].state = state
    }

    public mutating func finish(at now: Date = Date(), unifi: UniFiSnapshot?) {
        guard finished == nil else { return }
        for index in steps.indices where steps[index].state == .pending { steps[index].state = .skipped }
        unifiAtEnd = unifi
        finished = now
    }

    /// Takes out the spots that are gone. True if there were any.
    public mutating func keepOnly(_ rooms: [Room]) -> Bool {
        let existing = Set(rooms.flatMap(\.spots).map(\.id)), before = steps.count
        steps.removeAll { $0.spotID.map { !existing.contains($0) } ?? false }
        deletedSpots += before - steps.count
        return steps.count < before
    }

    /// Also works after the scan. False if the recording is too short to say much.
    public mutating func attach(_ recording: Recording) -> Bool {
        guard Self.canAttach(recording) else { return false }
        watch = recording.id
        return true
    }

    public static func canAttach(_ recording: Recording) -> Bool { recording.kind == .watch && RecordingAnalysis.activeTime(of: recording) >= Diagnosis.conclusiveRecording }
}
