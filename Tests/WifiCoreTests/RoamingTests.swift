import XCTest
@testable import WifiCore

final class RoamingTests: XCTestCase {
    private let hall = "02:00:00:00:10:02", office = "02:00:00:00:20:02"
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func snapshot(powerMode: String? = "high", channels: (Int, Int) = (36, 149), network: WifiNetwork? = nil, devices: [WirelessDevice] = []) -> UniFiSnapshot {
        var snapshot = UniFiSnapshot(date: start, siteName: "s", accessPoints: [
            AccessPoint(id: "H", name: "Hallway", mac: "02:00:00:00:10:00", radios: [.init(band: .ghz5, channel: channels.0, widthMHz: 80, powerMode: powerMode)], bssids: [hall]),
            AccessPoint(id: "O", name: "Office", mac: "02:00:00:00:20:00", radios: [.init(band: .ghz5, channel: channels.1, widthMHz: 80, powerMode: "medium")], bssids: [office]),
        ])
        snapshot.networks = [network ?? WifiNetwork(id: "1", name: "Home", fastRoaming: true, bssTransition: true, handoffThreshold5: -70)]
        snapshot.devices = devices
        return snapshot
    }

    private func room(_ name: String, on signal: Int, other: Int) -> RoomSummary {
        let link = WifiSample(date: start, ssid: "Home", bssid: hall, rssi: signal, channel: 36, band: .ghz5, widthMHz: 80)
        let room = Room(name: name)
        return RoomSummary(room: room, measurement: RoomMeasurement(roomID: room.id, date: start, samples: [link], heard: [
            HeardNetwork(ssid: "Home", bssid: hall, rssi: signal, channel: 36, band: .ghz5),
            HeardNetwork(ssid: "Home", bssid: office, rssi: other, channel: 149, band: .ghz5),
        ]), bestDownMbps: nil)!
    }

    private func analyse(_ rooms: [RoomSummary], _ snapshot: UniFiSnapshot?, _ history: DeviceHistory = DeviceHistory()) -> RoamingAnalysis {
        RoamingAnalysis(rooms: rooms, unifi: snapshot, directory: APDirectory(snapshot: snapshot), history: history)
    }

    func testStuckRoomPointsAtThePowerOfTheAccessPointInUse() {
        let result = analyse([room("Kitchen", on: -50, other: -60), room("Study", on: -70, other: -45)], snapshot())
        XCTAssertEqual(result.rooms.map(\.better), [nil, "Office"])
        XCTAssertEqual(result.advice.map(\.id), ["power-Hallway-5 GHz"])
        XCTAssertEqual(result.advice[0].severity, .warning)
        XCTAssertTrue(result.advice[0].reason.contains("Study (-70 dBm, while Office was at -45 dBm)"))
        XCTAssertFalse(result.advice[0].reason.contains("Kitchen"))
    }

    func testPowerThatIsAlreadyLowIsLeftAlone() {
        XCTAssertEqual(analyse([room("Study", on: -70, other: -45)], snapshot(powerMode: "low")).advice, [])
    }

    func testSettingsRankHigherWithEvidence() {
        let off = WifiNetwork(id: "1", name: "Home", fastRoaming: false, bssTransition: false)
        let healthy = analyse([room("Kitchen", on: -50, other: -60)], snapshot(network: off))
        XCTAssertEqual(healthy.advice.map(\.id), ["bss-transition", "fast-roaming"])
        XCTAssertTrue(healthy.advice.allSatisfy { $0.severity == .info })

        let stuck = analyse([room("Study", on: -70, other: -45)], snapshot(network: off))
        XCTAssertEqual(stuck.advice.filter { $0.severity == .warning }.map(\.id), ["power-Hallway-5 GHz", "bss-transition"])
        XCTAssertEqual(stuck.advice.filter { $0.severity == .info }.map(\.id), ["handoff", "fast-roaming"])
    }

    func testUnreportedSettingsAreNotCalledOff() {
        let silent = WifiNetwork(id: "1", name: "Home")
        XCTAssertEqual(analyse([], snapshot(network: silent)).advice, [])
        let settings = RoamingAnalysis.settings(silent)
        XCTAssertEqual(settings.first { $0.name == "Fast Roaming" }?.value, "Not reported")
        XCTAssertEqual(settings.first { $0.name == "Fast Roaming" }?.verdict, .unknown)
    }

    func testSharedChannels() {
        XCTAssertEqual(analyse([], snapshot(channels: (149, 149))).advice.map(\.id), ["channel-5 GHz"])
        var mesh = snapshot(channels: (149, 149))
        mesh.accessPoints[1].wirelessUplink = true
        XCTAssertEqual(analyse([], mesh).advice, [], "mesh links need the same channel")
        var offline = snapshot(channels: (149, 149))
        offline.accessPoints[1].online = false
        XCTAssertEqual(analyse([], offline).advice, [])
    }

    func testDevicesAreStuckOnlyWithALastingWeakSignal() {
        let tv = WirelessDevice(id: "tv", name: "TV", accessPointID: "H", signal: -50)
        var phone = WirelessDevice(id: "phone", name: "Phone", accessPointID: "H", signal: -78)
        var history = DeviceHistory()
        for minute in 0..<9 { history.record([tv, phone], at: start + Double(minute) * 60) }
        XCTAssertFalse(analyse([], snapshot(devices: [tv, phone]), history).devices.contains(where: \.isStuck))
        history.record([tv, phone], at: start + 540)
        var result = analyse([], snapshot(devices: [tv, phone]), history)
        XCTAssertEqual(result.devices.map(\.name), ["Phone", "TV"])
        XCTAssertEqual(result.devices.map(\.isStuck), [true, false])
        XCTAssertTrue(result.knowsSignals)

        phone.accessPointID = "O"
        phone.signal = -72
        history.record([tv, phone], at: start + 600)
        result = analyse([], snapshot(devices: [tv, phone]), history)
        let moved = result.devices.first { $0.name == "Phone" }
        XCTAssertEqual(moved?.isStuck, false)
        XCTAssertEqual(moved?.switches, 1)
        XCTAssertEqual(moved?.since, start + 600)
        XCTAssertEqual(moved?.accessPoint, "Office")
    }

    func testWithoutSignalsNothingIsCalledStuck() {
        let phone = WirelessDevice(id: "phone", name: "Phone", accessPointID: "H")
        var history = DeviceHistory()
        for minute in 0..<30 { history.record([phone], at: start + Double(minute) * 60) }
        let result = analyse([], snapshot(devices: [phone]), history)
        XCTAssertFalse(result.knowsSignals)
        XCTAssertFalse(result.devices[0].isStuck)
        XCTAssertEqual(result.devices[0].since, start)
    }

    func testANewerWalkReplacesAMeasurement() {
        let study = room("Study", on: -70, other: -45)
        var walk = Recording(kind: .walk, intervalSeconds: 1)
        let link = WifiSample(date: start + 60, ssid: "Home", bssid: office, rssi: -46, channel: 149, band: .ghz5)
        walk.points = [RecordingPoint(date: start + 60, sample: link, roomID: study.id)]
        walk.scans = [RoomScan(date: start + 60, roomID: study.id, link: link, heard: study.measurement.heard)]
        let result = RoamingAnalysis(rooms: [study], recordings: [walk], unifi: snapshot(), directory: APDirectory(snapshot: snapshot()))
        XCTAssertEqual(result.rooms.map(\.accessPoint), ["Office"])
        XCTAssertNil(result.rooms[0].better)
        XCTAssertEqual([result.rooms[0].wrongChecks, result.rooms[0].checks], [1, 2], "the earlier problem still counts")
    }
}
