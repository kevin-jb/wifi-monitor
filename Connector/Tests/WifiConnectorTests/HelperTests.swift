import Foundation
import WifiCore
import XCTest

/// Runs the built program like a desktop app does.
final class HelperTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_782_000_000)
    private var url: URL!
    private var folder: ConnectorFolder { ConnectorFolder(url) }

    override func setUp() { url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("connector") }
    override func tearDown() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    private func package(_ number: Int) throws -> SavedPackage {
        var input = DemoData.largeHome(now: now)
        input.number = number
        // More than one byte per character.
        input.data.rooms[0].name = "Küche – 台所"
        return SavedPackage(number: number, draft: try PackageBuilder.build(input))
    }

    private let list: [String: Any] = ["package": "package-2", "summary": "S", "fixes": [["title": "Move it", "change": "To the hall", "setting": "placement", "places": ["spot-1a"], "evidence": ["m-3"]]]]

    // MARK: Both versions of the protocol

    func testReading() throws {
        let one = try package(1), two = try package(2)
        try folder.share([one, two], maySave: false)
        try Data("secret".utf8).write(to: url.deletingLastPathComponent().appendingPathComponent("data.json"))
        for isNew in [false, true] {
            let app = try App(url, isNew: isNew)
            let tools = try app.tools()
            XCTAssertEqual(tools.keys.sorted(), ["list_scans", "open_measurement", "open_scan"])
            for tool in tools.values { XCTAssertEqual((tool["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool, true) }
            XCTAssertTrue(try app.call("list_scans").text.contains("package-2, made"))

            let opened = try app.call("open_scan", ["package": "package-2"])
            XCTAssertEqual(Data(opened.text.utf8), two.draft.json, "byte for byte")
            XCTAssertFalse(opened.isError)
            XCTAssertTrue(try app.call("open_measurement", ["package": "package-1", "id": "m-3"]).text.contains(#""id":"m-3""#))

            for name in ["package-3", "../data", "/etc/passwd", ""] {
                let refused = try app.call("open_scan", ["package": name])
                XCTAssertTrue(refused.isError && !refused.text.contains("secret"), refused.text)
            }
            XCTAssertTrue(try app.call("open_scan").isError)
            XCTAssertThrowsError(try app.call("save_fixes", list), "it isn't offered")
            XCTAssertEqual(try app.close(), 0)
        }
        XCTAssertEqual(Set(folder.lastRead.keys), [1, 2])
        XCTAssertTrue(["old-app", "new-app"].contains(folder.lastRead[1]?.app))
    }

    func testNothingIsShared() throws {
        let app = try App(url, isNew: true)
        XCTAssertTrue(try app.call("list_scans").text.contains("review a package"))
        XCTAssertEqual(try app.close(), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "it makes nothing")
    }

    /// Sharing can end while an app is open.
    func testStoppingCountsAtOnce() throws {
        try folder.share([try package(2)], maySave: false)
        let app = try App(url, isNew: true)
        XCTAssertFalse(try app.call("open_scan", ["package": "package-2"]).isError)
        try folder.share([], maySave: false)
        XCTAssertTrue(try app.call("open_scan", ["package": "package-2"]).isError)
        XCTAssertEqual(try app.close(), 0)
    }

    // MARK: Saving

    func testSaving() throws {
        let two = try package(2)
        for isNew in [false, true] {
            try folder.share([two], maySave: true)
            let app = try App(url, isNew: isNew), tool = try XCTUnwrap(app.tools()["save_fixes"]), hints = try XCTUnwrap(tool["annotations"] as? [String: Any])
            XCTAssertEqual([hints["readOnlyHint"] as? Bool, hints["destructiveHint"] as? Bool], [false, false])
            XCTAssertTrue(try app.call("save_fixes", list).text.hasPrefix("Saved 1 fix."))
            for name in ["package-1", "../data"] { XCTAssertTrue(try app.call("save_fixes", list.merging(["package": name]) { $1 }).isError) }
            XCTAssertTrue(try app.call("save_fixes", list.merging(["summary": String(repeating: "x", count: 250_000)]) { $1 }).isError)

            // Switched off while the app is open.
            try folder.share([two], maySave: false)
            XCTAssertTrue(try app.call("save_fixes", list).isError)
            XCTAssertEqual(try app.close(), 0)

            var taken: [Analysis] = []
            XCTAssertEqual(folder.takeReplies { taken.append($0) }, 0)
            XCTAssertEqual(taken.map(\.package), [2])
            XCTAssertEqual(taken.first?.fixes.map(\.advice.title), ["Move it"])
            XCTAssertEqual(taken.first?.fixes.first?.advice.evidence, ["m-3"])
        }
        XCTAssertEqual(try Data(contentsOf: url.appendingPathComponent("package-2.json")), two.draft.json)
    }

    /// The helper offers these words, and the app has to know each of them.
    func testTheAppKnowsEveryWord() throws {
        try folder.share([try package(2)], maySave: true)
        let app = try App(url, isNew: true)
        let fields = try XCTUnwrap(((app.tools()["save_fixes"]?["inputSchema"] as? [String: Any])?["properties"]) as? [String: Any])
        func words(_ list: String, _ field: String) throws -> [String] {
            let item = ((fields[list] as? [String: Any])?["items"] as? [String: Any])?["properties"] as? [String: Any]
            return try XCTUnwrap((item?[field] as? [String: Any])?["enum"] as? [String])
        }
        func read(_ json: String) throws -> AgentReply { try AgentReply.read(json).get() }
        let settings = try words("fixes", "setting").map { try read(#"{"fixes":[{"title":"T","setting":"\#($0)"}]}"#).fixes[0].setting }
        XCTAssertEqual(Set(settings.map { "\($0)" }).count, 12)
        let efforts = try words("fixes", "effort").map { try read(#"{"fixes":[{"title":"T","effort":"\#($0)"}]}"#).fixes[0].effort }
        XCTAssertEqual(Set(efforts.map { "\($0)" }).count, 3)
        XCTAssertFalse(efforts.contains { $0 == nil })
        let tests = try words("tests", "test").map { try read(#"{"fixes":[],"tests":[{"test":"\#($0)"}]}"#).tests[0].test }
        XCTAssertFalse(tests.contains { $0 == nil })
        XCTAssertEqual(try app.close(), 0)
    }
}

/// A made-up desktop app.
private final class App {
    struct NotOffered: Error { var message: String }

    private let process = Process(), input = Pipe(), output = Pipe(), isNew: Bool
    private var number = 0
    private var rest = Data()

    init(_ folder: URL, isNew: Bool) throws {
        self.isNew = isNew
        // Next to the tests.
        let tests = Bundle.allBundles.first { $0.bundlePath.hasSuffix(".xctest") }?.bundleURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        process.executableURL = tests.deletingLastPathComponent().appendingPathComponent("WifiConnector")
        process.arguments = [folder.path]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        // A test that waits for an answer that never comes should fail instead of hang.
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) { [process] in if process.isRunning { process.terminate() } }
        guard !isNew else { return }
        _ = try ask("initialize", ["protocolVersion": "2025-06-18", "capabilities": [:] as [String: Any], "clientInfo": ["name": "old-app", "version": "1"]])
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
    }

    func tools() throws -> [String: [String: Any]] {
        let tools = try ask("tools/list")["tools"] as? [[String: Any]] ?? []
        return Dictionary(uniqueKeysWithValues: tools.map { ($0["name"] as? String ?? "", $0) })
    }

    func call(_ tool: String, _ arguments: [String: Any] = [:]) throws -> (text: String, isError: Bool) {
        let result = try ask("tools/call", ["name": tool, "arguments": arguments])
        return ((result["content"] as? [[String: Any]])?.first?["text"] as? String ?? "", result["isError"] as? Bool ?? false)
    }

    /// Like an app that quits. Returns how the helper ended.
    func close() throws -> Int32 {
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func ask(_ method: String, _ given: [String: Any] = [:]) throws -> [String: Any] {
        number += 1
        var fields = given
        // Today's version has no opening exchange. Each request says who is asking.
        if isNew {
            fields["_meta"] = ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [:] as [String: Any],
                               "io.modelcontextprotocol/clientInfo": ["name": "new-app", "version": "1"]] as [String: Any]
        }
        try send(["jsonrpc": "2.0", "id": number, "method": method, "params": fields])
        let answer = try JSONSerialization.jsonObject(with: line()) as? [String: Any] ?? [:]
        guard let result = answer["result"] as? [String: Any] else { throw NotOffered(message: "\(answer)") }
        return result
    }

    private func send(_ message: [String: Any]) throws {
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    }

    private func line() throws -> Data {
        while true {
            if let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                defer { rest = Data(rest[rest.index(after: end)...]) }
                return Data(rest[..<end])
            }
            let more = output.fileHandleForReading.availableData
            guard !more.isEmpty else { throw NotOffered(message: "The helper stopped") }
            rest += more
        }
    }
}
