import XCTest
@testable import WifiCore

final class RecheckTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_782_000_000)

    private func fix(_ fields: String) throws -> AgentReply.Fix { try AgentReply.read(#"{"fixes": [{"title": "T", \#(fields)}]}"#).get().fixes[0] }

    func testTheSpotsAFixIsAbout() throws {
        let input = DemoData.input(now: now), rooms = input.data.rooms
        let lookup = PackageLookup(SavedPackage(number: 1, draft: try PackageBuilder.build(input)), rooms: rooms, issues: [])
        // A room stands for all its spots.
        XCTAssertEqual(lookup.spots(try fix(#""places": ["room-2", "spot-3a", "room-99"], "evidence": ["m-7"]"#)), Set(rooms[1].spots.map(\.id) + [rooms[2].id]))
        // Without places, what it's based on says where.
        XCTAssertEqual(lookup.spots(try fix(#""evidence": ["m-7", "finding-3", "visit-1", "walk-1", "ap-1"]"#)), [rooms[4].id, rooms[2].id, rooms[0].id])
        XCTAssertEqual(lookup.spots(try fix(#""evidence": ["unifi-1"]"#)), [])
        // A deleted room can't be measured again.
        let later = PackageLookup(SavedPackage(number: 1, draft: try PackageBuilder.build(input)), rooms: Array(rooms.dropFirst(3)), issues: [])
        XCTAssertEqual(later.spots(try fix(#""places": ["room-2", "room-4"]"#)), [rooms[3].id])
    }

    func testOnlySpotsThatCanBeComparedAreMeasuredAgain() throws {
        var data = DemoData.input(now: now).data
        let office = data.rooms[2].id, garage = data.rooms[4].id, fixed = now.addingTimeInterval(60)
        XCTAssertEqual(HomeScan.recheck([office, garage], after: fixed, in: data).spots, [office, garage])
        // The garage was never measured before the fix.
        data.measurements.removeAll { $0.spotID == garage }
        XCTAssertEqual(HomeScan.recheck([office, garage], after: fixed, in: data).spots, [office])
        // A test doesn't count.
        data.tests = Set(data.measurements.filter { $0.spotID == office }.map(\.id.uuidString))
        let others = Set(data.places.map(\.id)).subtracting([office, garage])
        XCTAssertEqual(HomeScan.recheck([office, garage], after: fixed, in: data).spots, others)
        XCTAssertEqual(HomeScan.recheck([], after: fixed, in: data).spots, others)
        XCTAssertEqual(HomeScan.recheck([], after: .distantPast, in: data).spots, [])
    }

    /// The score includes the download speed, so both sides need one.
    func testTheSpeedIsTestedWhereItWasBefore() throws {
        var data = DemoData.input(now: now).data
        let office = data.rooms[2].id, bedroom = data.rooms[3].id
        for index in data.measurements.indices where data.measurements[index].spotID == office { data.measurements[index].speed = nil }
        let recheck = HomeScan.recheck([office, bedroom], after: now.addingTimeInterval(60), in: data)
        XCTAssertEqual(recheck.speedTests, [bedroom])

        let scan = HomeScan(number: 4, kind: .recheck, rooms: data.rooms, routerRoom: nil, speedTests: recheck.speedTests, only: recheck.spots, warnings: [], unifi: nil, fix: now, now: now)
        XCTAssertEqual(scan.steps.map(\.task), [.spot(office, speedTest: false), .spot(bedroom, speedTest: true)])
        XCTAssertEqual(scan.fix, now)
        XCTAssertEqual(try JSONDecoder().decode(HomeScan.self, from: JSONEncoder().encode(scan)), scan)
    }

    func testWaitingAfterJoining() {
        XCTAssertNil(HomeScan.waitEnds(lastJoin: nil, now: now))
        XCTAssertEqual(HomeScan.waitEnds(lastJoin: now.addingTimeInterval(-60), now: now), now.addingTimeInterval(540))
        XCTAssertEqual(HomeScan.waitEnds(lastJoin: now.addingTimeInterval(-599), now: now), now.addingTimeInterval(1))
        XCTAssertNil(HomeScan.waitEnds(lastJoin: now.addingTimeInterval(-600), now: now))
    }

    /// Measured at the moment the wait is over, it's compared.
    func testTheWaitIsLongEnough() {
        var data = SavedData()
        let room = Room(name: "Office"), fixed = now
        data.rooms = [room]
        func measurement(_ date: Date, joined: Date?) -> RoomMeasurement {
            var m = RoomMeasurement(spotID: room.id, date: date, samples: DemoData.input(now: now).data.measurements[0].samples)
            m.afterReconnect = joined.map { HomeScan.waitEnds(lastJoin: $0, now: date) != nil }
            return m
        }
        let joined = fixed.addingTimeInterval(30), ready = HomeScan.waitEnds(lastJoin: joined, now: joined)!
        data.measurements = [measurement(fixed.addingTimeInterval(-500), joined: nil), measurement(ready.addingTimeInterval(-1), joined: joined)]
        XCTAssertEqual(RoomComparison.around(fixed, rooms: data.rooms, measurements: data.measurements, tests: []), [])
        data.measurements.append(measurement(ready, joined: joined))
        XCTAssertEqual(RoomComparison.around(fixed, rooms: data.rooms, measurements: data.measurements, tests: []).map(\.verdict), [.same])
    }
}
