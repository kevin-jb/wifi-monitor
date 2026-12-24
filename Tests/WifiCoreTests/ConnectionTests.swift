import XCTest
@testable import WifiCore

/// Trouble that shows only over time, and telling whose trouble it is.
final class ConnectionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let router = Probe.reply(ms: 4), internet = Probe.reply(ms: 15)

    private func watch(minutes: Double = 60, kind: Recording.Kind = .watch, day: Double = 0, rssi: Int = -55, _ change: (Int, inout RecordingPoint) -> Void = { _, _ in }) -> Recording {
        Recording(kind: kind, intervalSeconds: 5, points: (0..<Int(minutes * 12)).map { n in
            let date = t0.addingTimeInterval(day * 86_400 + Double(n) * 5)
            var point = RecordingPoint(date: date, sample: WifiSample(date: date, ssid: "Home", bssid: "02:00:00:00:10:02", rssi: rssi),
                                       gateway: router, internet: internet, secondInternet: internet, dns: .reply(ms: 12))
            change(n, &point)
            return point
        })
    }
    private func lose(_ point: inout RecordingPoint) {
        (point.gateway, point.internet, point.secondInternet, point.web, point.dns) = (.lost, .lost, .lost, .lost, .lost)
    }
    private func kinds(_ recording: Recording) -> [RecordingEvent.Kind] { RecordingAnalysis.events(in: recording).map(\.kind) }
    private func findings(_ recording: Recording) -> [Finding] { Diagnosis(rooms: [], recordings: [recording]).findings() }
    private func loss(_ percent: Double, _ side: RecordingEvent.Degraded.Side) -> RecordingEvent.Kind { .degraded(.init(side: side, problem: .patchy(lossPercent: percent))) }
    private func delay(_ ms: Double, _ side: RecordingEvent.Degraded.Side) -> RecordingEvent.Kind { .degraded(.init(side: side, problem: .slow(delayMs: ms))) }

    // MARK: Slow or patchy

    func testScatteredLossIsPatchyWifi() throws {
        let hour = watch { n, point in if n % 5 == 0 { lose(&point) } }
        let events = RecordingAnalysis.events(in: hour)
        XCTAssertEqual(events.map(\.kind), [loss(20, .wifi)])
        XCTAssertEqual(events.first?.duration, 3600)
        let found = findings(hour)
        XCTAssertEqual(found.map(\.id), ["patchy-wifi"])
        XCTAssertEqual(found.first?.severity, .warning)
        XCTAssertTrue(try XCTUnwrap(found.first).evidence.contains("20%"))
    }

    func testSlowWifi() {
        let hour = watch { _, point in (point.gateway, point.internet, point.secondInternet) = (.reply(ms: 800), .reply(ms: 812), .reply(ms: 815)) }
        XCTAssertEqual(kinds(hour), [delay(800, .wifi)])
        XCTAssertEqual(findings(hour).map(\.id), ["delayed-wifi"])
    }

    func testOneMildStretchIsListedButIsNoSuggestion() {
        let mild = watch { n, point in if n < 4 * 15, n % 15 == 0 { lose(&point) } }
        XCTAssertEqual(kinds(mild).count, 1)
        XCTAssertEqual(findings(mild), [])
        let bad = watch { n, point in if n < 60, n % 5 == 0 { lose(&point) } }
        XCTAssertEqual(findings(bad).map(\.id), ["patchy-wifi"])
    }

    func testBothPatchyAndSlowIsReportedAsPatchy() {
        XCTAssertEqual(kinds(watch { n, point in
            (point.gateway, point.internet, point.secondInternet) = (.reply(ms: 800), .reply(ms: 812), .reply(ms: 815))
            if n % 5 == 0 { lose(&point) }
        }), [loss(20, .wifi)])
    }

    func testAnIdleMacAnsweringLateIsFine() {
        XCTAssertEqual(kinds(watch { _, point in (point.gateway, point.internet, point.secondInternet) = (.reply(ms: 60), .reply(ms: 75), .reply(ms: 75)) }), [])
    }

    func testARouterThatNeglectsPingsIsNotPatchyWifi() {
        XCTAssertEqual(kinds(watch { n, point in if n % 5 == 0 { point.gateway = .lost } }), [], "everything beyond it answered, over the same Wi-Fi")
        XCTAssertEqual(kinds(watch { _, point in point.gateway = .reply(ms: 300) }), [])
    }

    func testInternetSide() {
        let patchy = watch { n, point in if n % 5 == 0 { (point.internet, point.secondInternet, point.web) = (.lost, .lost, .lost) } }
        XCTAssertEqual(kinds(patchy), [loss(20, .internet)])
        XCTAssertEqual(findings(patchy).map(\.id), ["patchy-internet"])
        let slow = watch { _, point in (point.internet, point.secondInternet) = (.reply(ms: 304), .reply(ms: 324)) }
        XCTAssertEqual(kinds(slow), [delay(300, .internet)])
        XCTAssertEqual(findings(slow).map(\.id), ["delayed-internet"])
    }

    func testOneServersTroubleIsNobodysFault() {
        XCTAssertEqual(kinds(watch { n, point in if n % 5 == 0 { point.internet = .lost } }), [])
        XCTAssertEqual(kinds(watch { _, point in point.internet = .lost }), [], "1.1.1.1 never answers, 9.9.9.9 does")
        XCTAssertEqual(kinds(watch { _, point in (point.internet, point.secondInternet, point.web) = (.lost, .lost, .reply(ms: 20)) }), [], "pings are blocked")
    }

    func testUnknownSideWhenTheRouterNeverAnswers() {
        for silent in [Probe.notRun, .lost] {
            let patchy = watch { n, point in
                point.gateway = silent
                if n % 5 == 0 { (point.internet, point.secondInternet, point.web) = (.lost, .lost, .lost) }
            }
            XCTAssertEqual(kinds(patchy), [loss(20, .unknown)])
            XCTAssertEqual(findings(patchy).map(\.id), ["patchy-unknown"])
            XCTAssertEqual(kinds(watch { _, point in (point.gateway, point.internet, point.secondInternet) = (silent, .reply(ms: 400), .reply(ms: 400)) }), [delay(400, .unknown)])
        }
    }

    func testWalksAreNeverDegraded() {
        XCTAssertEqual(kinds(watch(kind: .walk) { n, point in if n % 5 == 0 { lose(&point) } }), [])
    }

    func testAnOutageIsNotAlsoPatchy() {
        XCTAssertEqual(kinds(watch { n, point in if (100..<125).contains(n) { lose(&point) } }), [.routerUnreachable])
        XCTAssertEqual(kinds(watch { n, point in if (100..<125).contains(n) { (point.internet, point.secondInternet, point.web) = (.lost, .lost, .lost) } }), [.internetDown])
    }

    func testStretches() {
        func lossy(_ minutes: Double, _ range: Range<Int>) -> Recording { watch(minutes: minutes) { n, point in if range.contains(n), n % 5 == 0 { lose(&point) } } }
        XCTAssertEqual(kinds(lossy(2, 0..<24)), [], "too short to judge")
        XCTAssertEqual(kinds(lossy(3, 0..<36)).count, 1)
        // Minutes 5 to 15 and 30 to 35.
        let events = RecordingAnalysis.events(in: watch { n, point in if (60..<180).contains(n) || (360..<420).contains(n), n % 5 == 0 { lose(&point) } })
        XCTAssertEqual(events.map(\.duration), [600, 300])
        XCTAssertEqual(events.map(\.start), [t0.addingTimeInterval(300), t0.addingTimeInterval(1800)])
        // Two pieces of two minutes with the Mac asleep in between are still too short.
        var asleep = lossy(4, 0..<48)
        for n in 24..<48 { asleep.points[n].date += 3600 }
        XCTAssertEqual(kinds(asleep), [])
    }

    func testPointsWhereNothingRanDoNotCount() {
        XCTAssertEqual(kinds(watch(minutes: 5) { n, point in
            if n >= 25 { (point.gateway, point.internet, point.secondInternet, point.dns) = (.notRun, .notRun, .notRun, .notRun) } else if n % 5 == 0 { lose(&point) }
        }), [])
    }

    func testEvidenceAddsUpStretches() throws {
        let finding = try XCTUnwrap(findings(watch(rssi: -78) { n, point in if (60..<180).contains(n) || (360..<420).contains(n), n % 5 == 0 { lose(&point) } }).first)
        XCTAssertTrue(finding.evidence.contains("2 stretches"), finding.evidence)
        XCTAssertTrue(finding.evidence.contains("15 min"), finding.evidence)
        XCTAssertTrue(finding.suggestions[0].contains("signal"), finding.suggestions[0])
    }

    // MARK: Which checks count

    private func total(_ first: Recording, then second: Recording) -> [Int] {
        var issues: [Issue] = []
        for recording in [first, second] { issues.record(Diagnosis(rooms: [], recordings: [recording])) }
        return issues.states(tests: []).map(\.total)
    }

    func testOnlyRecordingsThatJudgedThatSideCount() {
        let wifi = watch { n, point in if n % 5 == 0 { lose(&point) } }
        XCTAssertEqual(total(wifi, then: watch(day: 1)), [2])
        XCTAssertEqual(total(wifi, then: watch(minutes: 10, day: 1)), [1], "too short")
        XCTAssertEqual(total(wifi, then: watch(day: 1) { _, point in point.gateway = .lost }), [1], "the router never answered")

        let provider = watch { n, point in if n % 5 == 0 { (point.internet, point.secondInternet, point.web) = (.lost, .lost, .lost) } }
        XCTAssertEqual(total(provider, then: watch(day: 1)), [2])
        XCTAssertEqual(total(provider, then: watch(day: 1) { _, point in (point.internet, point.secondInternet, point.web) = (.lost, .lost, .reply(ms: 20)) }), [1], "pings are blocked")

        let unknown = watch { n, point in
            point.gateway = .lost
            if n % 5 == 0 { lose(&point) }
        }
        XCTAssertEqual(total(unknown, then: watch(day: 1) { _, point in point.gateway = .lost }), [2])
        XCTAssertEqual(total(unknown, then: watch(day: 1)), [2], "both sides were fine")
    }

    // MARK: Looking up names

    func testNamesFailing() {
        XCTAssertEqual(kinds(watch { n, point in if n == 100 { point.dns = .lost } }), [], "one lost lookup is normal")
        let failing = watch { n, point in if (100..<110).contains(n) { point.dns = .lost } }
        XCTAssertEqual(kinds(failing), [.namesFailing])
        XCTAssertEqual(findings(failing).map(\.id), ["dns-drops"])
        XCTAssertEqual(findings(failing).first?.severity, .critical)
        XCTAssertEqual(kinds(watch { _, point in point.dns = .notRun }), [])
        XCTAssertEqual(kinds(watch { _, point in (point.gateway, point.dns) = (.lost, .lost) }), [], "macOS may be blocking both")
    }

    func testPatchyIsStillSeenWhileNamesFail() {
        let both = kinds(watch { n, point in
            point.dns = .lost
            if n % 5 == 0 { lose(&point) }
        })
        XCTAssertTrue(both.contains(loss(20, .wifi)))
        XCTAssertTrue(both.contains(.namesFailing))
    }

    func testDigParser() {
        func reply(_ status: String) -> String {
            ";; Got answer:\n;; ->>HEADER<<- opcode: QUERY, status: \(status), id: 15427\n;; flags: qr rd ra; QUERY: 1, ANSWER: 1\n\n;; Query time: 13 msec\n;; SERVER: 192.168.2.1#53(192.168.2.1)\n"
        }
        XCTAssertEqual(DigParser.parse(reply("NOERROR")), .reply(ms: 13))
        XCTAssertEqual(DigParser.parse(reply("NXDOMAIN")), .reply(ms: 13))
        XCTAssertEqual(DigParser.parse(reply("SERVFAIL")), .lost)
        XCTAssertEqual(DigParser.parse(reply("REFUSED")), .lost)
        XCTAssertEqual(DigParser.parse(";; connection timed out; no servers could be reached\n"), .lost)
        XCTAssertEqual(DigParser.parse(""), .notRun)
        XCTAssertEqual(DigParser.parse("dig: isc_socket_bind: address not available\n"), .notRun)
    }

    func testFailingNamesInARoomOnANetworkThatBlocksPings() {
        let room = Room(name: "Office")
        func ids(_ internet: PingResult?) -> [String] {
            var m = RoomMeasurement(roomID: room.id, date: t0, samples: [WifiSample(date: t0, rssi: -50)], internetPing: internet)
            m.dns = PingResult(host: "DNS", sent: 3, received: 0, timesMs: [])
            return Diagnosis(rooms: RoomSummary.latest(rooms: [room], measurements: [m])).findings().map(\.id)
        }
        XCTAssertEqual(ids(nil), ["dns"])
        XCTAssertEqual(ids(PingResult(host: "h", sent: 70, received: 0, timesMs: [])), [], "the internet is down as well")
    }

    // MARK: Older recordings

    func testRecordingsFromEarlierVersions() throws {
        let encoded = try JSONEncoder().encode(RecordingPoint(date: t0, sample: nil, gateway: router, internet: .lost, secondInternet: internet, web: .lost, dns: .lost))
        let json = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        let old = try JSONSerialization.data(withJSONObject: json.filter { !["secondInternet", "web", "dns"].contains($0.key) })
        let point = try JSONDecoder().decode(RecordingPoint.self, from: old)
        XCTAssertNil(point.secondInternet)
        XCTAssertNil(point.web)
        XCTAssertNil(point.dns)
        XCTAssertTrue(point.internetLost)
        XCTAssertEqual(kinds(watch(minutes: 1) { n, point in
            (point.secondInternet, point.dns) = (nil, nil)
            if n == 5 || n == 6 { point.internet = .lost }
        }), [.internetDown])
    }
}
