import XCTest
@testable import WifiCore

final class AgentReplyTests: XCTestCase {
    /// As copied with the copy button of a chat, which keeps the Markdown.
    private let full = """
    **package-7**

    **Summary:** The office Mac holds on to the living room, and the garage has no coverage {see below}.

    1. **Move the office access point closer** (m-3, ap-2)…

    ```json
    {
      "package": "package-7",
      "summary": "Two causes explain all of it.",
      "causes": [{"text": "The Mac stays on ap-1.", "evidence": ["m-3", "finding-1"], "confidence": "high"}],
      "fixes": [
        {"title": "Lower the 2.4 GHz power", "change": "Set it to Low on the hallway access point.", "setting": "power", "access_point": "ap-1",
         "places": ["spot-3a"], "why": "Its signal {on 2.4 GHz} reaches too far, a \\"sticky\\" client.", "evidence": ["m-3", "finding-1"], "confidence": "high",
         "effort": "minutes", "cost": "free", "check": "Measure the office again.", "risk": "", "undo": ""},
        {"title": "Turn on minimum RSSI", "change": "-75 dBm on 5 GHz.", "setting": "minimum_rssi", "access_point": "ap-1", "places": [],
         "why": "", "evidence": ["m-3"], "confidence": "medium", "effort": "minutes", "cost": "", "check": "", "risk": "none", "undo": ""}
      ],
      "tests": [{"test": "walk", "place": "room-3", "why": "To see it switch."}]
    }
    ```

    Tell me if you want details.
    """

    private func read(_ text: String) throws -> AgentReply { try AgentReply.read(text).get() }
    private func problem(_ text: String) -> AgentReply.Unreadable? {
        if case .failure(let problem) = AgentReply.read(text) { problem } else { nil }
    }

    func testAWholeReply() throws {
        let reply = try read(full)
        XCTAssertEqual(reply.package, 7)
        XCTAssertEqual(reply.summary, "Two causes explain all of it.")
        XCTAssertEqual(reply.causes, [.init(text: "The Mac stays on ap-1.", evidence: ["m-3", "finding-1"], confidence: .high)])
        XCTAssertEqual(reply.fixes.map(\.title), ["Lower the 2.4 GHz power", "Turn on minimum RSSI"])
        let fix = reply.fixes[0]
        XCTAssertEqual(fix.why, "Its signal {on 2.4 GHz} reaches too far, a \"sticky\" client.")
        XCTAssertEqual(fix.setting, .power)
        XCTAssertEqual(fix.effort, .minutes)
        XCTAssertEqual(fix.ids, ["m-3", "finding-1", "ap-1", "spot-3a"])
        XCTAssertEqual(reply.tests, [.init(test: .walk, place: "room-3", why: "To see it switch.")])
    }

    /// Chats don't follow the instructions to the letter.
    func testALooserReply() throws {
        let reply = try read("""
        Here you go:
        json
        {“package”: 7, “fixes”: [
          {“Title”: “Swap channels”, “accessPoint”: “AP-2”, “places”: “spot-2a, room-3 and spot-2a”, “evidence”: [“M-4 (kitchen)”, “the walk”, 3], “confidence”: “High (90%)”,
           “effort”: “Half an hour”, “cost”: 20, “setting”: “Fast Roaming (802.11r)”, “risk”: “N/A”,},
          {“title”: “”, “change”: “ ”},
          “Buy a new router”,
        ], “tests”: [{“test”: “Drop Monitor”, “why”: “evenings”}, {“test”: “ask your provider”, “place”: “room-1”}]}
        """)
        XCTAssertEqual(reply.package, 7)
        XCTAssertEqual(reply.fixes.count, 2)
        let fix = reply.fixes[0]
        XCTAssertEqual([fix.title, fix.cost, fix.risk], ["Swap channels", "20", ""])
        XCTAssertEqual(fix.accessPoint, "ap-2")
        XCTAssertEqual(fix.places, ["spot-2a", "room-3"])
        XCTAssertEqual(fix.evidence, ["m-4", "the walk", "3"])
        XCTAssertEqual(fix.confidence, .high)
        XCTAssertEqual(fix.effort, .hour)
        XCTAssertEqual(fix.setting, .fastRoaming)
        XCTAssertEqual(reply.fixes[1].title, "Buy a new router")
        XCTAssertEqual(reply.tests, [.init(test: .drops, place: nil, why: "evenings"), .init(test: nil, place: "room-1", why: "ask your provider")])
    }

    func testEveryIDOfAPackageCanBeCited() throws {
        let draft = try PackageBuilder.build(DemoData.input(now: Date(timeIntervalSince1970: 1_782_000_000)))
        XCTAssertNotNil(draft.package.walk.value?.problems.first)
        let ids = draft.ids.keys.sorted() + ["walk-problem-1", "visit-2"]
        let cited = "see " + ids.joined(separator: ", ") + " (in the package)."
        XCTAssertEqual(try read(#"{"fixes": [{"title": "All", "evidence": ["\#(cited)"]}]}"#).fixes[0].evidence, ids)
        XCTAssertEqual(PackageRecords(json: draft.json).unknown(in: ids), [])
    }

    func testTheLastListCounts() throws {
        XCTAssertEqual(try read("""
        First try: {"package": "package-1", "fixes": [{"title": "Old"}]}
        Corrected: {"package": "package-2", "fixes": [{"title": "New"}]}
        Settings: {"channel": 11}
        """).fixes.map(\.title), ["New"])
    }

    // MARK: What can't be read

    func testAReplyWithoutAList() {
        XCTAssertEqual(problem("Move the access point closer to the office."), .noList)
        XCTAssertEqual(problem("Use {curly braces} sparingly."), .noList)
        XCTAssertEqual(problem(" \n "), .noList)
        XCTAssertEqual(problem(#"{"fixes": []}"#), .noList)
    }

    func testAReplyCutInHalf() {
        for length in [0.5, 0.7, 0.9] { XCTAssertEqual(problem(String(full.prefix(Int(Double(full.count) * length)))), .cutOff, "\(length)") }
    }

    /// Each open brace is searched to the end of the text, so their number has to be limited.
    func testManyOpenBracesDontTakeForever() {
        let started = Date()
        XCTAssertEqual(problem(String(repeating: "{ ", count: 20_000)), .noList)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testADamagedList() { XCTAssertEqual(problem(#"{"package": "package-7", "fixes": [{"title" "x"}]}"#), .damaged) }

    func testThePackageInsteadOfTheReply() throws {
        let draft = try PackageBuilder.build(DemoData.input(now: Date(timeIntervalSince1970: 1_782_000_000)))
        XCTAssertEqual(problem(PackageExport.markdown(draft)), .isPackage)
        XCTAssertEqual(problem(String(decoding: draft.json, as: UTF8.self)), .isPackage)
        // Copying the whole chat brings both.
        XCTAssertEqual(try read(PackageExport.markdown(draft) + "\n\n" + full).fixes.count, 2)
    }

    // MARK: Checks

    func testUnknownIDs() throws {
        let records = PackageRecords(json: try PackageBuilder.build(DemoData.input(now: Date(timeIntervalSince1970: 1_782_000_000))).json)
        for id in ["m-1", "ap-1", "room-1", "spot-2b", "finding-1", "unifi-1", "problem-1", "walk-1"] { XCTAssertNotNil(records[id], id) }
        XCTAssertEqual(records.unknown(in: ["m-1", "m-99", "spot-2b", "the walk"]), ["m-99", "the walk"])
        XCTAssertEqual(records["room-1"]?["name"], .string("Living room"))
        // The package's own name isn't a record, but nobody would call it wrong.
        XCTAssertEqual(records.unknown(in: ["package-1"]), [])
        XCTAssertEqual(PackageRecords(json: Data("?".utf8)).unknown(in: ["m-1"]), ["m-1"])
    }

    func testOurOwnWarnings() throws {
        let fixes = try read(full).fixes
        XCTAssertNil(fixes[0].warning)
        let own = try XCTUnwrap(fixes[1].warning)
        XCTAssertTrue(own.isFromApp)
        XCTAssertTrue(own.risk.contains("Minimum RSSI"))
        XCTAssertFalse(own.undo.isEmpty)

        func warning(_ setting: String, _ title: String = "Change it", risk: String = "", undo: String = "") throws -> AgentReply.Warning? {
            try read(#"{"fixes": [{"title": "\#(title)", "setting": "\#(setting)", "risk": "\#(risk)", "undo": "\#(undo)"}]}"#).fixes[0].warning
        }
        for setting in ["minimum_rssi", "fast_roaming", "security", "band_off"] { XCTAssertEqual(try warning(setting)?.isFromApp, true, setting) }
        for setting in ["channel", "placement", "other"] { XCTAssertNil(try warning(setting), setting) }
        // The AI's own comes first, and only what's missing is added.
        let given = try XCTUnwrap(warning("security", risk: "Old printers stop working"))
        XCTAssertEqual([given.risk, given.isFromApp ? "app" : "AI"], ["Old printers stop working", "AI"])
        XCTAssertFalse(given.undo.isEmpty)
        XCTAssertEqual(try warning("channel", risk: "Short interruption")?.undo, "")
        // Under the wrong name.
        for title in ["Set a Minimum RSSI of -75 dBm", "Enable 802.11r", "Switch to WPA3"] { XCTAssertEqual(try warning("other", title)?.isFromApp, true, title) }
    }

    func testVeryLongTextsAreShortened() throws {
        let long = String(repeating: "a", count: 50_000)
        let reply = try read(#"{"summary": "\#(long)", "fixes": [\#(Array(repeating: #"{"title": "\#(long.prefix(3_000))"}"#, count: 60).joined(separator: ","))]}"#)
        XCTAssertLessThan(reply.summary.count, 5_000)
        XCTAssertEqual(reply.fixes.count, 30)
        XCTAssertLessThan(reply.fixes[0].title.count, 500)
    }

    func testTheInstructionsNameEveryField() {
        for name in ["package", "summary", "causes", "fixes", "tests", "title", "change", "setting", "access_point", "places", "why", "evidence", "confidence", "effort", "cost", "check", "risk", "undo", "test", "place"] {
            XCTAssertTrue(AgentInstructions.text.contains("\"\(name)\":"), name)
        }
        for setting in AgentReply.Setting.allCases { XCTAssertTrue(AgentInstructions.text.contains(setting.rawValue), setting.rawValue) }
        for test in AgentReply.Test.allCases { XCTAssertTrue(AgentInstructions.text.contains(test.rawValue), test.rawValue) }
        // Only a real answer may look like one.
        XCTAssertEqual(problem(AgentInstructions.text), .isPackage)
    }

    // MARK: Files

    func testKeepingAnAnalysis() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), store = Store(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date(timeIntervalSince1970: 1_782_000_000)
        let read = Analysis(text: full, source: .claude, date: now)
        XCTAssertEqual([read.package, read.fixes.count, read.note.map { _ in 0 }], [7, 2, nil])
        XCTAssertEqual(read.fixes.map(\.state), [.open, .open])
        let note = Analysis(text: "Just move it.", source: .chatGPT, date: now.addingTimeInterval(60))
        XCTAssertEqual(note.note, .noList)
        XCTAssertEqual(note.text, "Just move it.")
        XCTAssertNil(note.package)
        try store.save(read)
        try store.save(note)
        try Data("{".utf8).write(to: folder.appendingPathComponent("analyses/\(UUID().uuidString).json"))
        XCTAssertEqual(store.loadAnalyses(), [note, read])
        try store.delete(analysis: note.id)
        XCTAssertEqual(store.loadAnalyses(), [read])
    }
}
