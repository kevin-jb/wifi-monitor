import XCTest
@testable import WifiCore

final class AdviceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_782_000_000)

    private func analysis(_ source: Analysis.Source, _ titles: [String], after seconds: Double = 0, evidence: String = "") -> Analysis {
        let fixes = titles.map { #"{"title": "\#($0)", "evidence": "\#(evidence)"}"# }.joined(separator: ",")
        return Analysis(text: #"{"package": "package-1", "summary": "S", "fixes": [\#(fixes)]}"#, source: source, date: now.addingTimeInterval(seconds))
    }
    private func titles(_ analyses: [Analysis], _ status: IssueState.Status) -> [String] { analyses.advice(status).map(\.fix.advice.title) }

    /// The demo house, its package and its problems.
    private func demo() throws -> (data: SavedData, package: SavedPackage) {
        let input = DemoData.input(now: now)
        return (input.data, SavedPackage(number: 1, draft: try PackageBuilder.build(input)))
    }

    // MARK: Which fixes are shown

    func testANewListReplacesTheOpenFixesOfTheSameAI() {
        var old = analysis(.claude, ["Fixed", "Dismissed", "Open"])
        old.fixes[0].state = .fixed(now, note: "Done", issues: [])
        old.fixes[1].state = .dismissed
        let other = analysis(.chatGPT, ["Other"], after: 10), new = analysis(.claude, ["New"], after: 20)
        let all = [new, other, old]
        XCTAssertEqual(titles([other, old], .open), ["Other", "Open"])
        XCTAssertEqual(titles(all, .open), ["New", "Other"])
        XCTAssertEqual(titles(all.reversed(), .open), ["New", "Other"])
        XCTAssertEqual(titles(all, .fixed), ["Fixed"])
        XCTAssertEqual(titles(all, .dismissed), ["Dismissed"])
        // The old list itself keeps everything.
        XCTAssertEqual(old.fixes.count, 3)
        // A note, or an answer without fixes, replaces nothing.
        let note = Analysis(text: "Sure, happy to help.", source: .claude, date: now.addingTimeInterval(30)), empty = analysis(.claude, [], after: 40)
        XCTAssertEqual(titles([empty, note] + all, .open), ["New", "Other"])
    }

    // MARK: Recorded once for both

    func testAFixMarksTheSuggestionItCites() throws {
        var (data, package) = try demo()
        let wanted = try XCTUnwrap(package.draft.ids["finding-3"])
        let fix = analysis(.claude, ["Power"], evidence: "m-5, finding-3, finding-99").fixes[0]
        XCTAssertEqual(package.issues(citedBy: fix.advice), [wanted])
        XCTAssertEqual(package.issues(citedBy: analysis(.claude, ["Power"], evidence: "m-5").fixes[0].advice), [])

        let before = data.issues
        XCTAssertEqual(data.issues.markFixed([wanted], note: " Lowered it ", date: now), [wanted])
        XCTAssertEqual(data.issues.filter { $0.fixes.last?.date == now }.map(\.id), [wanted])
        let state = try XCTUnwrap(data.issues.states(tests: []).first { $0.id == wanted })
        XCTAssertEqual(state.status, .fixed)
        XCTAssertEqual(state.fixes.last?.note, "Lowered it")
        // It isn't marked twice.
        XCTAssertEqual(data.issues.markFixed([wanted], note: "Again", date: now.addingTimeInterval(5)), [])

        data.issues.takeBack([wanted], date: now)
        XCTAssertEqual(data.issues, before)
        XCTAssertEqual(data.issues.states(tests: []).first { $0.id == wanted }?.status, .open)
    }

    func testTakingBackLeavesALaterFix() throws {
        var (data, package) = try demo()
        let id = try XCTUnwrap(package.draft.ids["finding-3"]), index = try XCTUnwrap(data.issues.firstIndex { $0.id == id })
        data.issues.markFixed([id], note: "First", date: now)
        // It came back, and you fixed it in its own card.
        data.issues[index].fixes.append(.init(date: now.addingTimeInterval(99), note: "Second"))
        data.issues.takeBack([id], date: now)
        XCTAssertEqual(data.issues[index].fixes.last?.note, "Second")
    }

    // MARK: What an ID stands for

    func testTitles() throws {
        let (data, package) = try demo(), lookup = PackageLookup(package, rooms: data.rooms, issues: data.issues.states(tests: []))
        XCTAssertEqual(["room-3", "spot-2b", "ap-1", "m-4", "walk-1", "unifi-1", "visit-2"].map(lookup.title), ["Office", "Kitchen (Balcony door)", "Hallway", "Kitchen (Balcony door)", "Walk Test", "UniFi reading", "Kitchen (Table)"])
        XCTAssertEqual(lookup.title("problem-2"), "No Wi-Fi in the garage")
        let issue = data.issues.states(tests: []).first { $0.id == package.draft.ids["finding-3"] }
        XCTAssertEqual(lookup.title("finding-3"), issue?.finding.title)
        XCTAssertNil(lookup.title("m-99"))
    }

    func testTitlesAfterARoomIsRenamedOrDeleted() throws {
        var (data, package) = try demo()
        data.rooms[2].name = "Study"
        data.rooms.remove(at: 0)
        let lookup = PackageLookup(package, rooms: data.rooms, issues: [])
        XCTAssertEqual(lookup.title("room-3"), "Study")
        // As it was called then.
        XCTAssertEqual(["room-1", "m-1"].map(lookup.title), ["Living room", "Living room"])
        XCTAssertEqual(lookup.title("finding-3"), "Sticky")
    }

    /// The AI knows them as "Room 3", but you don't.
    func testTitlesOfAPackageWithoutNames() throws {
        var input = DemoData.input(now: now)
        input.hidesNames = true
        let package = SavedPackage(number: 1, draft: try PackageBuilder.build(input)), lookup = PackageLookup(package, rooms: input.data.rooms, issues: [])
        XCTAssertEqual(["room-3", "spot-2b", "ap-1"].map(lookup.title), ["Office", "Kitchen (Balcony door)", "Hallway"])
    }

    func testDetails() throws {
        let (data, package) = try demo(), lookup = PackageLookup(package, rooms: data.rooms, issues: [])
        let details = lookup.details("m-3"), values = Dictionary(uniqueKeysWithValues: details.map { ($0.title, $0.value) })
        XCTAssertEqual(details.first?.title, "Room")
        XCTAssertEqual(values["Room"], "Kitchen")
        XCTAssertEqual(values["Spot"], "Kitchen (Table)")
        XCTAssertEqual(values["Signal"], "typical -61 dBm, worst -62 dBm, spread 3 dBm")
        XCTAssertEqual(values["Router ping"], "delay typical 4.8 ms, delay worst 5.8 ms, delay spread 2 ms, jitter 2 ms, lost 0%, sent 50")
        XCTAssertEqual(values["On Ethernet or VPN"], "no")
        XCTAssertEqual(values["Measured at"], "2026-06-20 23:51:30")
        XCTAssertEqual(values["Heard"], "access point Hallway, band 5 GHz, channel 44, signal -61 dBm\naccess point Office, band 5 GHz, channel 157, signal -80 dBm\nband 2.4 GHz, channel 6, count 5, strongest -66 dBm")
        XCTAssertEqual(values["Not known"], "just joined Wi-Fi, name lookups")
        XCTAssertNil(values["Not tested"])
        XCTAssertEqual(lookup.details("m-99").count, 0)
        XCTAssertTrue(lookup.details("finding-1").contains { $0.title == "Rule" && $0.value.hasSuffix(".") })
        XCTAssertTrue(lookup.details("unifi-1").contains { $0.value.contains("minimum RSSI off") }, "\(lookup.details("unifi-1"))")
        for id in package.draft.ids.keys { XCTAssertFalse(lookup.details(id).isEmpty, id) }
    }

    // MARK: Demo

    func testTheDemoReply() throws {
        let (data, package) = try demo(), analysis = DemoData.analysis(now: now)
        XCTAssertNil(analysis.note)
        XCTAssertEqual(analysis.package, 1)
        XCTAssertTrue((3...7).contains(analysis.fixes.count))
        let ids = analysis.fixes.flatMap(\.advice.ids) + analysis.causes.flatMap(\.evidence) + analysis.tests.compactMap(\.place)
        XCTAssertEqual(PackageRecords(json: package.draft.json).unknown(in: ids), [])
        XCTAssertFalse(package.issues(citedBy: analysis.fixes[0].advice).isEmpty)
        XCTAssertTrue(analysis.fixes.contains { $0.advice.warning != nil })
        XCTAssertTrue(data.issues.count > 3)
    }
}
