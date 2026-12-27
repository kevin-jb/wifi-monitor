import Foundation

/// What the desktop apps of Anthropic and OpenAI may read and save. Off until you change it.
public struct ConnectorSettings: Codable, Equatable, Sendable {
    public var isOn = false
    /// Numbers of the packages to share. Nil shares every one you reviewed.
    public var chosen: Set<Int>?
    /// Whether an AI may save its fix list.
    public var maySave = false

    public init() {}

    public var allowsSaving: Bool { isOn && maySave }
    public func shared(_ packages: [SavedPackage]) -> [SavedPackage] {
        isOn ? packages.filter { chosen?.contains($0.number) ?? true } : []
    }
}

/// The only folder that the helper for desktop AI apps uses. The app puts copies of shared
/// packages in it, and the helper adds the lists that an AI saves. Both can run at once.
public struct ConnectorFolder: Sendable {
    /// What the AI gets to read.
    public enum Answer: Equatable, Sendable { case text(String), refused(String) }

    public struct Reading: Codable, Equatable, Sendable {
        public var date: Date
        /// How the AI app calls itself.
        public var app: String
        public var source: Analysis.Source { ConnectorFolder.source(app) }

        public init(date: Date, app: String) {
            self.date = date
            self.app = app
        }
    }

    static let waitingLimit = 20
    static let sizeLimit = 200_000

    private let url: URL

    public init(_ url: URL) { self.url = url }

    /// Where the app keeps it.
    public static var standard: ConnectorFolder { ConnectorFolder(Store.standardFolder.appendingPathComponent("connector")) }

    private var permission: URL { url.appendingPathComponent("may-save") }
    private var readings: URL { url.appendingPathComponent("last-read.json") }
    private var replies: URL { url.appendingPathComponent("replies") }
    private func file(_ package: String) -> URL { url.appendingPathComponent(package + ".json") }

    /// Newest first. Everything the helper opens is one of these names, so that no text from
    /// an AI ever becomes part of a path.
    public var packages: [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.compactMap { name in name.hasPrefix("package-") && name.hasSuffix(".json") ? Int(name.dropFirst(8).dropLast(5)) : nil }
            .sorted(by: >).map { "package-\($0)" }.filter { FileManager.default.fileExists(atPath: file($0).path) }
    }

    // MARK: For the app

    /// Makes the folder hold exactly these. What has to go goes first.
    public func share(_ shared: [SavedPackage], maySave: Bool) throws {
        let files = FileManager.default, wanted = Set(shared.map { "package-\($0.number)" })
        if !maySave, files.fileExists(atPath: permission.path) { try files.removeItem(at: permission) }
        for package in packages where !wanted.contains(package) { try files.removeItem(at: file(package)) }
        guard !shared.isEmpty || maySave else { return }
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        for package in shared {
            let copy = file("package-\(package.number)")
            if (try? Data(contentsOf: copy)) != package.draft.json { try package.draft.json.write(to: copy, options: .atomic) }
        }
        if maySave, !files.fileExists(atPath: permission.path) { try Data().write(to: permission) }
    }

    /// Hands over each list an AI saved, oldest first, and removes it once `keep` is done with
    /// it. One of the `known` replies is only removed, because you may have marked its fixes
    /// since. Returns how many can't be read. Those stay.
    public func takeReplies(known: Set<UUID> = [], _ keep: (Analysis) throws -> Void) -> Int {
        var taken: [(file: URL, analysis: Analysis)] = [], damaged = 0
        for file in waiting {
            guard let data = try? Data(contentsOf: file), let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), let list = try? JSONDecoder().decode(SavedList.self, from: data) else {
                // The app may have taken it over in the meantime.
                if FileManager.default.fileExists(atPath: file.path) { damaged += 1 }
                continue
            }
            // Through the same reader as a pasted reply.
            var analysis = Analysis(text: list.text, source: Self.source(list.from), date: list.date)
            // The same one if it has to be taken over again.
            analysis.id = id
            analysis.isNew = true
            taken.append((file, analysis))
        }
        for (file, analysis) in taken.sorted(by: { $0.analysis.date < $1.analysis.date }) {
            do {
                if !known.contains(analysis.id) { try keep(analysis) }
                try FileManager.default.removeItem(at: file)
            } catch {}
        }
        return damaged
    }

    /// By package. Empty if nothing was read yet.
    public var lastRead: [Int: Reading] {
        guard let data = try? Data(contentsOf: readings), let known = try? JSONDecoder().decode([String: Reading].self, from: data) else { return [:] }
        return Dictionary(known.compactMap { name, reading in Int(name.dropFirst(8)).map { ($0, reading) } }) { first, _ in first }
    }

    fileprivate static func source(_ app: String) -> Analysis.Source {
        let app = app.lowercased()
        if app.contains("claude") || app.contains("anthropic") { return .claude }
        return ["chatgpt", "openai", "codex"].contains(where: app.contains) ? .chatGPT : .other
    }

    // MARK: For the helper

    /// Asked each time, so that switching it off in the app counts at once.
    public var maySave: Bool { FileManager.default.fileExists(atPath: permission.path) }

    /// What there is to open.
    public func list() -> Answer {
        let lines = packages.map { name in
            let package = (try? JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file(name)))) ?? .null
            let kinds = package["contains"].array.compactMap(\.string).joined(separator: ", ")
            return "\(name), made \(package["made_at"].string?.replacingOccurrences(of: "T", with: " ") ?? "at an unknown time"), with: \(kinds.isEmpty ? "unknown" : kinds)"
        }
        guard !lines.isEmpty else {
            return .text("""
            WiFi Monitor shares no package at the moment. The owner can change that on this Mac: open WiFi Monitor, \
            go to AI Analysis, review a package and keep it. Then switch on sharing under Desktop Apps on the same page.
            """)
        }
        return .text((["Packages the owner shares, newest first. Open one with open_scan."] + lines).joined(separator: "\n"))
    }

    /// The same bytes that the owner reviewed.
    public func open(_ package: String, by app: String, now: Date = Date()) -> Answer {
        guard let data = data(of: package) else { return unknown(package) }
        note(package, readBy: app, now: now)
        return .text(String(decoding: data, as: UTF8.self))
    }

    /// One record, for apps that cut long answers.
    public func record(_ id: String, of package: String, by app: String, now: Date = Date()) -> Answer {
        guard let data = data(of: package) else { return unknown(package) }
        let records = PackageRecords(json: data), encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        note(package, readBy: app, now: now)
        guard let record = records[id], let json = try? encoder.encode(JSONValue.object(record)) else {
            return .refused("\(package) has no record with that ID. It has: \(records.ids.joined(separator: ", ")).")
        }
        return .text(String(decoding: json, as: UTF8.self))
    }

    /// Puts a list where the app finds it. It can't change or replace anything.
    public func save(_ json: Data, for package: String, from app: String, now: Date = Date()) -> Answer {
        guard maySave else { return .refused("The owner hasn't allowed saving in WiFi Monitor. Ask them to paste your reply there instead.") }
        guard packages.contains(package) else { return unknown(package) }
        guard json.count <= Self.sizeLimit else { return .refused("That's more than 200 KB. Save fewer fixes, or say less about each.") }
        guard case .object(var fields)? = try? JSONDecoder().decode(JSONValue.self, from: json), let reply = AgentReply(.object(fields)), !reply.fixes.isEmpty else {
            return .refused("There are no fixes in it that WiFi Monitor can read. Each needs at least a title and what to change.")
        }
        guard waiting.count < Self.waitingLimit else { return .refused("\(Self.waitingLimit) lists are waiting already. Ask the owner to open WiFi Monitor, which takes them over.") }
        fields["package"] = .string(package)
        do {
            try FileManager.default.createDirectory(at: replies, withIntermediateDirectories: true)
            let list = SavedList(from: String(app.prefix(100)), date: now, reply: .object(fields))
            try JSONEncoder().encode(list).write(to: replies.appendingPathComponent(UUID().uuidString + ".json"), options: .atomic)
        } catch { return .refused("The list couldn't be saved on this Mac. Ask the owner to paste your reply into WiFi Monitor instead.") }
        return .text("Saved \(Diagnosis.count(reply.fixes.count, "fix", "fixes")). WiFi Monitor shows them under Suggestions. No setting was changed.")
    }

    private var waiting: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: replies, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
    }

    private func data(of package: String) -> Data? { packages.contains(package) ? try? Data(contentsOf: file(package)) : nil }

    private func unknown(_ package: String) -> Answer {
        .refused("No shared package is called \(package.isEmpty ? "that" : String(package.prefix(60))). list_scans says which ones are.")
    }

    private func note(_ package: String, readBy app: String, now: Date) {
        var known = (try? JSONDecoder().decode([String: Reading].self, from: Data(contentsOf: readings))) ?? [:]
        known[package] = Reading(date: now, app: String(app.prefix(100)))
        // Not worth failing for.
        try? JSONEncoder().encode(known).write(to: readings, options: .atomic)
    }
}

/// A file in `replies`.
private struct SavedList: Codable {
    var from: String
    var date: Date
    var reply: JSONValue

    /// As if it had been pasted.
    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(reply)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
