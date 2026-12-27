import XCTest
@testable import WifiCore

final class ShareNamesTests: XCTestCase {
    private let data = DemoData.data()
    private var rooms: [RoomSummary] { RoomSummary.latest(rooms: data.rooms, measurements: data.measurements) }

    /// The demo house, as UniFi would list it if both access points had their model's name.
    private var sameNames: UniFiSnapshot {
        var snapshot = DemoData.snapshot
        for index in snapshot.accessPoints.indices {
            let ap = snapshot.accessPoints[index]
            snapshot.accessPoints[index].name = "U6 Pro" + ap.nameEnd
        }
        return snapshot
    }

    /// `saved` is what was known while measuring, `now` while making the report.
    private func report(saved: UniFiSnapshot?, now: UniFiSnapshot?) -> (text: String, states: [IssueState]) {
        let walk = DemoData.walk(rooms: data.rooms)
        var issues: [Issue] = []
        issues.record(Diagnosis(rooms: rooms, recordings: [walk], unifi: saved, directory: APDirectory(snapshot: saved)))
        let states = issues.states(tests: [])
        return (Report.markdown(rooms: rooms, issues: states, recordings: [walk], directory: APDirectory(snapshot: now)), states)
    }

    private func assertNoAddress(_ text: String, _ file: StaticString = #filePath, _ line: UInt = #line) {
        for part in ["AP …", "00:10:0", "00:20:0", "(10:00)", "(20:00)"] { XCTAssertFalse(text.contains(part), part, file: file, line: line) }
    }

    func testTwoAccessPointsWithTheSameName() {
        let (text, states) = report(saved: sameNames, now: sameNames)
        assertNoAddress(text)
        XCTAssertTrue(text.contains("It was using U6 Pro A at -73 dBm while U6 Pro B was available at -46 dBm"))
        XCTAssertTrue(text.contains("### U6 Pro A: 2.4 GHz airtime is nearly used up"))
        // Naming them alike inside the app would lose problems.
        XCTAssertEqual(states.count, report(saved: DemoData.snapshot, now: DemoData.snapshot).states.count)
    }

    func testAccessPointsWithoutAName() {
        let text = report(saved: nil, now: nil).text
        assertNoAddress(text)
        XCTAssertTrue(text.contains("It was using Access point A at -73 dBm while Access point B was available at -46 dBm"))
        // Both bands of one access point have the same letter, in the table too.
        XCTAssertTrue(text.contains("| Kitchen (Table) | 96 (Good) | -61 dBm | Access point A | 5 GHz |"))
        XCTAssertTrue(text.contains("| Bedroom | 75 (Fair) | -64 dBm | Access point A | 2.4 GHz |"))
    }

    func testNamesLearnedAfterTheTextWasSaved() {
        let text = report(saved: nil, now: DemoData.snapshot).text
        assertNoAddress(text)
        XCTAssertTrue(text.contains("It was using Hallway at -73 dBm while Office was available at -46 dBm"))
    }

    func testAccessPointsThatUniFiNoLongerLists() {
        let text = report(saved: sameNames, now: nil).text
        assertNoAddress(text)
        // The two stay apart, whatever they're called.
        let line = text.split(separator: "\n").first { $0.hasPrefix("It was using") }.map(String.init) ?? ""
        let names = line.dropFirst("It was using ".count).components(separatedBy: " was available").first?.components(separatedBy: " at -73 dBm while ") ?? []
        XCTAssertEqual(names.count, 2)
        XCTAssertEqual(Set(names).count, 2, line)
    }

    func testLetters() {
        let known = [AccessPoint(id: "1", name: "Access point A", model: "", mac: "02:00:00:00:90:00", radios: [])]
        let names = ShareNames(directory: APDirectory(known: known), addresses: ["02:00:00:00:30:01", "02:00:00:00:40:01", "02:00:00:00:30:02"])
        XCTAssertEqual(names.accessPoint("02:00:00:00:90:01"), "Access point A")
        XCTAssertEqual(names.accessPoint("02:00:00:00:30:02"), "Access point B")
        XCTAssertEqual(names.accessPoint("02:00:00:00:30:01"), "Access point B")
        XCTAssertEqual(names.accessPoint("02:00:00:00:40:01"), "Access point C")
        let many = ShareNames(directory: APDirectory(), addresses: (0..<28).map { String(format: "02:00:00:00:%02x:00", $0) })
        XCTAssertEqual(many.accessPoint("02:00:00:00:1a:00"), "Access point AA")
        XCTAssertEqual(many.accessPoint("02:00:00:00:1b:00"), "Access point AB")
    }

    /// Without an address, the app adds the end of the device's ID.
    func testNameMadeUniqueByItsID() {
        let ap = AccessPoint(id: "device-ab12c", name: "U6 Pro (ab12c)", model: "", mac: nil, radios: [])
        XCTAssertEqual(ShareNames(directory: APDirectory(known: [ap]), addresses: []).clean("U6 Pro (ab12c): offline"), "U6 Pro A: offline")
    }

    /// A time in brackets looks like the end of an address.
    func testYourOwnWordsKeepTheirTimes() {
        let names = ShareNames(directory: APDirectory(snapshot: sameNames), addresses: [], text: ["U6 Pro (30:00) was too loud"])
        let typed = TypedText(names: names, ownNetworks: [], otherNetworks: [], keep: [])
        XCTAssertEqual(typed.long("Moved U6 Pro (10:00) after lunch (12:30)").text, "Moved U6 Pro A after lunch (12:30)")
    }
}
