import XCTest
@testable import WifiCore

private let hall = "02:00:00:00:10:02", office = "02:00:00:00:20:02"

final class ComparisonTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let room = Room(name: "Office"), kitchen = Room(name: "Kitchen")

    /// `day` is counted from the change.
    private func measure(_ room: Room, day: Double, rssi: Int = -68, down: Double? = nil, lost: Int? = 0, reconnected: Bool = false, otherRoute: Bool = false) -> RoomMeasurement {
        let date = t0.addingTimeInterval(day * 86_400)
        var m = RoomMeasurement(spotID: room.id, date: date, samples: [WifiSample(date: date, ssid: "Home", bssid: hall, rssi: rssi)],
                                gatewayPing: lost.map { PingResult(host: "h", sent: 50, received: 50 - $0, timesMs: Array(repeating: 4, count: 50 - $0)) },
                                speed: down.map { SpeedResult(downMbps: $0, upMbps: 20) }, otherRouteActive: otherRoute)
        m.afterReconnect = reconnected
        return m
    }
    private func compare(_ measurements: [RoomMeasurement], tests: Set<String> = []) -> [RoomComparison] {
        RoomComparison.around(t0, rooms: [room, kitchen], measurements: measurements, tests: tests)
    }

    func testPicksTheClosestBeforeAndTheLatestAfter() {
        let old = measure(room, day: -1), new = measure(room, day: 3)
        let found = compare([new, measure(kitchen, day: 1), measure(room, day: 1), measure(kitchen, day: -2), old, measure(room, day: -4), measure(room, day: 0)])
        XCTAssertEqual(found.map(\.place.name), ["Office", "Kitchen"])
        XCTAssertEqual(found.first?.before.measurement, old)
        XCTAssertEqual(found.first?.after.measurement, new)
        XCTAssertEqual(compare([measure(room, day: -1), measure(kitchen, day: 1)]), [])
    }

    func testSkipsTestsReconnectsAndEmptyMeasurements() {
        let old = measure(room, day: -4), new = measure(room, day: 1), test = measure(room, day: 4)
        var empty = measure(room, day: 5)
        empty.samples = []
        let found = compare([old, measure(room, day: -1, reconnected: true), new, measure(room, day: 3, reconnected: true), test, empty], tests: [test.id.uuidString])
        XCTAssertEqual(found.map(\.before.measurement.id), [old.id])
        XCTAssertEqual(found.map(\.after.measurement.id), [new.id])
    }

    func testSpeedCountsOnlyWithAResultOnBothSides() throws {
        func scores(_ before: RoomMeasurement, _ after: RoomMeasurement) throws -> [Int] {
            let found = try XCTUnwrap(compare([before, after]).first)
            XCTAssertEqual(found.before.measurement, before)
            XCTAssertEqual(found.after.measurement, after)
            return [found.before.score, found.after.score]
        }
        let plain = try scores(measure(room, day: -1), measure(room, day: 1))
        XCTAssertEqual(plain[0], plain[1])
        XCTAssertEqual(try scores(measure(room, day: -1, down: 10), measure(room, day: 1)), plain)
        XCTAssertEqual(try scores(measure(room, day: -1), measure(room, day: 1, down: 10)), plain)
        XCTAssertEqual(try scores(measure(room, day: -1, down: 400), measure(room, day: 1, down: 10, otherRoute: true)), plain)
        let both = try scores(measure(room, day: -1, down: 10), measure(room, day: 1, down: 400))
        XCTAssertLessThan(both[0], plain[0])
        XCTAssertGreaterThan(both[1], plain[1])
    }

    func testSpeedIsJudgedAgainstTheBestOfAllCompared() throws {
        let found = compare([measure(room, day: -1, down: 100), measure(room, day: 1, down: 100), measure(kitchen, day: -1, down: 100), measure(kitchen, day: 1, down: 400)])
        XCTAssertEqual(found.first?.before.score, RoomSummary(place: room.places[0], measurement: measure(room, day: -1, down: 100), bestDownMbps: 400)?.score)
        XCTAssertEqual(found.map(\.verdict), [.same, .better])
    }

    func testAMissingRouterTestIsNoChange() {
        XCTAssertEqual(compare([measure(room, day: -1, rssi: -74), measure(room, day: 1, rssi: -74, lost: nil)]).map(\.verdict), [.same])
    }

    func testVerdictNeedsEightPoints() throws {
        // Without a router test the score is the signal curve alone.
        func score(_ rssi: Int) -> Int { RoomSummary.score(rssi: rssi, ping: nil, down: nil, bestDown: nil) }
        var seen: Set<Int> = []
        for before in -74 ... -50 {
            for after in -74 ... -50 {
                let change = score(after) - score(before)
                seen.insert(change)
                let verdict = compare([measure(room, day: -1, rssi: before, lost: nil), measure(room, day: 1, rssi: after, lost: nil)]).first?.verdict
                XCTAssertEqual(verdict, change >= 8 ? .better : change <= -8 ? .worse : .same, "\(before) to \(after)")
            }
        }
        XCTAssertTrue(seen.isSuperset(of: [-8, -7, 7, 8]), "the limits were never tried")
    }
}

final class ReportTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let directory = APDirectory(learned: [hall: "Hallway"])

    private func issue(_ title: String, _ status: IssueState.Status = .open, seen: Int = 2, total: Int = 3, cameBack: Bool = false, fixes: [Issue.Fix] = []) -> IssueState {
        let finding = Finding(.firmware, title, severity: .info, title: title, evidence: "\(title) evidence.", suggestions: ["\(title) step"], sources: [])
        return IssueState(id: finding.id, status: status, finding: finding, seen: seen, total: total, lastSeen: t0, latest: CheckSource(id: "a", kind: .unifi, date: t0),
                          needsAnswer: false, cameBack: cameBack, goneAfterReconnect: false, fixes: fixes)
    }
    private func report(rooms: [RoomSummary] = [], issues: [IssueState] = [], recordings: [Recording] = []) -> String {
        Report.markdown(rooms: rooms, issues: issues, recordings: recordings, directory: directory, date: t0)
    }
    private func point(_ t: Double, bssid: String? = hall, rssi: Int = -55, gateway: Probe = .reply(ms: 3), internet: Probe = .reply(ms: 15)) -> RecordingPoint {
        let date = t0.addingTimeInterval(t)
        return RecordingPoint(date: date, sample: bssid.map { WifiSample(date: date, ssid: "Home", bssid: $0, rssi: rssi) }, gateway: gateway, internet: internet)
    }
    private func watch(_ points: [RecordingPoint]) -> Recording { Recording(kind: .watch, intervalSeconds: 1, points: points) }
    /// The dates depend on the machine's language and time zone, so they're made the same way here.
    private func time(_ t: Double, seconds: Bool = true) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = seconds ? .medium : .short
        return formatter.string(from: t0.addingTimeInterval(t))
    }
    /// The problem rows, without the header.
    private func rows(_ report: String) -> [String] {
        report.components(separatedBy: "\n").filter { $0.hasPrefix("| ") && !$0.hasPrefix("| Start ") }
    }

    func testOpenFixedDismissedAndBack() {
        let old = Issue.Fix(date: t0.addingTimeInterval(-86_400), note: "First try"), new = Issue.Fix(date: t0.addingTimeInterval(86_400), note: "Moved it")
        let text = report(issues: [issue("Weak"), issue("Returned", cameBack: true, fixes: [old]), issue("Solved", .fixed, fixes: [old, new]), issue("Hidden", .dismissed)])
        let parts = text.components(separatedBy: "## Fixed\n")
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(parts[0].contains("## Open suggestions\n\n### Weak\n\nWeak evidence.\n\nSeen in 2 of 3 checks, last seen \(time(0, seconds: false)).\n\n- Weak step\n"))
        XCTAssertEqual(parts[0].components(separatedBy: "Came back after a fix").count, 2, "only the one that did")
        XCTAssertTrue(parts[1].contains("### Solved\n\nFixed \(time(86_400, seconds: false)). What was changed: Moved it\n"))
        XCTAssertFalse(parts[0].contains("Solved"))
        XCTAssertFalse(text.contains("First try"))
        XCTAssertFalse(text.contains("Hidden"))
        XCTAssertFalse(text.contains("No problems found."))
    }

    func testNothingOpen() {
        XCTAssertTrue(report().contains("No problems found."))
        XCTAssertFalse(report().contains("## Fixed"))
        XCTAssertTrue(report(issues: [issue("Hidden", .dismissed)]).contains("No open suggestions."))
        let fixed = report(issues: [issue("Solved", .fixed, fixes: [.init(date: t0, note: " \n")])])
        XCTAssertFalse(fixed.contains("No problems found."))
        XCTAssertTrue(fixed.contains("No open suggestions."))
        XCTAssertFalse(fixed.contains("What was changed"))
    }

    func testNoRooms() {
        XCTAssertFalse(report().contains("## Rooms"))
        XCTAssertFalse(report().contains("|"))
        XCTAssertFalse(report().contains("## Problems recorded"))
    }

    func testOutagesWithExactTimes() {
        let points = (0..<200).map { i -> RecordingPoint in
            switch i {
            case 10..<13: point(Double(i), gateway: .lost, internet: .lost)
            case 20..<95: point(Double(i), internet: .lost)
            case 110: point(Double(i), bssid: nil, gateway: .notRun, internet: .notRun)
            default: point(Double(i))
            }
        }
        let text = report(recordings: [watch(points)])
        XCTAssertTrue(text.contains("### Drop Monitor, \(time(0))\n\nRecorded for 3 min 19 s.\n"))
        XCTAssertEqual(rows(text), [
            "| \(time(10)) | 3 s | The router stopped answering, at -55 dBm |",
            "| \(time(20)) | 1 min 15 s | Internet down while Wi-Fi worked |",
            "| \(time(110)) | 1 s | Wi-Fi disconnected |",
        ])
        let silent = report(recordings: [watch((0..<5).map { point(Double($0), gateway: .notRun, internet: $0 > 1 ? .lost : .reply(ms: 9)) })])
        XCTAssertEqual(rows(silent), ["| \(time(2)) | 3 s | Connection lost, cause unknown |"])
    }

    func testSlowPatchyAndNamesFailing() {
        /// Five minutes at the drop monitor's pace.
        func long(_ change: (Int, inout RecordingPoint) -> Void) -> [String] {
            let points = (0..<60).map { i -> RecordingPoint in
                var p = point(Double(i) * 5)
                p.dns = .reply(ms: 9)
                change(i, &p)
                return p
            }
            return rows(report(recordings: [Recording(kind: .watch, intervalSeconds: 5, points: points)]))
        }
        XCTAssertEqual(long { _, _ in }, [])
        XCTAssertEqual(long { if $0 % 10 == 5 { $1.gateway = .lost; $1.internet = .lost } }, ["| \(time(0)) | 5 min 0 s | Wi-Fi patchy, 10% of replies lost |"])
        XCTAssertEqual(long { $1.internet = .reply(ms: 303) }, ["| \(time(0)) | 5 min 0 s | Internet slow to respond, typically 300 ms longer than from the router |"])
        XCTAssertEqual(long { $1.gateway = .lost; $1.internet = $0 % 10 == 5 ? .lost : .reply(ms: 15) }.last?.hasSuffix("| Connection patchy, 10% of replies lost, cause unknown |"), true)
        XCTAssertEqual(long { if (10..<14).contains($0) { $1.dns = .lost } }, ["| \(time(50)) | 20 s | Looking up website names failed while the internet worked |"])
    }

    func testOnlySwitchesThatHurtAreListed() {
        func walk(before: Int, lost: Bool = false) -> Recording {
            // In steps, because older compilers give up on this as one expression.
            let start: [RecordingPoint] = (0..<5).map { point(Double($0), rssi: before) }
            let end: [RecordingPoint] = (5..<10).map { (i: Int) -> RecordingPoint in
                let isLost = lost && i < 7
                let gateway: Probe = isLost ? .lost : .reply(ms: 3)
                let internet: Probe = isLost ? .lost : .reply(ms: 9)
                return point(Double(i), bssid: office, rssi: -50, gateway: gateway, internet: internet)
            }
            return Recording(kind: .walk, intervalSeconds: 1, points: start + end)
        }
        let fine = report(recordings: [walk(before: -60)])
        XCTAssertTrue(fine.contains("### Walk Test, "))
        XCTAssertTrue(fine.contains("No problems."))
        XCTAssertEqual(rows(fine), [])
        XCTAssertEqual(rows(report(recordings: [walk(before: -79)])),
                       ["| \(time(4)) | 1 s | Switched from Hallway to Access point A later than it should, -79 to -50 dBm |"])
        XCTAssertTrue(rows(report(recordings: [walk(before: -60, lost: true)])).contains { $0.contains("with a short interruption") })
    }

    func testListsTheNewestHundred() {
        let points = (0..<240).map { point(Double($0), bssid: $0 % 2 == 0 ? hall : nil) }
        let text = report(recordings: [watch(points)])
        XCTAssertTrue(text.contains("The newest 100 of 120 problems."))
        XCTAssertEqual(rows(text).count, 100)
        XCTAssertTrue(rows(text)[0].contains(time(41)))
        XCTAssertTrue(rows(text)[99].contains(time(239)))
        XCTAssertFalse(report(recordings: [watch(Array(points.prefix(200)))]).contains("The newest"), "exactly 100")
    }

    func testRecordingWithoutReadingsIsLeftOut() {
        XCTAssertFalse(report(recordings: [watch([])]).contains("## Problems recorded"))
    }

    func testKeepsAddressesAndNeighboursOut() throws {
        let data = DemoData.data()
        let rooms = RoomSummary.latest(rooms: data.rooms, measurements: data.measurements), walk = DemoData.walk(rooms: data.rooms)
        var issues: [Issue] = []
        issues.record(Diagnosis(rooms: rooms, recordings: [walk]))
        // Nothing is named, the worst case.
        let text = Report.markdown(rooms: rooms, issues: issues.states(tests: []), recordings: [walk], directory: APDirectory())
        XCTAssertFalse(rows(text).isEmpty)
        for secret in ["Neighbour", "192.168.", "02:00:00:00:10", "02:00:00:00:20", "06:0"] { XCTAssertFalse(text.contains(secret), secret) }
        // Suggestions name access points too, not only the tables.
        for part in ["AP …", "00:10:0", "00:20:0"] { XCTAssertFalse(text.contains(part), part) }
    }

    func testFreeTextCannotBreakTheMarkdown() throws {
        let nasty = "A|B\\|C\r\nD\n# E"
        let m = RoomMeasurement(spotID: UUID(), date: t0, samples: [WifiSample(date: t0, bssid: hall, rssi: -50)])
        let room = try XCTUnwrap(RoomSummary(place: Room(name: nasty).places[0], measurement: m, bestDownMbps: nil))
        let points = (0..<3).map { point(Double($0), rssi: -80) } + (3..<6).map { point(Double($0), bssid: office) }
        let text = Report.markdown(rooms: [room], issues: [issue(nasty, .fixed, fixes: [.init(date: t0, note: "One | two\n\n## Three\n- four")])],
                                   recordings: [watch(points)], directory: APDirectory(learned: [hall: nasty]), date: t0)
        let escaped = "A\\|B\\\\\\|C / D / # E"
        XCTAssertTrue(text.contains("| \(escaped) | "))
        XCTAssertTrue(text.contains("| Switched from \(escaped) to Access point A"))
        XCTAssertTrue(text.contains("### A|B\\|C / D / # E\n"))
        XCTAssertTrue(text.contains("What was changed: One | two / ## Three / - four\n"))
        XCTAssertFalse(text.contains("\n# E"))
        XCTAssertFalse(text.contains("\n## Three"))
    }
}
