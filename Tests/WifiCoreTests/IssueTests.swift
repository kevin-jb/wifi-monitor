import XCTest
@testable import WifiCore

private let hall = "02:00:00:00:10:02", office = "02:00:00:00:20:02"

final class IssueTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let room = Room(name: "Office"), kitchen = Room(name: "Kitchen")
    private func day(_ n: Double) -> Date { t0.addingTimeInterval(n * 86_400) }

    /// On the hallway access point with the office one far stronger, unless `onOffice`.
    private func measure(_ room: Room, day n: Double, onOffice: Bool = false, reconnected: Bool = false, scanned: Bool = true) -> RoomMeasurement {
        let sample = WifiSample(date: day(n), ssid: "Home", bssid: onOffice ? office : hall, rssi: onOffice ? -46 : -74, noise: -93,
                                channel: onOffice ? 157 : 44, band: .ghz5, widthMHz: 40)
        var m = RoomMeasurement(roomID: room.id, date: day(n), samples: [sample], heard: scanned ? [
            HeardNetwork(ssid: "Home", bssid: hall, rssi: -74, channel: 44, band: .ghz5, widthMHz: 40),
            HeardNetwork(ssid: "Home", bssid: office, rssi: -46, channel: 157, band: .ghz5, widthMHz: 40),
        ] : [])
        m.afterReconnect = reconnected
        return m
    }

    /// Records after each measurement in turn, as the app does.
    private func issues(_ measurements: [RoomMeasurement], tests: Set<String> = [], from start: [Issue] = []) -> [Issue] {
        var issues = start
        for n in measurements.indices {
            let rooms = RoomSummary.latest(rooms: [room, kitchen], measurements: Array(measurements[...n]), tests: tests)
            issues.record(Diagnosis(rooms: rooms))
        }
        return issues
    }
    private var sticky: String { "sticky-\(room.id.uuidString)" }
    private func state(_ issues: [Issue], tests: Set<String> = []) throws -> IssueState {
        try XCTUnwrap(issues.states(tests: tests).first { $0.id == sticky })
    }

    func testAProblemThatIsNoLongerSeenStaysOpenAndAsks() throws {
        let state = try state(issues([measure(room, day: 0), measure(room, day: 1), measure(room, day: 2, onOffice: true)]))
        XCTAssertEqual(state.status, .open)
        XCTAssertTrue(state.needsAnswer)
        XCTAssertEqual([state.seen, state.total], [2, 3])
        XCTAssertEqual(state.lastSeen, day(1))
    }

    func testTurningWifiOffAndOnIsNoSignOfAFix() throws {
        let state = try state(issues([measure(room, day: 0), measure(room, day: 1, onOffice: true, reconnected: true)]))
        XCTAssertEqual(state.status, .open)
        XCTAssertFalse(state.needsAnswer)
        XCTAssertTrue(state.goneAfterReconnect)
        XCTAssertEqual([state.seen, state.total], [1, 1])
    }

    func testMarkingACheckAsATestCanBeUndone() throws {
        let test = measure(room, day: 1, onOffice: true)
        let all = issues([measure(room, day: 0), test])
        XCTAssertFalse(try state(all, tests: [test.id.uuidString]).needsAnswer)
        XCTAssertEqual(try state(all, tests: [test.id.uuidString]).total, 1)
        XCTAssertTrue(try state(all).needsAnswer)
    }

    func testAProblemSeenOnlyInATestIsHidden() {
        let test = measure(room, day: 0)
        let all = issues([test])
        XCTAssertNil(all.first { $0.id == sticky }?.state(tests: [test.id.uuidString]))
    }

    func testFixedThenBack() throws {
        var all = issues([measure(room, day: 0)])
        let index = try XCTUnwrap(all.firstIndex { $0.id == sticky })
        all[index].fixes = [.init(date: day(0.5), note: "Lowered power")]
        XCTAssertEqual(try state(all).status, .fixed)
        let held = issues([measure(room, day: 1, onOffice: true)], from: all)
        XCTAssertEqual(try state(held).status, .fixed)
        let back = try state(issues([measure(room, day: 2)], from: held))
        XCTAssertEqual(back.status, .open)
        XCTAssertTrue(back.cameBack)
    }

    func testKeepTrackingStopsAskingUntilItChangesAgain() throws {
        var all = issues([measure(room, day: 0), measure(room, day: 1, onOffice: true)])
        let index = try XCTUnwrap(all.firstIndex { $0.id == sticky })
        all[index].keptOpen = day(1.5)
        all = issues([measure(room, day: 2, onOffice: true)], from: all)
        XCTAssertFalse(try state(all).needsAnswer)
        all = issues([measure(room, day: 3), measure(room, day: 4, onOffice: true)], from: all)
        XCTAssertTrue(try state(all).needsAnswer)
    }

    func testDismissedStaysHiddenWhenSeenAgain() throws {
        var all = issues([measure(room, day: 0)])
        let index = try XCTUnwrap(all.firstIndex { $0.id == sticky })
        all[index].dismissed = day(0.5)
        XCTAssertEqual(try state(issues([measure(room, day: 1)], from: all)).status, .dismissed)
    }

    func testOnlyAbleChecksCount() throws {
        let state = try state(issues([measure(room, day: 0), measure(kitchen, day: 1, onOffice: true), measure(room, day: 2, onOffice: true, scanned: false)]))
        XCTAssertEqual([state.seen, state.total], [1, 1], "another room and a failed scan say nothing")
    }

    func testRecordingTheSameChecksAgainChangesNothing() {
        let measurements = [measure(room, day: 0), measure(room, day: 1, onOffice: true)]
        let once = issues(measurements)
        var again = once
        again.record(Diagnosis(rooms: RoomSummary.latest(rooms: [room, kitchen], measurements: measurements)))
        XCTAssertEqual(again, once)
    }

    func testDemoHasEveryKindOfIssue() throws {
        let data = DemoData.data(), dates = data.measurements.map(\.date).sorted()
        var all: [Issue] = []
        for measurements in [data.measurements.filter { $0.date < dates[5] }, data.measurements] {
            all.record(Diagnosis(rooms: RoomSummary.latest(rooms: data.rooms, measurements: measurements), unifi: nil))
        }
        for fix in DemoData.fixes(data.rooms) { XCTAssertTrue(all.contains { $0.id == fix.issue }) }
        XCTAssertTrue(all.states(tests: []).contains { $0.needsAnswer })
    }

    func testWalkScansCountInRoomsNeverMeasured() throws {
        func walk(_ n: Double, onOffice: Bool) -> Recording {
            let m = measure(room, day: n, onOffice: onOffice)
            var walk = Recording(kind: .walk, intervalSeconds: 1, points: [RecordingPoint(date: day(n), sample: m.samples[0], roomID: room.id)])
            walk.scans = [RoomScan(date: day(n), roomID: room.id, link: m.samples[0], heard: m.heard)]
            return walk
        }
        var all: [Issue] = []
        all.record(Diagnosis(rooms: [], allRooms: [room], recordings: [walk(0, onOffice: false)]))
        XCTAssertEqual(all.map(\.id), [sticky])
        XCTAssertEqual(all[0].checks[0].finding?.title, "Office: your Mac is on the wrong access point")
        all.record(Diagnosis(rooms: [], allRooms: [room], recordings: [walk(1, onOffice: true)]))
        XCTAssertTrue(try state(all).needsAnswer)
        all.record(Diagnosis(rooms: [], allRooms: [], recordings: [walk(2, onOffice: false)]))
        XCTAssertEqual(all.count, 1, "a deleted room")
    }

    func testLongHistoryKeepsTheLastSighting() {
        var issue = Issue(id: "x", checks: [])
        let finding = Finding(.firmware, "1", severity: .info, title: "", evidence: "", suggestions: [], sources: [])
        issue.add(.init(source: .init(id: "0", kind: .measurement, date: day(0)), finding: finding))
        for n in 1...80 { issue.add(.init(source: .init(id: "\(n)", kind: .measurement, date: day(Double(n))), finding: nil)) }
        XCTAssertEqual(issue.checks.count, Issue.checkLimit)
        XCTAssertNotNil(issue.state(tests: []))
    }

    func testFilesFromEarlierVersionsOpen() throws {
        var data = DemoData.data()
        data.issues = issues([measure(room, day: 0)])
        data.tests = ["a"]
        let encoded = try JSONEncoder().encode(data)
        XCTAssertEqual(try JSONDecoder().decode(SavedData.self, from: encoded), data)
        var old = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        old["issues"] = nil
        old["tests"] = nil
        old["measurements"] = (old["measurements"] as! [[String: Any]]).map { $0.filter { !["dns", "afterReconnect"].contains($0.key) } }
        let opened = try JSONDecoder().decode(SavedData.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(opened.measurements.count, data.measurements.count)
        XCTAssertEqual(opened.issues, [])
    }
}
