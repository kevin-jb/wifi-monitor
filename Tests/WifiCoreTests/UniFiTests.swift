import XCTest
@testable import WifiCore

private final class FakeConsole: ReadOnlyTransport, @unchecked Sendable {
    var answers: [String: (Int, String)] = [:]
    private(set) var requested: [URL] = []
    private(set) var keys: Set<String> = []

    func get(_ url: URL, headers: [String: String]) async throws -> (status: Int, body: Data) {
        requested.append(url)
        keys.insert(headers["X-API-KEY"] ?? "")
        let path = url.path.replacingOccurrences(of: "/proxy/network/", with: "")
        let (status, body) = answers[path + (url.query.map { "?" + $0 } ?? "")] ?? answers[path] ?? (404, "")
        return (status, Data(body.utf8))
    }
}

final class UniFiTests: XCTestCase {
    private func page(_ items: String, total: Int = 1) -> (Int, String) {
        (200, #"{"offset":0,"limit":100,"count":1,"totalCount":\#(total),"data":[\#(items)]}"#)
    }

    private func console() -> FakeConsole {
        let c = FakeConsole()
        c.answers["integration/v1/sites"] = page(#"{"id":"S","internalReference":"default","name":"Home"}"#)
        c.answers["integration/v1/sites/S/devices"] = page(
            #"{"id":"A","name":"Loft","model":"U7","macAddress":"AA:BB:CC:DD:EE:00","state":"ONLINE","features":["accessPoint"],"interfaces":["radios"]},"#
            + #"{"id":"W","name":"Switch","macAddress":"11:22:33:44:55:66","state":"ONLINE","features":["switching"],"interfaces":["ports"]}"#, total: 2)
        c.answers["integration/v1/sites/S/devices/A"] = (200, #"{"interfaces":{"radios":[{"frequencyGHz":2.4,"channel":1,"channelWidthMHz":20},{"frequencyGHz":"5","channel":36,"channelWidthMHz":80}]}}"#)
        c.answers["integration/v1/sites/S/devices/A/statistics/latest"] = (200, #"{"interfaces":{"radios":[{"frequencyGHz":5,"txRetriesPct":12.5}]}}"#)
        c.answers["integration/v1/sites/S/clients"] = page(#"{"type":"WIRELESS","ipAddress":"192.168.1.50","uplinkDeviceId":"A"}"#)
        return c
    }

    func testOfficialAPIAlone() async throws {
        let c = console()
        let snapshot = try await UniFiClient(address: "192.168.1.1", apiKey: " key\n", transport: c).snapshot(localIP: "192.168.1.50")
        XCTAssertEqual(snapshot.accessPoints.map(\.name), ["Loft"], "switches are not access points")
        XCTAssertEqual(snapshot.accessPoints[0].radios.map(\.channel), [1, 36])
        XCTAssertEqual(snapshot.accessPoints[0].radios[1].retriesPercent, 12.5)
        XCTAssertEqual(snapshot.thisMacAccessPointID, "A")
        XCTAssertFalse(snapshot.hasExtendedStats)
        XCTAssertEqual(c.keys, ["key"])
        XCTAssertTrue(c.requested.allSatisfy { $0.scheme == "https" && $0.host == "192.168.1.1" })
    }

    func testExtendedStats() async throws {
        let c = console()
        c.answers["api/s/default/stat/device"] = (200, #"""
        {"data":[{"mac":"aa:bb:cc:dd:ee:00","uplink":{"type":"wireless"},
          "vap_table":[{"bssid":"ae:bb:cc:dd:ee:01"}],
          "radio_table":[{"radio":"na","channel":"auto","ht":"80","tx_power_mode":"high"}],
          "radio_table_stats":[{"radio":"na","channel":36,"cu_total":44,"tx_power":23,"num_sta":5}]}]}
        """#)
        c.answers["api/s/default/stat/sta"] = (200, #"{"data":[{"ip":"192.168.1.50","signal":-67,"ap_mac":"aa:bb:cc:dd:ee:00"}]}"#)
        let snapshot = try await UniFiClient(address: "https://unifi.local/", apiKey: "k", transport: c).snapshot(localIP: "192.168.1.50")
        let ap = snapshot.accessPoints[0]
        XCTAssertTrue(snapshot.hasExtendedStats)
        XCTAssertEqual(ap.wirelessUplink, true)
        XCTAssertEqual(ap.radios[1].utilizationPercent, 44)
        XCTAssertEqual(ap.radios[1].powerMode, "high")
        XCTAssertEqual(ap.radios[1].channel, 36)
        XCTAssertEqual(snapshot.thisMacSignalAtAP, -67)
        XCTAssertEqual(APDirectory(snapshot: snapshot).name("ae:bb:cc:dd:ee:01"), "Loft")
    }

    func testPaging() async throws {
        let c = console()
        c.answers["integration/v1/sites/S/clients?offset=0&limit=100"] = page(#"{"ipAddress":"192.168.1.9","uplinkDeviceId":"X"}"#, total: 2)
        c.answers["integration/v1/sites/S/clients?offset=1&limit=100"] = page(#"{"ipAddress":"192.168.1.50","uplinkDeviceId":"A"}"#, total: 2)
        let snapshot = try await UniFiClient(address: "192.168.1.1", apiKey: "k", transport: c).snapshot(localIP: "192.168.1.50")
        XCTAssertEqual(snapshot.thisMacAccessPointID, "A")
    }

    func testErrors() async throws {
        let c = FakeConsole()
        for (status, expected) in [(401, UniFiError.unauthorized), (404, .notFound), (500, .http(500))] {
            c.answers["integration/v1/sites"] = (status, "")
            do { _ = try await UniFiClient(address: "h", apiKey: "k", transport: c).snapshot(localIP: nil); XCTFail("expected \(expected)") }
            catch { XCTAssertEqual(error as? UniFiError, expected) }
        }
        c.answers["integration/v1/sites"] = (200, "<html>")
        do { _ = try await UniFiClient(address: "h", apiKey: "k", transport: c).snapshot(localIP: nil); XCTFail("expected an error") }
        catch { XCTAssertEqual(error as? UniFiError, .unexpectedResponse) }
    }

    func testAddresses() throws {
        XCTAssertEqual(try UniFiClient.baseURL(from: " 192.168.1.1 ").absoluteString, "https://192.168.1.1")
        XCTAssertEqual(try UniFiClient.baseURL(from: "https://unifi.local:8443/network/x?y=1").absoluteString, "https://unifi.local:8443")
        for bad in ["", "http://192.168.1.1", "https://user:pw@host"] {
            XCTAssertThrowsError(try UniFiClient.baseURL(from: bad), bad)
        }
    }

    func testAccessPointsWithTheSameNameStayApart() async throws {
        let c = console()
        c.answers["integration/v1/sites/S/devices"] = page(
            #"{"id":"A","name":"U7","macAddress":"AA:BB:CC:DD:EE:00","features":["accessPoint"]},"#
            + #"{"id":"B","name":"U7","macAddress":"AA:BB:CC:DD:FF:00","features":["accessPoint"]},"#
            + #"{"id":"C","name":"Loft","macAddress":"AA:BB:CC:DD:AA:00","features":["accessPoint"]}"#, total: 3)
        let snapshot = try await UniFiClient(address: "h", apiKey: "k", transport: c).snapshot(localIP: nil)
        XCTAssertEqual(snapshot.accessPoints.map(\.name), ["U7 (ee:00)", "U7 (ff:00)", "Loft"])
    }

    func testLearnedNameFromBeforeARenameIsIgnored() {
        let learned = ["ae:bb:cc:dd:ee:01": "Loft"]
        let renamed = UniFiSnapshot(date: Date(), siteName: "s", accessPoints: [AccessPoint(id: "1", name: "Attic", mac: "aa:bb:cc:dd:ee:00")])
        XCTAssertEqual(APDirectory(snapshot: renamed, learned: learned).name("ae:bb:cc:dd:ee:01"), "Attic")
        XCTAssertEqual(APDirectory(learned: learned).name("ae:bb:cc:dd:ee:01"), "Loft", "without UniFi it's the best there is")
    }

    func testDirectoryDoesNotGuessBetweenLookalikes() {
        let twins = UniFiSnapshot(date: Date(), siteName: "s", accessPoints: [
            AccessPoint(id: "1", name: "One", mac: "aa:bb:cc:dd:ee:00"), AccessPoint(id: "2", name: "Two", mac: "aa:bb:cc:dd:ee:80"),
        ])
        XCTAssertNil(APDirectory(snapshot: twins).name("ae:bb:cc:dd:ee:01"))
        XCTAssertEqual(APDirectory(snapshot: twins, learned: ["ae:bb:cc:dd:ee:01": "One"]).name("ae:bb:cc:dd:ee:01"), "One")
    }
}
