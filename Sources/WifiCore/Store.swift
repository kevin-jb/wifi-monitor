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

    /// Every spot of every room.
    public var places: [Place] { rooms.flatMap(\.places) }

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

    public static var standardFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WiFi Monitor")
    }

    /// Next to everything else.
    public var connector: ConnectorFolder { ConnectorFolder(folder.appendingPathComponent("connector")) }
    public var path: String { folder.path }

    private var dataFile: URL { folder.appendingPathComponent("data.json") }
    private var recordingsFolder: URL { folder.appendingPathComponent("recordings") }
    private func file(_ id: UUID) -> URL { recordingsFolder.appendingPathComponent("\(id.uuidString).json") }

    /// Throws if a file exists but can't be read, so the caller doesn't overwrite it.
    public func load() throws -> SavedData {
        guard FileManager.default.fileExists(atPath: dataFile.path) else { return SavedData() }
        let json = try Data(contentsOf: dataFile), data = try JSONDecoder().decode(SavedData.self, from: json)
        // Earlier versions would drop the spots, so whoever goes back needs the old file.
        let copy = folder.appendingPathComponent("data-0.4.json")
        if try JSONDecoder().decode(BeforeSpots.self, from: json).isOld, !FileManager.default.fileExists(atPath: copy.path) {
            try json.write(to: copy, options: .atomic)
        }
        return data
    }

    private struct BeforeSpots: Decodable {
        struct Room: Decodable { var spots: [Spot]? }
        var rooms: [Room]
        var isOld: Bool { rooms.contains { $0.spots == nil } }
    }

    public func save(_ data: SavedData) throws { try write(data, to: dataFile) }

    private var homeFile: URL { folder.appendingPathComponent("home.json") }

    /// Throws like `load`.
    public func loadHome() throws -> HomeFile {
        guard FileManager.default.fileExists(atPath: homeFile.path) else { return HomeFile() }
        return try JSONDecoder().decode(HomeFile.self, from: Data(contentsOf: homeFile))
    }

    /// Never replaces a file it can't read.
    public func save(_ home: HomeFile) throws {
        _ = try loadHome()
        try write(home, to: homeFile)
    }

    // MARK: Packages

    private var packagesFolder: URL { folder.appendingPathComponent("packages") }
    private func packageFile(_ number: Int, _ ending: String) -> URL { packagesFolder.appendingPathComponent("\(number).\(ending)") }

    /// The number for the next package. Files count too, in case they came from another Mac.
    public func nextPackage(after last: Int) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: packagesFolder, includingPropertiesForKeys: nil)) ?? []
        return max(last, files.compactMap { Int($0.lastPathComponent.prefix { $0 != "." }) }.max() ?? 0) + 1
    }

    /// Keeps the exact bytes. A package never changes, so its number has to be free.
    public func save(_ package: SavedPackage) throws {
        try FileManager.default.createDirectory(at: packagesFolder, withIntermediateDirectories: true)
        try package.draft.json.write(to: packageFile(package.number, "json"), options: .withoutOverwriting)
        try write(package.draft.ids, to: packageFile(package.number, "ids.json"))
    }

    /// Newest first. Unreadable ones are left on disk and skipped.
    public func loadPackages() -> [SavedPackage] {
        let files = (try? FileManager.default.contentsOfDirectory(at: packagesFolder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file -> SavedPackage? in
            guard file.pathExtension == "json", let number = Int(file.deletingPathExtension().lastPathComponent),
                  let json = try? Data(contentsOf: file), let package = try? ScanPackage(json: json) else { return nil }
            // Without them it still opens. Only fixes can't be linked to suggestions.
            let ids = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: packageFile(number, "ids.json")))) ?? [:]
            return SavedPackage(number: number, draft: PackageDraft(package: package, json: json, ids: ids, replaced: []))
        }.sorted { $0.number > $1.number }
    }

    public func delete(package number: Int) throws {
        try FileManager.default.removeItem(at: packageFile(number, "json"))
        try? FileManager.default.removeItem(at: packageFile(number, "ids.json"))
    }

    // MARK: Scans

    private var scansFolder: URL { folder.appendingPathComponent("scans") }
    private func scanFile(_ id: UUID) -> URL { scansFolder.appendingPathComponent("\(id.uuidString).json") }

    public func save(_ scan: HomeScan) throws { try write(scan, to: scanFile(scan.id)) }

    /// Newest first. Unreadable ones are left on disk and skipped.
    public func loadScans() -> [HomeScan] { load(scansFolder).sorted { $0.started > $1.started } }

    public func delete(scan id: UUID) throws { try FileManager.default.removeItem(at: scanFile(id)) }

    // MARK: Analyses

    private var analysesFolder: URL { folder.appendingPathComponent("analyses") }
    private func analysisFile(_ id: UUID) -> URL { analysesFolder.appendingPathComponent("\(id.uuidString).json") }

    public func save(_ analysis: Analysis) throws { try write(analysis, to: analysisFile(analysis.id)) }

    /// Newest first. Unreadable ones are left on disk and skipped.
    public func loadAnalyses() -> [Analysis] { load(analysesFolder).sorted { $0.date > $1.date } }

    public func delete(analysis id: UUID) throws { try FileManager.default.removeItem(at: analysisFile(id)) }

    // MARK: Recordings

    /// Newest first. Unreadable recordings are left on disk and skipped.
    public func loadRecordings() -> [Recording] { load(recordingsFolder).sorted { ($0.start ?? .distantPast) > ($1.start ?? .distantPast) } }

    public func save(_ recording: Recording) throws { try write(recording, to: file(recording.id)) }

    public func delete(recording id: UUID) throws { try FileManager.default.removeItem(at: file(id)) }

    /// Every file that can be read, in no particular order.
    private func load<T: Decodable>(_ folder: URL) -> [T] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(T.self, from: Data(contentsOf: $0)) }
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
