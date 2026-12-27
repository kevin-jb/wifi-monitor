import XCTest
@testable import WifiCore

final class PackageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_782_000_000)
    private let zone = TimeZone(identifier: "Europe/Berlin")!

    /// The demo house with its suggestions, as the app keeps them.
    private func demo() -> PackageInput {
        var data = DemoData.data(now: now)
        var unifi = DemoData.snapshot
        unifi.date = now
        let walk = DemoData.walk(rooms: data.rooms, now: now), directory = APDirectory(snapshot: unifi)
        let earlier = data.measurements.filter { $0.date < now.addingTimeInterval(-86_400) }
        data.issues.record(Diagnosis(rooms: RoomSummary.latest(rooms: data.rooms, measurements: earlier), allRooms: data.rooms, unifi: unifi, directory: directory))
        data.issues.record(Diagnosis(rooms: RoomSummary.latest(rooms: data.rooms, measurements: data.measurements), allRooms: data.rooms, recordings: [walk], unifi: unifi, directory: directory))
        return PackageInput(data: data, recordings: [walk], unifi: [unifi], directory: directory, home: HomeProfile(), number: 7, date: now, timeZone: zone)
    }
    private func build(_ input: PackageInput) throws -> ScanPackage { try PackageBuilder.build(input).package }
    private func object(_ package: ScanPackage) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: package.json()) as? [String: Any])
    }

    // MARK: Contents

    func testTheDemoHouse() throws {
        let p = try build(demo())
        XCTAssertEqual([p.package, p.madeAt, p.scan.kind], ["package-7", "2026-06-21T02:00:00", "separate"])
        XCTAssertEqual(p.rooms.map(\.id), ["room-1", "room-2", "room-3", "room-4", "room-5"])
        XCTAssertEqual(p.rooms[1].spots, [.init(id: "spot-2a", name: .known("Table")), .init(id: "spot-2b", name: .known("Balcony door"))])
        XCTAssertEqual(p.rooms[2].spots, [.init(id: "spot-3a", name: .unknown)])
        // Rooms, then spots, then time. Two have a problem that only their earlier one shows.
        XCTAssertEqual(p.measurements.map(\.spot), ["spot-1a", "spot-1a", "spot-2a", "spot-2a", "spot-2b", "spot-3a", "spot-4a", "spot-5a"])
        XCTAssertEqual(p.measurements.map(\.id), ["m-1", "m-2", "m-3", "m-4", "m-5", "m-6", "m-7", "m-8"])
        XCTAssertEqual(p.measurements[0].measuredAt.prefix(10), "2026-06-18")
        XCTAssertEqual(p.findings.value?.first { $0.kind == "link" && $0.about == ["spot-1a"] }?.evidence, ["m-1"])
        XCTAssertEqual(p.accessPoints.map(\.name), ["Hallway", "Office"])
        XCTAssertEqual(p.accessPoints.map(\.connectedBy), [.known("cable"), .known("mesh")])

        let office = p.measurements[5]
        XCTAssertEqual([office.accessPoint, office.band, office.wifiGeneration], [.known("ap-1"), .known("5 GHz"), .known("Wi-Fi 6")])
        XCTAssertEqual(office.signalDbm.value?.typical, -73)
        XCTAssertEqual(office.heard.value?.accessPoints, [
            .init(accessPoint: "ap-2", band: "5 GHz", channel: 157, signalDbm: -46, inUse: false),
            .init(accessPoint: "ap-1", band: "5 GHz", channel: 44, signalDbm: -73, inUse: true),
        ])
        XCTAssertEqual(p.measurements[6].heard.value?.neighbours, [.init(band: "2.4 GHz", channel: 6, count: 5, strongestDbm: -66)])

        let sticky = try XCTUnwrap(p.findings.value?.first { $0.kind == "sticky" && $0.about == ["spot-3a"] })
        XCTAssertEqual([sticky.severity, sticky.band, sticky.rule], ["critical", "any", Finding.Topic.sticky.rule])
        XCTAssertEqual(sticky.evidence, ["m-6"])
        XCTAssertEqual(p.findings.value?.first { $0.kind == "sticky" && $0.about == ["spot-2a"] }?.evidence, ["walk-1"])
        XCTAssertEqual(p.findings.value?.first { $0.kind == "power" }?.about, ["ap-1"])
        XCTAssertEqual(p.findings.value?.first { $0.kind == "power" }?.evidence, ["unifi-1"])

        let walk = try XCTUnwrap(p.walk.value)
        XCTAssertEqual(walk.visits.map(\.spot), ["spot-1a", "spot-2a", "spot-3a"])
        XCTAssertEqual(walk.visits.map { $0.strongerAccessPoint.value?.map(\.accessPoint) }, [[], ["ap-2"], []])
        XCTAssertEqual(walk.visits[2].switches.map(\.late), [true])
        XCTAssertEqual(p.drops, .unknown)
        XCTAssertTrue(p.gaps.contains(.init(what: "Drop Monitor recording", where: "home", why: "not made")))
    }

    func testPlacesBelongTogether() throws {
        let p = try build(demo())
        let spots = Dictionary(uniqueKeysWithValues: p.rooms.map { ($0.id, Set($0.spots.map(\.id))) })
        for (room, spot) in p.measurements.map({ ($0.room, $0.spot) }) + (p.walk.value?.visits ?? []).map({ ($0.room, $0.spot) }) {
            XCTAssertTrue(spots[room]?.contains(spot) ?? false, spot)
            XCTAssertTrue(spot.dropLast() == room.replacingOccurrences(of: "room", with: "spot"))
        }
    }

    func testEveryIDExistsAndPointsToASavedRecord() throws {
        let input = demo(), draft = try PackageBuilder.build(input), p = draft.package
        let cited = (p.findings.value ?? []).flatMap { $0.about + $0.evidence } + p.measurements.compactMap(\.accessPoint.value) + p.history.flatMap(\.about)
        for id in cited { XCTAssertNotNil(draft.ids[id], id) }
        XCTAssertEqual(draft.ids["spot-2b"], input.data.rooms[1].spots[1].id.uuidString)
        XCTAssertEqual(draft.ids["room-2"], input.data.rooms[1].id.uuidString)
        XCTAssertEqual(draft.ids["walk-1"], input.recordings[0].id.uuidString)
        XCTAssertTrue(input.data.issues.contains { $0.id == draft.ids["finding-1"] })
        let json = String(decoding: draft.json, as: UTF8.self)
        for saved in draft.ids.values where UUID(uuidString: saved) != nil { XCTAssertFalse(json.contains(saved)) }
    }

    func testFixedAndDismissed() throws {
        var input = demo()
        let link = try XCTUnwrap(input.data.issues.firstIndex { $0.id == DemoData.fixes(input.data.rooms)[0].issue })
        let middle = now.addingTimeInterval(-86_400)
        input.data.issues[link].fixes = [.init(date: middle, note: "Moved it, then set 192.168.1.2")]
        for index in input.data.issues.indices where input.data.issues[index].id.hasPrefix("sticky") { input.data.issues[index].dismissed = now }
        let p = try build(input)
        XCTAssertFalse(try XCTUnwrap(p.findings.value).contains { $0.kind == "sticky" || ($0.kind == "link" && $0.about == ["spot-1a"]) })
        XCTAssertEqual(p.history.count, 1)
        XCTAssertEqual(p.history[0].note, .known("Moved it, then set an IP address"))
        XCTAssertEqual([p.history[0].kind, p.history[0].fixedAt], ["link", "2026-06-20T02:00:00"])
        XCTAssertEqual(p.history[0].spots.map(\.spot), ["spot-1a", "spot-2a", "spot-2b", "spot-3a", "spot-4a", "spot-5a"])
        XCTAssertEqual(p.history[0].spots[1].result, "better")
        XCTAssertFalse(p.history[0].cameBack)

        // Seen again since: it's open and its fix is still told.
        input.data.issues[link].fixes[0].date = now.addingTimeInterval(-40 * 86_400)
        let again = try build(input)
        XCTAssertTrue(again.history[0].cameBack)
        XCTAssertTrue(try XCTUnwrap(again.findings.value?.first { $0.kind == "link" && $0.about == ["spot-1a"] }).cameBack)
    }

    func testTheMeasurementBehindAnOpenFindingComesAlong() throws {
        var input = demo()
        let garage = input.data.rooms[4].id
        // The latest one was made just after joining Wi-Fi, so an older one still shows the problem.
        let last = try XCTUnwrap(input.data.measurements.lastIndex { $0.spotID == garage })
        let old = try XCTUnwrap(input.data.measurements.first { $0.spotID == garage })
        var fresh = input.data.measurements[last]
        fresh.id = UUID()
        fresh.date = now
        fresh.samples = fresh.samples.map { var s = $0; s.rssi = -50; return s }
        input.data.measurements.append(fresh)
        for index in input.data.issues.indices { input.data.issues[index].checks.removeAll { $0.source.id == input.data.measurements[last].id.uuidString } }
        let p = try build(input)
        XCTAssertEqual(p.measurements.filter { $0.spot == "spot-5a" }.count, 2)
        XCTAssertTrue(try PackageBuilder.build(input).ids.values.contains(old.id.uuidString))

        // Unless it was a test.
        input.data.tests = [old.id.uuidString]
        XCTAssertEqual(try build(input).measurements.filter { $0.spot == "spot-5a" }.count, 1)
        XCTAssertFalse(try XCTUnwrap(build(input).findings.value).contains { $0.about == ["spot-5a"] && $0.kind == "weak" })
    }

    func testTheForm() throws {
        var input = demo()
        XCTAssertEqual(try build(input).home, .init(type: .unknown, areaM2: .unknown, floors: .unknown, walls: .unknown, internetPlanMbps: .init(down: .unknown, up: .unknown), routerModel: .unknown, accessPointModels: .unknown))
        let kitchen = input.data.rooms[1].id, office = input.data.rooms[2].id
        input.home.kind = .house
        input.home.walls = .light
        input.home.areaM2 = 140
        input.home.isOwned = false
        input.home.canAddCable = false
        input.home.budget = " 300 euros "
        input.home.routerRoom = kitchen
        input.home.rooms = [office: .init(floor: "First", use: "Video calls", hasAccessPoint: true)]
        input.home.problems = [.init(text: "Calls freeze", rooms: [office, UUID()], when: "Evenings", connectionDrops: true), .init()]
        let p = try build(input)
        XCTAssertEqual([p.home.type, p.home.walls, p.limits.ownership, p.limits.budget], [.known("house"), .known("plasterboard or wood"), .known("rent"), .known("300 euros")])
        XCTAssertEqual(p.limits.newCablePossible, .known(false))
        XCTAssertEqual(p.rooms.map(\.hasRouter), [.known(false), .known(true), .known(false), .known(false), .known(false)])
        XCTAssertEqual([p.rooms[2].hasAccessPoint, p.rooms[2].hasNetworkSocket], [.known(true), .unknown])
        XCTAssertEqual(p.problems, [.init(id: "problem-1", text: .known("Calls freeze"), rooms: ["room-3"], when: .known("Evenings"), devices: .unknown, connectionDrops: true)])
        // A deleted room says nothing about the others.
        input.home.routerRoom = UUID()
        XCTAssertEqual(try build(input).rooms[0].hasRouter, .unknown)
    }

    func testDropsAndMissingTests() throws {
        var input = demo()
        var watch = Recording(kind: .watch, intervalSeconds: 5)
        for i in 0..<1500 {
            let out = i % 10 < 2
            watch.points.append(.init(date: now.addingTimeInterval(Double(i) * 5 - 9_000), sample: input.recordings[0].points[0].sample, gateway: .reply(ms: 5), internet: out ? .lost : .reply(ms: 20)))
        }
        input.recordings.append(watch)
        input.unifi = []
        input.data.measurements = input.data.measurements.filter { $0.spotID != input.data.rooms[1].spots[1].id }.map { var m = $0; m.speed = nil; m.heard = []; return m }
        let p = try build(input)
        let drops = try XCTUnwrap(p.drops.value)
        XCTAssertEqual(drops.problems.count, 100)
        XCTAssertEqual(Set(drops.problems.map(\.cause)), ["internet_down"])
        XCTAssertTrue(p.gaps.contains(.init(what: "50 older problems", where: "drops-1", why: "only the newest 100 are included")), "\(p.gaps.last!)")
        XCTAssertEqual([p.unifi == .unknown, p.measurements[0].speed == .unknown, p.measurements[0].heard == .unknown], [true, true, true])
        for gap in [ScanPackage.Gap(what: "measurement", where: "spot-2b", why: "not made"), .init(what: "speed test", where: "spot-1a", why: "not run"), .init(what: "UniFi readings", where: "home", why: "UniFi isn't connected")] {
            XCTAssertTrue(p.gaps.contains(gap), gap.what)
        }
    }

    // MARK: Format

    func testSameDataSameBytesAndBack() throws {
        let input = demo(), draft = try PackageBuilder.build(input)
        XCTAssertEqual(draft.json, try PackageBuilder.build(input).json)
        XCTAssertEqual(try ScanPackage(json: draft.json), draft.package)
        XCTAssertFalse(String(decoding: draft.json, as: UTF8.self).contains("null"))
    }

    /// Every field is always there, so a reader never has to guess why one is missing.
    func testSameFieldsInAFullAndAnEmptyPackage() throws {
        var fields: [String: Set<[String]>] = [:]
        func walk(_ value: Any, _ path: String) {
            if let object = value as? [String: Any] {
                fields[path, default: []].insert(object.keys.sorted())
                for (key, value) in object { walk(value, path + "/" + key) }
            }
            if let list = value as? [Any] { for item in list { walk(item, path + "[]") } }
        }
        try walk(object(build(demo())), "")
        let empty = PackageInput(data: SavedData(), recordings: [], unifi: [], directory: APDirectory(), home: HomeProfile(), number: 1, date: now, timeZone: zone)
        try walk(object(build(empty)), "")
        XCTAssertGreaterThan(fields.count, 25)
        for (path, sets) in fields { XCTAssertEqual(sets.count, 1, path) }
        XCTAssertEqual(try build(empty).findings, .unknown)
    }

    func testAPackageFromAnotherVersionStillOpens() throws {
        var json = try object(build(demo()))
        json["walk"] = nil
        json["something_new"] = 1
        XCTAssertEqual(try ScanPackage(json: JSONSerialization.data(withJSONObject: json)).walk, .unknown)
    }

    func testABusyHomeStaysUnder100KB() throws {
        let input = DemoData.largeHome(now: now), draft = try PackageBuilder.build(input)
        XCTAssertEqual(draft.package.rooms.count, 10)
        XCTAssertEqual(draft.package.drops.value?.problems.count, 100)
        XCTAssertGreaterThan(draft.json.count, 40_000)
        XCTAssertLessThan(draft.json.count, 100_000)
        XCTAssertFalse(draft.isLarge)
    }

    // MARK: Privacy

    /// Marked secrets in every field that could hold one.
    func testNothingSecretGetsOut() throws {
        var input = demo()
        let secrets = ["SECRETNET", "SECRETNEIGHBOUR", "SECRETSITE", "203.0.113.77", "2001:db8:5ec:237::1", "5e:c2:e7:00:10:02", "5e:c2", "00:10:0", "e7:00", "5EC2E7001002", "SECRETID", "SECRETMODE"]
        let own = "5e:c2:e7:00:10:02", all = "SECRETNET via 203.0.113.77, 2001:db8:5ec:237::1, 5E-C2-E7-00-10-02 or 5EC2E7001002 near SECRETNEIGHBOUR"
        func link(_ s: WifiSample) -> WifiSample { var s = s; s.ssid = "SECRETNET"; s.bssid = own; return s }
        func heard(_ h: HeardNetwork) -> HeardNetwork { var h = h; h.ssid = h.ssid == DemoData.ssid ? "SECRETNET" : "SECRETNEIGHBOUR"; return h }
        for i in input.data.measurements.indices {
            input.data.measurements[i].samples = input.data.measurements[i].samples.map(link)
            input.data.measurements[i].heard = input.data.measurements[i].heard.map(heard)
            input.data.measurements[i].gatewayPing?.host = "203.0.113.77"
            input.data.measurements[i].internetPing?.host = "203.0.113.77"
            input.data.measurements[i].problems = ["The router 203.0.113.77 didn't answer."]
        }
        for i in input.recordings.indices {
            for p in input.recordings[i].points.indices { input.recordings[i].points[p].sample = input.recordings[i].points[p].sample.map(link) }
            input.recordings[i].scans = input.recordings[i].scans?.map { var s = $0; s.link = link(s.link); s.heard = s.heard.map(heard); return s }
        }
        input.unifi[0].siteName = "SECRETSITE"
        input.unifi[0].accessPoints[0].id = "SECRETID"
        input.unifi[0].accessPoints[0].name = "Hall 5E:C2:E7:00:10:02"
        input.unifi[0].accessPoints[0].model = "U6 203.0.113.77"
        input.unifi[0].accessPoints[0].radios[0].powerMode = "SECRETMODE"
        input.unifi[0].accessPoints[1].name = ""
        input.directory = APDirectory(snapshot: input.unifi[0])
        input.data.rooms[0].name = "Room 203.0.113.77"
        input.data.rooms[1].spots[0].name = "Spot 5E:C2:E7:00:10:02"
        for i in input.data.issues.indices { input.data.issues[i].fixes = [.init(date: now.addingTimeInterval(-86_400), note: all)] }
        input.home.routerModel = "Box 203.0.113.77"
        input.home.accessPointModels = "U6 at 203.0.113.77"
        input.home.budget = all
        input.home.mustStay = all
        input.home.rooms = [input.data.rooms[0].id: .init(floor: all, use: all)]
        input.home.problems = [.init(text: all, when: all, devices: all)]
        for hides in [false, true] {
            input.hidesNames = hides
            let draft = try PackageBuilder.build(input), json = String(decoding: draft.json, as: UTF8.self)
            for secret in secrets { XCTAssertFalse(json.localizedCaseInsensitiveContains(secret), "\(secret) \(hides)") }
            XCTAssertTrue(json.contains("Home network via an IP address, an IP address, a hardware address or a hardware address near a neighbour's network"))
            XCTAssertTrue(draft.replaced.contains(.init(old: "SECRETNET", new: "Home network")))
        }
    }

    /// The app's own advice names two public servers, and that must not be mistaken for a leak.
    func testDNSAdviceDoesNotGetInTheWay() throws {
        var input = demo()
        for i in input.data.measurements.indices { input.data.measurements[i].dns = PingResult(host: "dns", sent: 3, received: 0, timesMs: []) }
        input.data.issues.record(Diagnosis(rooms: RoomSummary.latest(rooms: input.data.rooms, measurements: input.data.measurements)))
        XCTAssertTrue(try XCTUnwrap(build(input).findings.value).contains { $0.kind == "dns" })
    }

    func testHiddenNames() throws {
        var input = demo()
        input.hidesNames = true
        input.home.problems = [.init(text: "No Wi-Fi in the garage, and the Hallway one is loud at the balcony door")]
        let p = try build(input), json = String(decoding: try p.json(), as: UTF8.self)
        XCTAssertEqual(p.rooms.map(\.name), ["Room 1", "Room 2", "Room 3", "Room 4", "Room 5"])
        XCTAssertEqual(p.rooms[1].spots.map(\.name), [.known("spot A"), .known("spot B")])
        XCTAssertEqual(p.accessPoints.map(\.name), ["Access point A", "Access point B"])
        XCTAssertEqual(p.problems[0].text, .known("No Wi-Fi in the Room 5, and the Access point A one is loud at the Room 2 (spot B)"))
        for name in ["Kitchen", "Garage", "Balcony", "Hallway", "Office", "Bedroom"] { XCTAssertFalse(json.localizedCaseInsensitiveContains(name), name) }
    }
}
