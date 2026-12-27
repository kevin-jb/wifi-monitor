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
        var m = RoomMeasurement(spotID: room.id, date: day(n), samples: [sample], heard: scanned ? [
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

    /// Good signal, with the given speed test and pings.
    private func test(_ room: Room, day n: Double, down: Double? = nil, rpm: Double? = nil, lostOut: Int? = nil, lostLocal: Int = 0) -> RoomMeasurement {
        func ping(_ lost: Int) -> PingResult { PingResult(host: "h", sent: 70, received: 70 - lost, timesMs: Array(repeating: 4, count: 70 - lost)) }
        return RoomMeasurement(spotID: room.id, date: day(n), samples: [WifiSample(date: day(n), ssid: "Home", bssid: hall, rssi: -50, txRateMbps: 800, channel: 44, band: .ghz5)],
                               gatewayPing: lostOut == nil ? nil : ping(lostLocal), internetPing: lostOut.map(ping),
                               speed: down.map { SpeedResult(downMbps: $0, upMbps: 20, responsivenessRPM: rpm) })
    }

    func testAnImprovedRoomIsNoSignOfABusyConnection() throws {
        var all = issues([test(room, day: 0, down: 400, rpm: 200), test(kitchen, day: 0.1, down: 400, rpm: 200)])
        let index = try XCTUnwrap(all.firstIndex { $0.id == "bufferbloat" })
        all[index].fixes = [.init(date: day(1), note: "")]
        // The office still has its old result, so the median stays low for now.
        let rooms = RoomSummary.latest(rooms: [room, kitchen], measurements: [test(room, day: 0, down: 400, rpm: 200), test(kitchen, day: 2, down: 400, rpm: 380)])
        all.record(Diagnosis(rooms: rooms))
        XCTAssertEqual(all[index].state(tests: [])?.status, .fixed)
    }

    func testSlowNeedsAnotherRoomAndFollowsIt() throws {
        let slow = "slow-\(room.id.uuidString)"
        func state(_ issues: [Issue]) throws -> IssueState { try XCTUnwrap(issues.first { $0.id == slow }?.state(tests: [])) }
        let before = [test(kitchen, day: 0, down: 480), test(room, day: 0.1, down: 100)]
        XCTAssertEqual(try state(issues(before + [test(kitchen, day: 1), test(room, day: 1.1, down: 100)])).total, 1, "nothing to compare with")

        var all = issues(before)
        all[try XCTUnwrap(all.firstIndex { $0.id == slow })].fixes = [.init(date: day(1), note: "")]
        // The whole line got slower. The first room is held against the other's old speed only for a while.
        let first = before + [test(room, day: 2, down: 220)]
        all.record(Diagnosis(rooms: RoomSummary.latest(rooms: [room, kitchen], measurements: first)))
        XCTAssertTrue(try state(all).cameBack)
        all.record(Diagnosis(rooms: RoomSummary.latest(rooms: [room, kitchen], measurements: first + [test(kitchen, day: 2.1, down: 225)])))
        XCTAssertEqual(try state(all).status, .fixed)
    }

    func testInternetLossIsntGoneWhenTheRouterLostAReplyToo() throws {
        let all = issues([test(room, day: 0, lostOut: 7), test(room, day: 1, lostOut: 7, lostLocal: 1)])
        XCTAssertEqual(try XCTUnwrap(all.first { $0.id == "internet-loss" }?.state(tests: [])).total, 1)
        let gone = issues([test(room, day: 0, lostOut: 7), test(room, day: 1, lostOut: 0)])
        XCTAssertTrue(try XCTUnwrap(gone.first { $0.id == "internet-loss" }?.state(tests: [])).needsAnswer)
    }

    func testSleepDoesntCountAsRecording() {
        func watch(_ n: Double, _ minutes: [Double], connected: Bool = true) -> Recording {
            Recording(kind: .watch, intervalSeconds: 5, points: minutes.map { m in
                let date = day(n).addingTimeInterval(m * 60)
                return RecordingPoint(date: date, sample: connected ? WifiSample(date: date, rssi: -50) : nil, gateway: .reply(ms: 4), internet: .reply(ms: 9))
            })
        }
        var all: [Issue] = []
        all.record(Diagnosis(rooms: [], recordings: [watch(0, [0, 0.1], connected: false)]))
        all.record(Diagnosis(rooms: [], recordings: [watch(1, [0, 0.1, 480, 480.1])]))
        XCTAssertEqual(all.first { $0.id == "disconnects" }?.checks.count, 1)
        all.record(Diagnosis(rooms: [], recordings: [watch(2, Array(stride(from: 0, to: 31, by: 0.1)))]))
        XCTAssertEqual(all.first { $0.id == "disconnects" }?.checks.count, 2)
    }

    func testAccessPointsKeepTheirNamesWithoutTheConsole() {
        let known = [AccessPoint(id: "h", name: "Hallway", mac: "02:00:00:00:10:00", bssids: [hall, "0a:99:99:99:99:01"])]
        let directory = APDirectory(known: known, learned: ["02:00:00:00:77:01": "Renamed since"])
        XCTAssertEqual(directory, APDirectory(snapshot: UniFiSnapshot(date: t0, siteName: "", accessPoints: known)))
        XCTAssertEqual(directory.identity(hall), directory.identity("0a:99:99:99:99:01"))
    }

    func testRenamingARoom() {
        func finding(_ topic: Finding.Topic, _ title: String, _ evidence: String) -> Finding {
            Finding(topic, severity: .info, title: title, evidence: evidence, suggestions: [], sources: [], spotIDs: [room.id])
        }
        func renamed(_ finding: Finding) -> [String] {
            var issue = Issue(id: "x", checks: [.init(source: .init(id: "1", kind: .measurement, date: t0), finding: finding)])
            issue.renamePlace(room.id, from: "Office", to: "Study $1")
            return [issue.checks[0].finding!.title, issue.checks[0].finding!.evidence]
        }
        XCTAssertEqual(renamed(finding(.sticky, "Office: wrong", "While Office was available in Office.")), ["Study $1: wrong", "While Office was available in Office."])
        XCTAssertEqual(renamed(finding(.ownOverlap, "Shared", "Hall and Office overlap, heard in Office 2, Office and Offices.")), ["Shared", "Hall and Office overlap, heard in Study $1 2, Study $1 and Offices."])
        XCTAssertEqual(renamed(finding(.dns, "Names", "In Office, no answer.")), ["Names", "In Study $1, no answer."])
    }

    func testWalkScansCountInRoomsNeverMeasured() throws {
        func walk(_ n: Double, onOffice: Bool) -> Recording {
            let m = measure(room, day: n, onOffice: onOffice)
            var walk = Recording(kind: .walk, intervalSeconds: 1, points: [RecordingPoint(date: day(n), sample: m.samples[0], spotID: room.id)])
            walk.scans = [RoomScan(date: day(n), spotID: room.id, link: m.samples[0], heard: m.heard)]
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

        // Neither is it when a later sighting was only a test.
        issue = Issue(id: "x", checks: [])
        for n in 0...80 { issue.add(.init(source: .init(id: "\(n)", kind: .measurement, date: day(Double(n))), finding: n < 2 ? finding : nil), tests: ["1"]) }
        XCTAssertNotNil(issue.state(tests: ["1"]))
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
        old["knownAccessPoints"] = nil
        old["measurements"] = (old["measurements"] as! [[String: Any]]).map { $0.filter { !["dns", "afterReconnect"].contains($0.key) } }
        let opened = try JSONDecoder().decode(SavedData.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(opened.measurements.count, data.measurements.count)
        XCTAssertEqual(opened.issues, [])
    }
}
