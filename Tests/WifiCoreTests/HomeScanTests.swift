import XCTest
@testable import WifiCore

final class HomeScanTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_782_000_000)
    private var folder: URL!
    private var store: Store { Store(folder: folder) }

    override func setUpWithError() throws { folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func scan(_ input: PackageInput, _ kind: HomeScan.Kind = .full) -> HomeScan {
        HomeScan(number: 3, kind: kind, rooms: input.data.rooms, routerRoom: input.home.routerRoom, speedTests: HomeScan.firstSpots(input.data.rooms), warnings: [.otherRoute], unifi: input.unifi.first, now: now)
    }
    private func measurement(_ input: PackageInput, _ spot: UUID) -> UUID { input.data.measurements.last { $0.spotID == spot }!.id }

    /// Everything done, in the demo house.
    private func finished(_ input: PackageInput) -> HomeScan {
        var scan = scan(input)
        for index in scan.steps.indices {
            switch scan.steps[index].task {
            case .spot(let id, _): scan.set(.done(measurement(input, id)), for: index)
            case .walk: scan.set(.done(input.recordings[0].id), for: index)
            }
        }
        scan.finish(at: now.addingTimeInterval(1_800), unifi: input.unifi.first.map { var u = $0; u.date = now.addingTimeInterval(1_800); return u })
        return scan
    }
    private func build(_ input: PackageInput, _ scan: HomeScan) throws -> PackageDraft {
        var input = input
        input.scan = scan
        return try PackageBuilder.build(input)
    }

    // MARK: Steps

    func testTheRouterComesFirstAndSpotsStayTogether() {
        var input = DemoData.input(now: now)
        input.home.routerRoom = input.data.rooms[2].id
        let rooms = input.data.rooms, full = scan(input)
        XCTAssertEqual(full.steps.map(\.task), [
            .spot(rooms[2].id, speedTest: true), .spot(rooms[0].id, speedTest: true),
            .spot(rooms[1].spots[0].id, speedTest: true), .spot(rooms[1].spots[1].id, speedTest: false),
            .spot(rooms[3].id, speedTest: true), .spot(rooms[4].id, speedTest: true), .walk,
        ])
        XCTAssertEqual(scan(input, .quick).steps.count, 6)
        // There's nowhere to walk to in one room.
        XCTAssertEqual(HomeScan(number: 1, kind: .full, rooms: [rooms[0]], routerRoom: nil, speedTests: [], warnings: [], unifi: nil, now: now).steps.count, 1)
    }

    func testDoneFailedSkippedAndRepeated() {
        var scan = scan(DemoData.input(now: now))
        XCTAssertEqual(scan.next, 0)
        let first = UUID(), second = UUID()
        scan.set(.done(first), for: 0)
        scan.set(.failed("This Mac isn't connected to Wi-Fi."), for: 1)
        scan.set(.skipped, for: 2)
        XCTAssertEqual(scan.next, 3)
        // Going back to one, and repeating another.
        scan.set(.done(second), for: 2)
        scan.set(.done(second), for: 0)
        XCTAssertEqual([scan.steps[0].state, scan.steps[2].state], [.done(second), .done(second)])
        XCTAssertFalse(scan.isComplete)
    }

    func testFinishingEarly() {
        let input = DemoData.input(now: now)
        var scan = scan(input)
        scan.set(.done(UUID()), for: 0)
        scan.finish(at: now, unifi: input.unifi[0])
        XCTAssertEqual(scan.steps.dropFirst().map(\.state), Array(repeating: .skipped, count: 6))
        XCTAssertEqual([scan.finished, scan.unifiAtEnd?.date], [now, now])
        XCTAssertNil(scan.next)
        // It's a record now.
        let before = scan
        scan.set(.done(UUID()), for: 1)
        scan.finish(at: now.addingTimeInterval(9), unifi: nil)
        XCTAssertEqual(scan, before)
    }

    func testCompleteOnlyWhenAllIsDone() {
        var scan = scan(DemoData.input(now: now))
        for index in scan.steps.indices { scan.set(.done(UUID()), for: index) }
        XCTAssertTrue(scan.isComplete)
        scan.set(.skipped, for: 2)
        XCTAssertFalse(scan.isComplete)
    }

    func testAScanWaitsForADay() {
        var scan = scan(DemoData.input(now: now))
        XCTAssertTrue(scan.canResume(at: now.addingTimeInterval(86_400 - 1)))
        XCTAssertFalse(scan.canResume(at: now.addingTimeInterval(86_400)))
        // But it can be finished.
        scan.finish(at: now.addingTimeInterval(90_000), unifi: nil)
        XCTAssertNotNil(scan.finished)
        XCTAssertFalse(scan.canResume(at: now))
    }

    func testDeletedRoomsLeaveTheScan() throws {
        var input = DemoData.input(now: now)
        var scan = scan(input)
        input.data.rooms.remove(at: 0)
        input.data.rooms[0].spots.remove(at: 1)
        XCTAssertTrue(scan.keepOnly(input.data.rooms))
        XCTAssertEqual(scan.steps.count, 5)
        XCTAssertEqual(scan.deletedSpots, 2)
        XCTAssertFalse(scan.keepOnly(input.data.rooms))
        let left = Set(input.data.places.map(\.id))
        input.data.measurements.removeAll { !left.contains($0.spotID) }
        let draft = try build(input, scan)
        XCTAssertTrue(draft.package.gaps.contains(.init(what: "2 spots", where: "home", why: "deleted after the scan started")))
        XCTAssertFalse(String(decoding: draft.json, as: UTF8.self).contains("Living room"))
    }

    func testOnlyALongRecordingCanBeAttached() {
        var scan = scan(DemoData.input(now: now))
        func watch(_ minutes: Int, _ kind: Recording.Kind = .watch) -> Recording {
            Recording(kind: kind, intervalSeconds: 5, points: (0...(minutes * 12)).map { RecordingPoint(date: now.addingTimeInterval(Double($0) * 5), sample: nil) })
        }
        XCTAssertFalse(scan.attach(watch(29)))
        XCTAssertFalse(scan.attach(watch(40, .walk)))
        XCTAssertNil(scan.watch)
        // Also after the scan.
        scan.finish(at: now, unifi: nil)
        let long = watch(31)
        XCTAssertTrue(scan.attach(long))
        XCTAssertEqual(scan.watch, long.id)
    }

    // MARK: Before it starts

    func testWarnings() {
        func warnings(otherRoute: Bool = false, hasLocation: Bool = true, joined: TimeInterval? = nil, launched: TimeInterval = -9_000) -> Set<HomeScan.Warning> {
            HomeScan.warnings(otherRoute: otherRoute, hasLocation: hasLocation, lastJoin: joined.map(now.addingTimeInterval), launched: now.addingTimeInterval(launched), now: now)
        }
        XCTAssertEqual(warnings(), [])
        XCTAssertEqual(warnings(otherRoute: true, hasLocation: false), [.otherRoute, .noLocation])
        XCTAssertEqual(warnings(joined: -599), [.justJoined])
        XCTAssertEqual(warnings(joined: -600), [])
        // It hasn't seen your Mac join, but it hasn't been watching for long either.
        XCTAssertEqual(warnings(launched: -599), [.joinTimeUnknown])
        XCTAssertEqual(warnings(launched: -600), [])
        XCTAssertEqual(warnings(joined: -30, launched: -60), [.justJoined])
    }

    func testHowLongItTakes() {
        XCTAssertEqual(HomeScan.minutes(spots: 8, speedTests: 0, hasWalk: false), 3)
        XCTAssertEqual(HomeScan.minutes(spots: 8, speedTests: 8, hasWalk: true), 13)
        XCTAssertEqual(HomeScan.minutes(spots: 1, speedTests: 0, hasWalk: false), 1)
    }

    func testTheDemoScanIsHalfway() {
        let input = DemoData.input(now: now), scan = DemoData.scan(input.data, unifi: input.unifi[0], now: now)
        XCTAssertEqual(scan.steps.map(\.state).prefix(4), [.done(measurement(input, input.data.rooms[0].id)), .done(measurement(input, input.data.rooms[1].id)), .skipped, .pending])
        XCTAssertTrue(scan.canResume(at: now))
    }

    // MARK: Files

    func testAScanSurvivesQuitting() throws {
        let input = DemoData.input(now: now)
        var scan = scan(input)
        scan.set(.done(UUID()), for: 0)
        scan.set(.failed("No answer"), for: 1)
        try store.save(scan)
        // The third was being measured when the app quit, which only the app itself knows.
        let loaded = try XCTUnwrap(store.loadScans().first)
        XCTAssertEqual(loaded, scan)
        XCTAssertEqual(loaded.next, 2)
        try Data("{".utf8).write(to: folder.appendingPathComponent("scans/\(UUID().uuidString).json"))
        XCTAssertEqual(store.loadScans(), [scan])
        try store.delete(scan: scan.id)
        XCTAssertEqual(store.loadScans(), [])
    }

    // MARK: Packages

    func testAPackageFromAScan() throws {
        let input = DemoData.input(now: now), draft = try build(input, finished(input)), p = draft.package
        XCTAssertEqual(p.scan, .init(kind: "full", startedAt: .known(p.madeAt), finishedAt: p.scan.finishedAt, warnings: .known(["on_ethernet_or_vpn"])))
        XCTAssertNotEqual(p.scan.finishedAt, .unknown)
        XCTAssertEqual(p.unifi.value?.map(\.id), ["unifi-1", "unifi-2"])
        XCTAssertNotNil(p.walk.value)
        XCTAssertFalse(p.gaps.contains { $0.what == "measurement" })
        XCTAssertTrue(p.gaps.contains(.init(what: "Drop Monitor recording", where: "home", why: "not attached to the scan")))
    }

    func testAScanUsesItsOwnMeasurements() throws {
        var input = DemoData.input(now: now)
        let finished = finished(input), office = input.data.rooms[2].id
        // Measured again after the scan, which another package is for.
        var later = input.data.measurements.last { $0.spotID == office }!
        later.id = UUID()
        later.date = now.addingTimeInterval(9_000)
        input.data.measurements.append(later)
        XCTAssertFalse(try build(input, finished).ids.values.contains(later.id.uuidString))
        XCTAssertTrue(try PackageBuilder.build(input).ids.values.contains(later.id.uuidString))
    }

    func testSkippedAndFailedStepsAreGaps() throws {
        var input = DemoData.input(now: now)
        input.data.issues = []
        var scan = scan(input)
        scan.set(.done(measurement(input, input.data.rooms[0].id)), for: 0)
        scan.set(.failed("The router 192.168.1.1 didn't answer."), for: 1)
        scan.set(.done(measurement(input, input.data.rooms[2].id)), for: 3)
        input.data.tests = [measurement(input, input.data.rooms[2].id).uuidString]
        scan.finish(at: now, unifi: nil)
        let p = try build(input, scan).package
        XCTAssertEqual(p.measurements.map(\.spot), ["spot-1a"])
        for gap in [
            ScanPackage.Gap(what: "measurement", where: "spot-2a", why: "failed: The router an IP address didn't answer."), .init(what: "measurement", where: "spot-2b", why: "skipped"),
            .init(what: "measurement", where: "spot-3a", why: "marked as a test"), .init(what: "Walk Test", where: "home", why: "skipped"), .init(what: "UniFi reading at the end", where: "home", why: "UniFi didn't answer"),
        ] { XCTAssertTrue(p.gaps.contains(gap), "\(gap)") }
    }

    func testAScanWithNothingDone() throws {
        var input = DemoData.input(now: now)
        input.data.issues = []
        input.unifi = []
        var scan = scan(input)
        scan.finish(at: now, unifi: nil)
        let p = try build(input, scan).package
        XCTAssertEqual(p.measurements, [])
        XCTAssertEqual([p.walk == .unknown, p.unifi == .unknown, p.findings == .unknown], [true, true, true])
        XCTAssertEqual(p.gaps.filter { $0.why == "skipped" }.count, 7)
    }

    /// Someone may add a room later.
    func testASpotThatWasNotPartOfTheScan() throws {
        var input = DemoData.input(now: now)
        let finished = finished(input)
        input.data.rooms.append(Room(name: "Attic"))
        XCTAssertTrue(try build(input, finished).package.gaps.contains(.init(what: "measurement", where: "spot-6a", why: "not part of this scan")))
    }
}
