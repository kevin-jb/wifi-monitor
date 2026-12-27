import XCTest
@testable import WifiCore

private let hall = "02:00:00:00:10:02", office = "02:00:00:00:20:02"

final class DiagnosisTests: XCTestCase {
    private func summary(_ name: String = "Room", rssi: Int = -55, noise: Int = -93, rate: Double = 800, bssid: String = hall,
                         channel: Int = 44, band: Band = .ghz5, width: Int = 80, down: Double? = nil, rpm: Double? = nil,
                         gateway: PingResult? = nil, internet: PingResult? = nil, heard: [HeardNetwork] = [], otherRoute: Bool = false) -> RoomSummary {
        let room = Room(name: name)
        let sample = WifiSample(date: Date(), ssid: "Home", bssid: bssid, rssi: rssi, noise: noise, txRateMbps: rate, channel: channel, band: band, widthMHz: width)
        let m = RoomMeasurement(spotID: room.id, date: Date(), samples: [sample, sample, sample], gatewayPing: gateway, internetPing: internet,
                                speed: down.map { SpeedResult(downMbps: $0, upMbps: 20, responsivenessRPM: rpm) }, heard: heard, otherRouteActive: otherRoute)
        return RoomSummary(place: room.places[0], measurement: m, bestDownMbps: down)!
    }
    private func ping(lost: Int = 0, ms: Double = 4) -> PingResult {
        PingResult(host: "h", sent: 50, received: 50 - lost, timesMs: Array(repeating: ms, count: 50 - lost))
    }
    private func ids(_ rooms: [RoomSummary], recordings: [Recording] = [], unifi: UniFiSnapshot? = nil) -> [String] {
        Diagnosis(rooms: rooms, recordings: recordings, unifi: unifi).findings().map { finding in
            rooms.reduce(finding.id) { $0.replacingOccurrences(of: "-\($1.id)", with: "") }
        }
    }

    func testHealthyRoomsProduceNoFindings() {
        XCTAssertEqual(ids([summary("A", down: 400, rpm: 900, gateway: ping(), internet: ping()),
                            summary("B", rssi: -62, down: 390, rpm: 900, gateway: ping(), internet: ping())]), [])
        XCTAssertEqual(ids([]), [])
    }

    func testWeakSignalAndDeadSpot() {
        XCTAssertEqual(ids([summary(rssi: -72)]), ["weak"])
        let dead = Diagnosis(rooms: [summary(rssi: -80)]).findings()
        XCTAssertEqual(dead.first?.severity, .critical)
    }

    func testStickyReplacesWeakSignalWhenABetterAccessPointExists() {
        let better = HeardNetwork(ssid: "Home", bssid: office, rssi: -50, channel: 157, band: .ghz5)
        XCTAssertEqual(ids([summary(rssi: -74, heard: [better])]), ["sticky"])
    }

    func testStickyIgnoresSameAPOtherNetworksAndLowerBand() {
        let heard = [
            HeardNetwork(ssid: "Home", bssid: "06:00:00:00:10:09", rssi: -50, channel: 157, band: .ghz5),
            HeardNetwork(ssid: "Other", bssid: office, rssi: -40, channel: 157, band: .ghz5),
            HeardNetwork(ssid: "Home", bssid: office, rssi: -40, channel: 1, band: .ghz2),
        ]
        XCTAssertEqual(ids([summary(rssi: -74, heard: heard)]), ["weak"])
    }

    func testStuckOn24GHz() {
        let fast = HeardNetwork(ssid: "Home", bssid: hall, rssi: -62, channel: 44, band: .ghz5)
        XCTAssertEqual(ids([summary(bssid: "02:00:00:00:10:01", channel: 6, band: .ghz2, width: 20, heard: [fast])]), ["band"])
    }

    func testNoise() { XCTAssertEqual(ids([summary(rssi: -65, noise: -80)]), ["noise"]) }

    func testCrowdedChannelCountsAccessPointsNotNetworks() {
        // Three networks from one neighbour are one access point.
        let single = (0..<3).map { HeardNetwork(ssid: "N\($0)", bssid: "1\($0):22:33:44:55:0\($0)", rssi: -60, channel: 36, band: .ghz5, widthMHz: 80) }
        XCTAssertEqual(ids([summary(heard: single)]), [])
        let several = (0..<3).map { HeardNetwork(ssid: "N\($0)", bssid: "10:2\($0):33:44:55:00", rssi: -60, channel: 36, band: .ghz5, widthMHz: 80) }
        XCTAssertEqual(ids([summary(heard: several), summary(width: 40, heard: several)]), ["crowded-5 GHz-44-40", "crowded-5 GHz-44-80"])
    }

    func testCrowdedChannelAdviceNamesItsBand() {
        let several = (0..<3).map { HeardNetwork(ssid: "N", bssid: "10:2\($0):33:44:55:00", rssi: -60, channel: 37, band: .ghz6, widthMHz: 20) }
        let found = Diagnosis(rooms: [summary(channel: 37, band: .ghz6, width: 20, heard: several)]).findings()
        XCTAssertEqual(found.first?.suggestions.first, "Move to another 6 GHz channel.")
    }

    func testOwnAccessPointsOverlap() {
        let own = HeardNetwork(ssid: "Home", bssid: office, rssi: -60, channel: 36, band: .ghz5, widthMHz: 80)
        let found = ids([summary(heard: [own])])
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found[0].hasPrefix("own-overlap"))
    }

    func testLossIsBlamedOnTheRightSide() {
        XCTAssertEqual(ids([summary(gateway: ping(lost: 3), internet: ping(lost: 3))]), ["link"])
        XCTAssertEqual(ids([summary(gateway: ping(), internet: ping(lost: 3))]), ["internet-loss"])
    }

    func testSlowRoomAndInternetLimit() {
        XCTAssertEqual(ids([summary("A", down: 400), summary("B", down: 100)]), ["slow"])
        XCTAssertEqual(ids([summary("A", down: 100), summary("B", down: 95)]), ["internet-limit"])
        XCTAssertEqual(ids([summary("A", down: 100, otherRoute: true), summary("B", down: 95, otherRoute: true)]), [])
    }

    func testBufferbloat() { XCTAssertEqual(ids([summary(down: 400, rpm: 120)]), ["bufferbloat"]) }

    func testUniFiFindingsAndOrder() {
        let snapshot = UniFiSnapshot(date: Date(), siteName: "s", accessPoints: [
            AccessPoint(id: "1", name: "Loft", firmwareUpdatable: true, radios: [.init(band: .ghz5, retriesPercent: 25, utilizationPercent: 70)]),
            AccessPoint(id: "2", name: "Shed", online: false),
        ])
        XCTAssertEqual(ids([], unifi: snapshot), ["offline-2", "busy-1-5 GHz", "retries-1-5 GHz", "firmware-1"])
    }

    func testDemoHouse() {
        let data = DemoData.data()
        let rooms = RoomSummary.latest(rooms: data.rooms, measurements: data.measurements)
        XCTAssertEqual(rooms.map(\.place.name), ["Living room", "Kitchen (Table)", "Kitchen (Balcony door)", "Office", "Bedroom", "Garage"])
        XCTAssertEqual(rooms.first?.grade, .good)
        XCTAssertEqual(rooms.last?.grade, .poor)
        let found = ids(rooms, recordings: [DemoData.walk(rooms: data.rooms)], unifi: DemoData.snapshot)
        for expected in ["sticky", "weak", "band", "late-roam", "roam-gap", "crowded-2.4 GHz-6-20", "mesh-ap-office"] {
            XCTAssertTrue(found.contains(expected), "missing \(expected) in \(found)")
        }
        var issues: [Issue] = []
        issues.record(Diagnosis(rooms: rooms))
        let report = Report.markdown(rooms: rooms, issues: issues.states(tests: []), recordings: [DemoData.walk(rooms: data.rooms)], directory: APDirectory(snapshot: DemoData.snapshot))
        XCTAssertTrue(report.contains("| Garage |"))
        XCTAssertFalse(report.contains(hall))
        XCTAssertFalse(report.contains("Neighbour"))
    }

    func testWorseConditionsNeverScoreHigher() {
        let strong = RoomSummary.score(rssi: -50, ping: ping(), down: 400, bestDown: 400)
        XCTAssertEqual(strong, 100)
        var last = 101
        for rssi in stride(from: -45, through: -95, by: -5) {
            let score = RoomSummary.score(rssi: rssi, ping: ping(), down: nil, bestDown: nil)
            XCTAssertLessThanOrEqual(score, last)
            last = score
        }
        XCTAssertLessThanOrEqual(RoomSummary.score(rssi: -45, ping: ping(lost: 5), down: 400, bestDown: 400), 55)
    }

    func testRoomRoaming() {
        func roaming(_ heard: [HeardNetwork]) -> RoomRoaming? { RoomRoaming(room: summary(rssi: -74, heard: heard), directory: APDirectory(learned: [office: "Office"])) }
        func ap(_ bssid: String?, _ rssi: Int, ssid: String? = "Home", band: Band = .ghz5) -> HeardNetwork {
            HeardNetwork(ssid: ssid, bssid: bssid, rssi: rssi, channel: 157, band: band)
        }
        XCTAssertEqual(roaming([ap(hall, -74), ap(office, -50)]), .stronger(name: "Office", difference: 24))
        XCTAssertEqual(roaming([ap(hall, -74), ap(office, -68)]), .fine)
        XCTAssertEqual(roaming([ap(hall, -74), ap(office, -50, band: .ghz2)]), .fine)
        XCTAssertEqual(roaming([]), nil)
        XCTAssertEqual(roaming([ap(nil, -50, ssid: nil)]), nil)
    }
}

final class RecordingTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private func point(_ t: Double, bssid: String? = hall, rssi: Int = -55, ssid: String = "Home", gateway: Probe = .reply(ms: 3), internet: Probe = .reply(ms: 15)) -> RecordingPoint {
        let date = t0.addingTimeInterval(t)
        return RecordingPoint(date: date, sample: bssid.map { WifiSample(date: date, ssid: ssid, bssid: $0, rssi: rssi) }, gateway: gateway, internet: internet)
    }
    private func events(_ points: [RecordingPoint], interval: Double = 1) -> [RecordingEvent.Kind] {
        RecordingAnalysis.events(in: Recording(kind: .watch, intervalSeconds: interval, points: points)).map(\.kind)
    }

    func testLateRoam() throws {
        let points = (0..<5).map { point(Double($0), rssi: -79) } + (5..<10).map { point(Double($0), bssid: office, rssi: -50) }
        guard case .roam(let roam) = try XCTUnwrap(events(points).first) else { return XCTFail("no roam") }
        XCTAssertTrue(roam.wasLate)
        XCTAssertEqual(roam.rssiBefore, -79)
        XCTAssertEqual(roam.rssiAfter, -50)
    }

    func testBandChangeIsNotBetweenAccessPoints() throws {
        guard case .roam(let roam) = try XCTUnwrap(events([point(0), point(1, bssid: "02:00:00:00:10:01")]).first) else { return XCTFail("no roam") }
        XCTAssertFalse(roam.betweenAccessPoints)
    }

    func testNetworkSwitchIsNotARoam() {
        XCTAssertEqual(events([point(0), point(1, bssid: office, ssid: "Cafe")]), [])
    }

    func testOutageKinds() {
        XCTAssertEqual(events([point(0), point(1, gateway: .lost, internet: .lost), point(2)]), [], "a single lost ping is normal")
        XCTAssertEqual(events([point(0), point(1, gateway: .lost, internet: .lost), point(2, gateway: .lost, internet: .lost), point(3)]), [.routerUnreachable])
        XCTAssertEqual(events([point(0), point(1, internet: .lost), point(2, internet: .lost)]), [.internetDown])
        XCTAssertEqual(events([point(0), point(1, bssid: nil, gateway: .notRun, internet: .notRun), point(2)]), [.disconnected])
        for silent in [Probe.notRun, .lost] {
            XCTAssertEqual(events([point(0, gateway: silent), point(1, gateway: silent, internet: .lost), point(2, gateway: silent, internet: .lost)]),
                           [.unexplainedOutage], "a router that never answers can't be blamed")
        }
        XCTAssertEqual(events([point(0, gateway: .lost), point(1, gateway: .lost)]), [], "the internet answered, so the router is only ignoring pings")
    }

    func testOutageWithoutARouterAddress() {
        XCTAssertEqual(events([point(0), point(1, gateway: .notRun, internet: .lost), point(2, gateway: .notRun, internet: .lost), point(3)]), [.routerUnreachable])
        XCTAssertEqual(events([point(0), point(1, gateway: .notRun, internet: .notRun), point(2, gateway: .notRun, internet: .notRun)]), [], "a scan pauses both tests")
    }

    func testSleepIsNotAnOutageOrRoam() {
        XCTAssertEqual(events([point(0), point(3600, bssid: office)]), [])
    }
}

final class StoreTests: XCTestCase {
    func testRoundTripAndCorruptFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = Store(folder: folder)
        XCTAssertEqual(try store.load(), SavedData())
        let data = DemoData.data()
        try store.save(data)
        XCTAssertEqual(try store.load(), data)
        let walk = DemoData.walk(rooms: data.rooms)
        try store.save(walk)
        XCTAssertEqual(store.loadRecordings(), [walk])
        try store.delete(recording: walk.id)
        XCTAssertEqual(store.loadRecordings(), [])
        XCTAssertThrowsError(try store.delete(recording: walk.id)) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileNoSuchFile) }
        try Data("{".utf8).write(to: folder.appendingPathComponent("data.json"))
        XCTAssertThrowsError(try store.load())
    }

    func testWalkIsSplitByRoom() throws {
        let kitchen = UUID(), bedroom = UUID(), start = Date(timeIntervalSince1970: 0)
        func at(_ second: Double) -> Date { start.addingTimeInterval(second) }
        func link(_ rssi: Int, _ bssid: String, _ second: Double) -> WifiSample {
            WifiSample(date: at(second), ssid: "Home", bssid: bssid, rssi: rssi, channel: 44, band: .ghz5)
        }
        let steps: [(room: UUID?, rssi: Int?, bssid: String)] = [
            (nil, -40, hall), (kitchen, -50, hall), (kitchen, -60, hall), (bedroom, -70, hall), (bedroom, -72, hall), (bedroom, -52, office),
            (nil, -45, office), (kitchen, -55, hall), (kitchen, nil, hall),
        ]
        var walk = Recording(kind: .walk, intervalSeconds: 1, points: steps.enumerated().map { i, step in
            RecordingPoint(date: at(Double(i)), sample: step.rssi.map { link($0, step.bssid, Double(i)) }, spotID: step.room)
        })
        walk.scans = [RoomScan(date: at(4), spotID: bedroom, link: link(-72, hall, 4), heard: [])]
        let visits = RecordingAnalysis.visits(in: walk, events: RecordingAnalysis.events(in: walk))
        XCTAssertEqual(visits.map(\.spotID), [kitchen, bedroom, kitchen])
        XCTAssertEqual(visits.map(\.start), [at(1), at(3), at(7)])
        XCTAssertEqual(visits.map(\.end), [at(3), at(6), at(8)])
        XCTAssertEqual(visits.map(\.typical), [-55, -70, -55])
        XCTAssertEqual(visits.map(\.weakest), [-60, -72, -55])
        XCTAssertEqual(visits.map(\.lastBSSID), [hall, office, hall])
        XCTAssertEqual(visits.map { $0.switches.map(\.after) }, [[], [2], [0]])
        XCTAssertEqual(visits.map { $0.scan != nil }, [false, true, false])

        // Recordings from before scans existed must still open.
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(walk)) as! [String: Any]
        let old = try JSONSerialization.data(withJSONObject: encoded.filter { $0.key != "scans" })
        XCTAssertEqual(try JSONDecoder().decode(Recording.self, from: old).scans, nil)
    }

    func testScanListsOwnAccessPointsOnly() {
        let snapshot = UniFiSnapshot(date: Date(), siteName: "Home", accessPoints: [
            AccessPoint(id: "h", name: "Hall", model: nil, mac: "02:00:00:00:10:00", radios: [], bssids: [hall], wirelessUplink: false),
            AccessPoint(id: "o", name: "Office", model: nil, mac: "02:00:00:00:20:00", radios: [], bssids: [office], wirelessUplink: false),
            AccessPoint(id: "g", name: "Garage", model: nil, mac: "02:00:00:00:30:00", radios: [], bssids: [], wirelessUplink: false),
        ], thisMacAccessPointID: nil, thisMacSignalAtAP: nil, hasExtendedStats: false)
        let link = WifiSample(date: Date(), ssid: "Home", bssid: hall, rssi: -70, channel: 44, band: .ghz5)
        var scan = AccessPointScan(date: Date(), heard: [
            HeardNetwork(ssid: "Home", bssid: office, rssi: -52, channel: 157, band: .ghz5),
            HeardNetwork(ssid: "Guest", bssid: "06:00:00:00:20:03", rssi: -50, channel: 157, band: .ghz5),
            HeardNetwork(ssid: "Next door", bssid: "0a:11:22:33:44:55", rssi: -40, channel: 44, band: .ghz5),
            HeardNetwork(ssid: nil, bssid: nil, rssi: -30, channel: 44, band: .ghz5),
        ], link: link)
        let directory = APDirectory(snapshot: snapshot)
        let radios = scan.radios(directory: directory)
        XCTAssertEqual(radios.map(\.name), ["Office", "Hall"]) // The scan missed Hall, which is in use.
        XCTAssertEqual(radios.map(\.rssi), [-50, -70])
        XCTAssertEqual(radios.map(\.isInUse), [false, true])
        XCTAssertEqual(scan.notHeard(snapshot: snapshot, directory: directory).map(\.name), ["Garage"])

        // An access point that can't be named could be the garage.
        scan.heard.append(HeardNetwork(ssid: "Home", bssid: "02:aa:bb:cc:dd:01", rssi: -80, channel: 36, band: .ghz5))
        XCTAssertEqual(scan.notHeard(snapshot: snapshot, directory: directory).map(\.name), [])

        // Without Location permission every name is hidden, which must not look like a match.
        scan.link.ssid = nil
        scan.link.bssid = nil
        scan.heard = [HeardNetwork(ssid: nil, bssid: nil, rssi: -50, channel: 44, band: .ghz5)]
        XCTAssertEqual(scan.radios(directory: directory).count, 0)
    }
}
