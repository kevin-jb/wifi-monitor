import XCTest
@testable import WifiCore

/// What is only read when a scan starts: Wi-Fi settings and other devices.
final class UniFiDetailsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_782_000_000)
    private let secrets = ["SECRET", "203.0.113", "5e:c2:e7", "x_passphrase", "passphrase"]

    private func console() -> FakeConsole {
        let c = FakeConsole.home(), networks = "integration/v1/sites/S/wifi/broadcasts"
        c.answers[networks] = FakeConsole.page(#"{"id":"W1","name":"Demo Home","enabled":true,"type":"STANDARD"},{"id":"W2","name":"SECRETHOUSE Things","enabled":true,"type":"IOT_OPTIMIZED"}"#, total: 2)
        c.answers[networks + "/W1"] = (200, #"""
        {"id":"W1","name":"Demo Home","enabled":true,"type":"STANDARD","broadcastingFrequenciesGHz":[2.4,"5",6],"bandSteeringEnabled":false,"bssTransitionEnabled":true,
         "securityConfiguration":{"type":"WPA2_WPA3_PERSONAL","passphrase":"SECRETPASS","fastRoamingEnabled":false,"wpa3FastRoamingEnabled":true}}
        """#)
        c.answers[networks + "/W2"] = (200, #"{"broadcastingFrequenciesGHz":[2.4],"securityConfiguration":{"type":"SECRETTYPE","passphrase":"SECRETPASS2"},"note":"SECRETNOTE"}"#)
        c.answers["api/s/default/stat/device"] = (200, #"{"data":[{"mac":"aa:bb:cc:dd:ee:00","x_passphrase":"SECRETPASS","radio_table":[{"radio":"ng","min_rssi_enabled":false,"min_rssi":-94},{"radio":"na","min_rssi_enabled":true,"min_rssi":-75}],"radio_table_stats":[]}]}"#)
        c.answers["api/s/default/stat/sta"] = (200, #"""
        {"data":[
          {"ip":"192.168.1.50","signal":-67,"ap_mac":"aa:bb:cc:dd:ee:00","dev_cat":1,"hostname":"SECRETMAC"},
          {"ip":"203.0.113.9","mac":"5e:c2:e7:00:10:02","hostname":"SECRETPHONE","name":"SECRETNAME","dev_cat":44,"radio":"na","signal":-71,"ap_mac":"aa:bb:cc:dd:ee:00","is_wired":false},
          {"mac":"5e:c2:e7:00:10:03","dev_cat":4711,"radio":"ng","signal":"-80","ap_mac":"5e:c2:e7:00:10:04"},
          {"mac":"5e:c2:e7:00:10:05","hostname":"SECRETBULB","ap_mac":"aa:bb:cc:dd:ee:00"},
          {"mac":"5e:c2:e7:00:10:06","dev_cat":45,"ap_mac":"aa:bb:cc:dd:ee:00"},
          {"mac":"5e:c2:e7:00:10:07","hostname":"SECRETTV","is_wired":true}]}
        """#)
        c.answers["v2/api/fingerprint_devices/0"] = (200, #"{"dev_ids":{"1":{"name":"SECRETMODEL"}},"dev_type_ids":{"1":"Desktop/Laptop","44":"Smartphone","45":"SECRET 203.0.113.9"}}"#)
        return c
    }

    private func read(_ c: FakeConsole, full: Bool = true) async throws -> UniFiSnapshot {
        try await UniFiClient(address: "192.168.1.1", apiKey: "SECRETKEY", transport: c).snapshot(localIP: "192.168.1.50", full: full, now: now)
    }

    func testOnlyNamedFieldsAreKept() async throws {
        let snapshot = try await read(console())
        XCTAssertEqual(snapshot.networks, [
            .init(name: "Demo Home", isOn: true, isForSmartHome: false, bands: [.ghz2, .ghz5, .ghz6], security: "WPA2 or WPA3, Personal", fastRoaming: true, bssTransition: true, bandSteering: false),
            .init(name: "SECRETHOUSE Things", isOn: true, isForSmartHome: true, bands: [.ghz2], security: nil, fastRoaming: nil, bssTransition: nil, bandSteering: nil),
        ])
        XCTAssertEqual(snapshot.devices, [
            .init(type: "Smartphone", band: .ghz5, accessPointID: "A", signalDBm: -71),
            .init(type: nil, band: .ghz2, accessPointID: nil, signalDBm: -80),
            .init(type: nil, band: nil, accessPointID: "A", signalDBm: nil),
            .init(type: nil, band: nil, accessPointID: "A", signalDBm: nil),
        ], "without this Mac and the one on a cable")
        XCTAssertEqual(snapshot.accessPoints[0].radios.map(\.minimumRSSI), [.off, .dBm(-75)])
        XCTAssertEqual(snapshot.refused, [])
    }

    func testAPasswordNeverReachesTheSavedScanOrThePackage() async throws {
        let snapshot = try await read(console())
        var input = DemoData.input(now: now)
        input.scan = HomeScan(number: 1, kind: .quick, rooms: input.data.rooms, routerRoom: nil, speedTests: [], warnings: [], unifi: snapshot, now: now)
        input.home.mustStay = "SECRETHOUSE Things has to stay"
        let encoder = JSONEncoder()
        let saved = String(decoding: try encoder.encode(input.scan), as: UTF8.self), draft = try PackageBuilder.build(input), shared = String(decoding: draft.json, as: UTF8.self)
        // Your own network's name stays in the scan, which stays on this Mac.
        for secret in secrets { XCTAssertFalse(saved.replacingOccurrences(of: "SECRETHOUSE", with: "").localizedCaseInsensitiveContains(secret), secret) }
        for secret in secrets + ["Demo Home"] { XCTAssertFalse(shared.localizedCaseInsensitiveContains(secret), secret) }
        XCTAssertEqual(draft.package.limits.mustStay, .known("Home network has to stay"))
    }

    func testInThePackage() async throws {
        let snapshot = try await read(console())
        var input = DemoData.input(now: now)
        input.unifi = [snapshot]
        input.directory = APDirectory(snapshot: snapshot)
        let draft = try PackageBuilder.build(input), p = draft.package
        XCTAssertEqual(p.networks.value, [
            .init(id: "network-1", isOn: .known(true), usedByThisMac: .known(true), forSmartHome: .known(false), bands: .known(["2.4 GHz", "5 GHz", "6 GHz"]), security: .known("WPA2 or WPA3, Personal"), fastRoaming: .known(true), bssTransition: .known(true), bandSteering: .known(false)),
            .init(id: "network-2", isOn: .known(true), usedByThisMac: .known(false), forSmartHome: .known(true), bands: .known(["2.4 GHz"]), security: .unknown, fastRoaming: .unknown, bssTransition: .unknown, bandSteering: .unknown),
        ])
        let loft = try XCTUnwrap(p.accessPoints.first { $0.name == "Loft" }).id
        XCTAssertEqual(p.otherDevices.value?.count, 4)
        // The weakest first.
        XCTAssertEqual(p.otherDevices.value?[1], .init(id: "device-2", type: .known("Smartphone"), accessPoint: .known(loft), band: .known("5 GHz"), signalDbm: .known(-71)))
        XCTAssertEqual(p.unifi.value?[0].radios.map(\.minimumRssi), [.known("off"), .known("-75 dBm")])
        XCTAssertTrue(Set(p.contains).isSuperset(of: ["Wi-Fi settings", "other devices"]))
        XCTAssertEqual(p.gaps.filter { $0.what.contains("Wi-Fi settings") || $0.what.contains("devices") }, [])

        // In the app, an ID tells which one it is.
        let lookup = PackageLookup(SavedPackage(number: 1, draft: draft), rooms: input.data.rooms, issues: [])
        XCTAssertEqual([lookup.title("network-2"), lookup.title("device-2"), lookup.title("device-1")], ["SECRETHOUSE Things", "Smartphone", "Another device"])
        let text = PackageExport.markdown(draft)
        XCTAssertTrue(text.contains("| network-2 | yes | no | yes | 2.4 GHz | unknown | unknown | unknown | unknown |"), text)
        XCTAssertTrue(text.contains("| device-2 | Smartphone | Loft (\(loft)) | 5 GHz | -71 dBm |"))
    }

    func testARefusedRequestShowsInTheGaps() async throws {
        let c = console()
        c.answers["integration/v1/sites/S/wifi/broadcasts"] = (403, #"{"message":"SECRETREASON 203.0.113.9"}"#)
        c.answers["api/s/default/stat/sta"] = (401, "")
        c.answers["integration/v1/sites/S/devices/A/statistics/latest"] = (500, "")
        let snapshot = try await read(c)
        XCTAssertEqual(snapshot.refused, [.init(.retries, "error 500"), .init(.networks, "error 401 or 403"), .init(.signals, "error 401 or 403")])
        XCTAssertEqual([snapshot.networks == nil, snapshot.devices == nil], [true, true])
        var input = DemoData.input(now: now)
        input.unifi = [snapshot]
        let p = try PackageBuilder.build(input).package
        XCTAssertEqual([p.networks == .unknown, p.otherDevices == .unknown], [true, true])
        for gap in [ScanPackage.Gap(what: "Wi-Fi settings", where: "home", why: "UniFi didn't send this (error 401 or 403)"),
                    .init(what: "other devices, and how well access points hear this Mac", where: "home", why: "UniFi didn't send this (error 401 or 403)"),
                    .init(what: "how much data access points repeat", where: "home", why: "UniFi didn't send this (error 500)")] {
            XCTAssertTrue(p.gaps.contains(gap), "\(p.gaps)")
        }
        XCTAssertFalse(p.gaps.contains { $0.why.contains("only read when") })
    }

    func testABusyHomeKeepsTheWeakestDevices() throws {
        let p = try PackageBuilder.build(DemoData.largeHome(now: now)).package, signals = p.otherDevices.value?.compactMap(\.signalDbm.value) ?? []
        XCTAssertEqual([signals.count, signals.first, signals.last], [30, -84, -57])
        XCTAssertTrue(p.gaps.contains(.init(what: "15 other devices", where: "home", why: "only the 30 with the weakest signal are included")), "\(p.gaps)")
    }

    /// One network that doesn't answer still has what the list says.
    func testWithoutDetailsOrTypes() async throws {
        let c = console()
        c.answers["integration/v1/sites/S/wifi/broadcasts/W2"] = nil
        c.answers["v2/api/fingerprint_devices/0"] = (200, #"{"dev_type_ids":["Smartphone"]}"#)
        let snapshot = try await read(c)
        XCTAssertEqual(snapshot.networks?[1], .init(name: "SECRETHOUSE Things", isOn: true, isForSmartHome: true, bands: nil, security: nil, fastRoaming: nil, bssTransition: nil, bandSteering: nil))
        XCTAssertEqual(snapshot.devices?.map(\.type), [nil, nil, nil, nil])
        XCTAssertEqual(snapshot.refused, [.init(.networks, "error 404"), .init(.types, "the answer isn't as expected")])
    }

    func testOnlyAScanAsksForThem() async throws {
        let c = console(), snapshot = try await read(c, full: false)
        XCTAssertEqual([snapshot.networks == nil, snapshot.devices == nil], [true, true])
        XCTAssertFalse(c.requested.contains { $0.path.contains("broadcasts") || $0.path.contains("fingerprint") })
        XCTAssertEqual(snapshot.thisMacSignalAtAP, -67)
        var input = DemoData.input(now: now)
        input.unifi = [snapshot]
        XCTAssertTrue(try PackageBuilder.build(input).package.gaps.contains(.init(what: "Wi-Fi settings and other devices", where: "home", why: "only read when a guided scan starts")))
    }

    func testAScanFromAnEarlierVersionStillOpens() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(DemoData.snapshot)) as? [String: Any])
        for key in ["networks", "devices", "refused"] { json[key] = nil }
        let old = try JSONDecoder().decode(UniFiSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual([old.networks == nil, old.devices == nil, old.refused == nil], [true, true, true])
        XCTAssertEqual(old.accessPoints, DemoData.snapshot.accessPoints)
    }

    /// Which type numbers have no name helps to see whether the list works at all.
    func testTheCheckCountsDeviceTypes() async throws {
        let text = try await UniFiClient(address: "192.168.1.1", apiKey: "SECRETKEY", transport: console()).check()
        XCTAssertTrue(text.contains("Names of device types, v2/api/fingerprint_devices/0\n  2 names\n  In use without a name: 45, 4711"), text)
        for secret in ["SECRET", "Smartphone", "203.0"] { XCTAssertFalse(text.contains(secret), secret) }
    }
}
