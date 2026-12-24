import Foundation

public struct SavedData: Codable, Equatable, Sendable {
    public var rooms: [Room] = []
    public var measurements: [RoomMeasurement] = []
    /// BSSID to access point name, learned from UniFi.
    public var learnedAccessPoints: [String: String] = [:]
    /// The access points UniFi last reported, without their readings. They keep names right
    /// while the console can't be reached.
    public var knownAccessPoints: [AccessPoint] = []
    /// Every problem found, with what you decided about it.
    public var issues: [Issue] = []
    /// Measurements and recordings you marked as a test, by `CheckSource.id`.
    public var tests: Set<String> = []

    public init(rooms: [Room] = [], measurements: [RoomMeasurement] = [], learnedAccessPoints: [String: String] = [:]) {
        self.rooms = rooms
        self.measurements = measurements
        self.learnedAccessPoints = learnedAccessPoints
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rooms = try c.decode([Room].self, forKey: .rooms)
        measurements = try c.decode([RoomMeasurement].self, forKey: .measurements)
        learnedAccessPoints = try c.decode([String: String].self, forKey: .learnedAccessPoints)
        // Files saved by earlier versions have none of these.
        knownAccessPoints = try c.decodeIfPresent([AccessPoint].self, forKey: .knownAccessPoints) ?? []
        issues = try c.decodeIfPresent([Issue].self, forKey: .issues) ?? []
        tests = try c.decodeIfPresent(Set<String>.self, forKey: .tests) ?? []
    }
}

/// Plain JSON files in one folder on this Mac. Recordings get a file each because
/// an overnight one is large.
public struct Store: Sendable {
    let folder: URL

    public init(folder: URL) { self.folder = folder }

    private var dataFile: URL { folder.appendingPathComponent("data.json") }
    private var recordingsFolder: URL { folder.appendingPathComponent("recordings") }
    private func file(_ id: UUID) -> URL { recordingsFolder.appendingPathComponent("\(id.uuidString).json") }

    /// Throws if a file exists but can't be read, so the caller doesn't overwrite it.
    public func load() throws -> SavedData {
        guard FileManager.default.fileExists(atPath: dataFile.path) else { return SavedData() }
        return try JSONDecoder().decode(SavedData.self, from: Data(contentsOf: dataFile))
    }

    public func save(_ data: SavedData) throws { try write(data, to: dataFile) }

    /// Newest first. Unreadable recordings are left on disk and skipped.
    public func loadRecordings() -> [Recording] {
        let files = (try? FileManager.default.contentsOfDirectory(at: recordingsFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Recording.self, from: Data(contentsOf: $0)) }
            .sorted { ($0.start ?? .distantPast) > ($1.start ?? .distantPast) }
    }

    public func save(_ recording: Recording) throws { try write(recording, to: file(recording.id)) }

    public func delete(recording id: UUID) throws { try FileManager.default.removeItem(at: file(id)) }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
