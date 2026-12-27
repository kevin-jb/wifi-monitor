import XCTest
@testable import WifiCore

final class PackageExportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_782_000_000)

    private func ids(in text: String) -> Set<String> {
        let pattern = try! NSRegularExpression(pattern: "\\b(?:room|spot|m|ap|unifi|walk|walk-problem|visit|drops|drop|finding|fix|problem)-\\d+[a-z]*\\b")
        return Set(pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { String(text[Range($0.range, in: text)!]) })
    }

    func testTheTextHoldsThePackageUnchanged() throws {
        let draft = try PackageBuilder.build(DemoData.input(now: now)), text = PackageExport.markdown(draft)
        let lines = text.components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex(of: "```json"))
        XCTAssertEqual(lines[start + 1], String(decoding: draft.json, as: UTF8.self))
        XCTAssertEqual(lines[start + 2], "```")
        XCTAssertTrue(text.hasPrefix(AgentInstructions.text))
        XCTAssertEqual(draft.package.instructions, AgentInstructions.text)
    }

    func testEveryIDInTheTablesIsInThePackage() throws {
        for input in [DemoData.input(now: now), DemoData.largeHome(now: now)] {
            let draft = try PackageBuilder.build(input)
            let tables = PackageExport.tables(draft.package), json = String(decoding: draft.json, as: UTF8.self)
            let used = ids(in: tables)
            XCTAssertGreaterThan(used.count, 20)
            for id in used { XCTAssertTrue(json.contains("\"\(id)\""), id) }
            for m in draft.package.measurements { XCTAssertTrue(used.contains(m.id)) }
        }
    }

    func testNamesCannotBreakOut() throws {
        let nasty = "A | B\n\n# New | `x` ```\n```json\n[link](http://example.com) **bold** <b> \\"
        var input = DemoData.input(now: now)
        input.data.rooms[0].name = nasty
        input.data.rooms[1].spots[0].name = nasty
        input.home.problems = [.init(text: nasty, when: nasty)]
        input.home.mustStay = nasty
        input.unifi[0].accessPoints[0].name = nasty
        input.directory = APDirectory(snapshot: input.unifi[0])
        let plain = PackageExport.markdown(try PackageBuilder.build(DemoData.input(now: now))), text = PackageExport.markdown(try PackageBuilder.build(input))
        func count(_ text: String, _ test: (Substring) -> Bool) -> Int { text.split(separator: "\n").filter(test).count }
        XCTAssertEqual(count(text) { $0.hasPrefix("#") }, count(plain) { $0.hasPrefix("#") })
        XCTAssertEqual(count(text) { $0.hasPrefix("```") }, 2)
        // Every row of a table keeps its number of columns.
        var columns: Int?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).prefix(while: { $0 != "```json" }) {
            guard line.hasPrefix("|") else { columns = nil; continue }
            let bars = line.replacingOccurrences(of: "\\\\", with: "").replacingOccurrences(of: "\\|", with: "").filter { $0 == "|" }.count
            XCTAssertEqual(bars, columns ?? bars, String(line))
            columns = bars
            XCTAssertNil(line.range(of: #"(?<!\\)[\[\]`*<>]"#, options: .regularExpression), String(line))
        }
    }

    func testAnEmptyPackageStillReads() throws {
        let empty = PackageInput(data: SavedData(), recordings: [], unifi: [], directory: APDirectory(), home: HomeProfile(), number: 1, date: now)
        let text = PackageExport.tables(try PackageBuilder.build(empty).package)
        XCTAssertTrue(text.contains("## Missing"))
        XCTAssertFalse(text.contains("|  |"))
        XCTAssertFalse(text.contains("Optional"))
    }

    func testAnEarlierPackageKeepsItsInstructions() throws {
        var draft = try PackageBuilder.build(DemoData.input(now: now))
        draft.package.instructions = "Older ones"
        XCTAssertTrue(PackageExport.markdown(draft).hasPrefix("Older ones\n"))
    }

    // MARK: The packages for checking the advice

    func testDemoPackages() throws {
        let made = try DemoData.packages(now: now)
        XCTAssertEqual(made.map(\.name), ["A-cable-allowed", "B-cable-ruled-out", "Large"])
        let a = made[0].draft.package, b = made[1].draft.package
        XCTAssertEqual(a.findings, .unknown)
        XCTAssertTrue(a.gaps.contains { $0.what == "findings" })
        XCTAssertFalse(a.contains.contains("findings"))
        XCTAssertEqual([a.limits.newCablePossible, b.limits.newCablePossible, b.limits.drillingPossible], [.known(true), .known(false), .known(false)])
        XCTAssertEqual([a.limits.ownership, b.limits.ownership, a.limits.budget], [.known("own"), .known("rent"), .known("300")])
        XCTAssertEqual(a.problems.map(\.text), [.known("Video calls freeze in the office"), .known("No Wi-Fi in the garage")])
        XCTAssertEqual(a.rooms[0].hasRouter, .known(true))
        XCTAssertEqual([a.rooms[2].hasAccessPoint, a.rooms[2].hasNetworkSocket], [.known(true), .known(false)])

        // The wrong one says "weak" about a signal of -48 dBm.
        let wrong = try XCTUnwrap(b.findings.value?.first { $0.kind == "weak" && $0.about == ["spot-1a"] })
        XCTAssertEqual(b.measurements.first { $0.id == wrong.evidence.first }?.signalDbm.value?.typical, -48)
        XCTAssertEqual(Set(b.findings.value!.map(\.id)).count, b.findings.value!.count)
        for (_, draft) in made { XCTAssertEqual(try ScanPackage(json: draft.json), draft.package) }
        XCTAssertGreaterThan(made[2].draft.json.count, 90_000)
    }
}
