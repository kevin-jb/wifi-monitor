import XCTest
@testable import WifiCore

final class ConnectorFolderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_782_000_000)
    private var url: URL!
    private var folder: ConnectorFolder { ConnectorFolder(url) }
    private var files: [String] { ((try? FileManager.default.subpathsOfDirectory(atPath: url.path)) ?? []).sorted() }
    private let list = #"{"package":"package-1","summary":"S","fixes":[{"title":"Move it","places":["spot-2b"],"evidence":["m-3"],"confidence":"high"}]}"#

    override func setUp() { url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("connector") }
    override func tearDown() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    private func package(_ number: Int) throws -> SavedPackage {
        var input = DemoData.input(now: now)
        input.number = number
        return SavedPackage(number: number, draft: try PackageBuilder.build(input))
    }

    private func save(_ text: String? = nil, package: String = "package-1", from app: String = "claude-ai") -> ConnectorFolder.Answer {
        folder.save(Data((text ?? list).utf8), for: package, from: app, now: now)
    }

    // MARK: Sharing

    func testOnlyWhatIsSharedIsThereByteForByte() throws {
        let one = try package(1), two = try package(2), ten = try package(10)
        try folder.share([one, two, ten], maySave: false)
        XCTAssertEqual(folder.packages, ["package-10", "package-2", "package-1"], "newest first")
        XCTAssertEqual(folder.open("package-2", by: "x", now: now), .text(String(decoding: two.draft.json, as: UTF8.self)))
        try folder.share([two], maySave: false)
        XCTAssertEqual(folder.packages, ["package-2"])
        XCTAssertEqual(folder.open("package-1", by: "x", now: now), .refused("No shared package is called package-1. list_scans says which ones are."))
        try folder.share([], maySave: false)
        XCTAssertEqual(files, ["last-read.json"])
    }

    func testNothingIsMadeWhileItsOff() throws {
        try folder.share([], maySave: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(folder.packages, [])
        XCTAssertFalse(folder.maySave)
        guard case .text(let text) = folder.list() else { return XCTFail() }
        XCTAssertTrue(text.contains("AI Analysis"), text)
    }

    func testNamesNeverLeadOutOfTheFolder() throws {
        try folder.share([try package(1)], maySave: true)
        try Data("secret".utf8).write(to: url.deletingLastPathComponent().appendingPathComponent("data.json"))
        try Data("{}".utf8).write(to: url.appendingPathComponent("package-x.json"))
        for name in ["../data", "../data.json", "/etc/passwd", "last-read", "package-x", "package-1.json", "package-1/../../data", "", "."] {
            guard case .refused = folder.open(name, by: "x", now: now) else { return XCTFail(name) }
            guard case .refused = folder.record("m-1", of: name, by: "x", now: now) else { return XCTFail(name) }
            guard case .refused = save(package: name) else { return XCTFail(name) }
        }
        XCTAssertEqual(folder.packages, ["package-1"])
        XCTAssertFalse(files.contains { $0.hasPrefix("replies/") })
    }

    func testTheListSaysWhatIsInAPackage() throws {
        try folder.share([try package(1), try package(2)], maySave: false)
        guard case .text(let text) = folder.list() else { return XCTFail() }
        let lines = text.split(separator: "\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[1].hasPrefix("package-2, made 20") && lines[1].contains("measurements") && lines[2].hasPrefix("package-1, "), text)
    }

    func testOneRecord() throws {
        try folder.share([try package(1)], maySave: false)
        guard case .text(let text) = folder.record("m-3", of: "package-1", by: "x", now: now) else { return XCTFail() }
        let record = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        XCTAssertEqual([record["id"].string, record["spot"].string], ["m-3", "spot-2a"])
        XCTAssertEqual(record, .object(PackageRecords(json: try package(1).draft.json)["m-3"]!))
        guard case .refused(let help) = folder.record("m-99", of: "package-1", by: "x", now: now) else { return XCTFail() }
        XCTAssertTrue(help.contains("m-1, m-2, m-3") && help.contains("ap-1"), help)
    }

    func testWhenItWasLastRead() throws {
        try folder.share([try package(1), try package(2)], maySave: false)
        XCTAssertEqual(folder.lastRead, [:])
        _ = folder.open("package-1", by: "claude-ai", now: now)
        _ = folder.open("package-9", by: "claude-ai", now: now)
        _ = folder.record("m-1", of: "package-2", by: "codex", now: now.addingTimeInterval(60))
        XCTAssertEqual(folder.lastRead, [1: .init(date: now, app: "claude-ai"), 2: .init(date: now.addingTimeInterval(60), app: "codex")])
        try Data("{".utf8).write(to: url.appendingPathComponent("last-read.json"))
        XCTAssertEqual(folder.lastRead, [:])
    }

    // MARK: Saving

    func testSavingNeedsPermissionEachTime() throws {
        let one = try package(1)
        try folder.share([one], maySave: false)
        XCTAssertEqual(save(), .refused("The owner hasn't allowed saving in WiFi Monitor. Ask them to paste your reply there instead."))
        try folder.share([one], maySave: true)
        guard case .text = save() else { return XCTFail() }
        try folder.share([one], maySave: false)
        guard case .refused = save() else { return XCTFail() }
        XCTAssertEqual(files.filter { $0.hasPrefix("replies/") }.count, 1)
    }

    func testWhatIsRefused() throws {
        try folder.share([try package(1)], maySave: true)
        for (text, reason) in [(#"{"fixes":[]}"#, "no fixes"), (#"{"fixes":[{"title":"\#(String(repeating: "x", count: 200_000))"}]}"#, "200 KB"), ("[", "no fixes")] {
            guard case .refused(let message) = save(text) else { return XCTFail(reason) }
            XCTAssertTrue(message.contains(reason), message)
        }
        for _ in 0..<20 { guard case .text = save() else { return XCTFail() } }
        guard case .refused(let message) = save() else { return XCTFail() }
        XCTAssertTrue(message.contains("20 lists"), message)
        XCTAssertEqual(files.filter { $0.hasPrefix("replies/") && $0.hasSuffix(".json") }.count, 20)
    }

    func testASavedListIsReadLikeAPastedOne() throws {
        try folder.share([try package(1)], maySave: true)
        // The package it was saved for counts, whatever the list says.
        _ = save(list.replacingOccurrences(of: "package-1", with: "package-7"), from: "Claude Desktop")
        var taken: [Analysis] = []
        XCTAssertEqual(folder.takeReplies { taken.append($0) }, 0)
        let pasted = Analysis(text: "Here it is:\n```json\n\(list)\n```", source: .claude, date: now), saved = try XCTUnwrap(taken.first)
        XCTAssertEqual([saved.package, pasted.package], [1, 1])
        XCTAssertEqual(saved.fixes.map(\.advice), pasted.fixes.map(\.advice))
        XCTAssertEqual([saved.summary, "\(saved.source)", "\(saved.date)"], ["S", "\(Analysis.Source.claude)", "\(now)"])
        XCTAssertNil(saved.note)
        XCTAssertEqual([saved.isNew, pasted.isNew], [true, nil])
        XCTAssertEqual(files.filter { $0.hasPrefix("replies/") }, [], "taken over")
        for (app, source) in [("codex-cli", Analysis.Source.chatGPT), ("ChatGPT", .chatGPT), ("Something", .other)] {
            _ = save(from: app)
            _ = folder.takeReplies { XCTAssertEqual($0.source, source, app) }
        }
    }

    func testStoppingLosesNoWaitingList() throws {
        struct Full: Error {}
        try folder.share([try package(1)], maySave: true)
        _ = save()
        try Data("{".utf8).write(to: url.appendingPathComponent("replies/broken.json"))
        try folder.share([], maySave: false)
        // One that couldn't be saved in the app stays, and is the same one next time.
        var ids: [UUID] = []
        XCTAssertEqual(folder.takeReplies { ids.append($0.id); throw Full() }, 1)
        XCTAssertEqual(folder.takeReplies { ids.append($0.id) }, 1)
        XCTAssertEqual([ids.count, Set(ids).count], [2, 1])
        XCTAssertEqual(files, ["replies", "replies/broken.json"], "a damaged one is kept")
    }

    // MARK: Settings

    func testOneThatIsAlreadyThereIsOnlyRemoved() throws {
        try folder.share([try package(1)], maySave: true)
        _ = save()
        struct Quit: Error {}
        var ids: Set<UUID> = []
        // As if the app had quit right after saving it.
        _ = folder.takeReplies { ids.insert($0.id); throw Quit() }
        XCTAssertEqual(ids.count, 1)
        XCTAssertEqual(folder.takeReplies(known: ids) { _ in XCTFail("You may have marked its fixes since.") }, 0)
        XCTAssertEqual(files.filter { $0.hasPrefix("replies/") }, [])
    }

    func testWhatTheSettingsShare() throws {
        let packages = try [3, 2, 1].map(package)
        var settings = ConnectorSettings()
        XCTAssertEqual(settings.shared(packages).map(\.number), [])
        XCTAssertFalse(settings.allowsSaving)
        settings.isOn = true
        XCTAssertEqual(settings.shared(packages).map(\.number), [3, 2, 1])
        settings.chosen = [1, 7]
        settings.maySave = true
        XCTAssertEqual(settings.shared(packages).map(\.number), [1])
        XCTAssertTrue(settings.allowsSaving)
        settings.isOn = false
        XCTAssertEqual([settings.shared(packages).isEmpty, settings.allowsSaving], [true, false])

        var file = HomeFile()
        XCTAssertEqual(file.connector, ConnectorSettings())
        file.connector = settings
        XCTAssertEqual(try JSONDecoder().decode(HomeFile.self, from: JSONEncoder().encode(file)), file)
    }
}
