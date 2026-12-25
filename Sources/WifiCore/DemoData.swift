import Foundation

/// A made-up house with typical problems, for trying the app without walking around.
public enum DemoData {
    static let ssid = "Demo Home"
    static let hallway5 = "02:00:00:00:10:02", hallway2 = "02:00:00:00:10:01"
    static let office5 = "02:00:00:00:20:02"

    public static let snapshot: UniFiSnapshot = {
        var snapshot = consoleSnapshot
        snapshot.networks = [
            WifiNetwork(id: "net-home", name: ssid, fastRoaming: false, bssTransition: false, bandSteering: true, minimumRate2: 1),
            WifiNetwork(id: "net-things", name: "Demo Things", isForSmartHome: true, minimumRate2: 1),
        ]
        snapshot.devices = [
            WirelessDevice(id: "d1", name: "Phone", accessPointID: "ap-hall", signal: -77, band: .ghz5),
            WirelessDevice(id: "d2", name: "Tablet", accessPointID: "ap-office", signal: -52, band: .ghz5),
            WirelessDevice(id: "d3", name: "TV", accessPointID: "ap-hall", signal: -48, band: .ghz5),
            WirelessDevice(id: "d4", name: "Thermostat", accessPointID: "ap-hall", signal: -66, band: .ghz2),
        ]
        return snapshot
    }()

    public static func deviceHistory(now: Date = Date()) -> DeviceHistory {
        var history = DeviceHistory()
        for minute in 0..<40 {
            var devices = snapshot.devices
            if minute < 25 { devices[1].accessPointID = "ap-hall" }
            history.record(devices, at: now.addingTimeInterval(Double(minute - 40) * 60))
        }
        return history
    }

    private static let consoleSnapshot = UniFiSnapshot(
        date: Date(), siteName: "Demo house",
        accessPoints: [
            AccessPoint(id: "ap-hall", name: "Hallway", model: "U6 Pro", mac: "02:00:00:00:10:00", radios: [
                .init(band: .ghz2, channel: 6, widthMHz: 20, retriesPercent: 9, txPowerDBm: 22, powerMode: "high", utilizationPercent: 66, clientCount: 14),
                .init(band: .ghz5, channel: 44, widthMHz: 80, retriesPercent: 5, txPowerDBm: 26, powerMode: "high", utilizationPercent: 21, clientCount: 6),
            ], bssids: [hallway2, hallway5], wirelessUplink: false),
            AccessPoint(id: "ap-office", name: "Office", model: "U6 Mesh", mac: "02:00:00:00:20:00", radios: [
                .init(band: .ghz2, channel: 1, widthMHz: 20, retriesPercent: 6, txPowerDBm: 12, powerMode: "low", utilizationPercent: 30, clientCount: 3),
                .init(band: .ghz5, channel: 157, widthMHz: 80, retriesPercent: 4, txPowerDBm: 20, powerMode: "medium", utilizationPercent: 12, clientCount: 4),
            ], bssids: ["02:00:00:00:20:01", office5], wirelessUplink: true),
        ],
        thisMacAccessPointID: "ap-hall", thisMacSignalAtAP: -61, hasExtendedStats: true)

    /// Problems shown as fixed between the two rounds of measurements.
    public static func fixes(_ rooms: [Room]) -> [(issue: Issue.ID, note: String)] {
        rooms.prefix(1).map { ("link-\($0.id.uuidString)", "Moved the hallway access point out of the cupboard") }
    }

    public static func data(now: Date = Date()) -> SavedData {
        let neighbours = (0..<5).map {
            HeardNetwork(ssid: "Neighbour \($0 + 1)", bssid: "06:0\($0):00:00:00:01", rssi: -66 - $0 * 3, channel: 6, band: .ghz2, widthMHz: 20)
        }
        let own = { (hall: Int, office: Int) in [
            HeardNetwork(ssid: ssid, bssid: hallway5, rssi: hall, channel: 44, band: .ghz5, widthMHz: 80),
            HeardNetwork(ssid: ssid, bssid: office5, rssi: office, channel: 157, band: .ghz5, widthMHz: 80),
        ] }
        let specs: [(name: String, bssid: String, rssi: Int, rate: Double, down: Double, up: Double, rtt: Double, wobble: Double, lost: Int, own: [HeardNetwork])] = [
            ("Living room", hallway5, -48, 1201, 480, 42, 3.1, 1.2, 0, own(-48, -78)),
            ("Kitchen", hallway5, -61, 864, 410, 41, 3.8, 2.0, 0, own(-61, -80)),
            ("Office", hallway5, -73, 306, 118, 30, 9.5, 8.0, 1, own(-73, -46)),
            ("Bedroom", hallway2, -64, 144, 52, 21, 8.2, 6.5, 0, own(-68, -84)),
            ("Garage", hallway2, -81, 26, 6.4, 1.8, 28, 24, 5, own(-89, -90)),
        ]
        var data = SavedData()
        for (index, s) in specs.enumerated() {
            let room = Room(name: s.name)
            data.rooms.append(room)
            for (age, shift) in [(3.0, s.name == "Kitchen" ? -11 : -3), (0.0, 0)] {
                // The living room had a problem that has been fixed since.
                let lost = age > 0 && index == 0 ? 4 : s.lost
                let date = now.addingTimeInterval(-age * 86_400 - Double(600 - index * 90))
                let is2 = s.bssid == hallway2
                let samples = (0..<15).map { i in
                    WifiSample(date: date.addingTimeInterval(Double(i)), ssid: ssid, bssid: s.bssid, rssi: s.rssi + shift + [0, 1, -1, 0, 2][i % 5],
                               noise: -93, txRateMbps: s.rate, channel: is2 ? 6 : 44, band: is2 ? .ghz2 : .ghz5, widthMHz: is2 ? 20 : 80, phyMode: "Wi-Fi 6")
                }
                let times = (0..<(50 - lost)).map { s.rtt + ($0 % 2 == 0 ? 0 : s.wobble) }
                data.measurements.append(RoomMeasurement(
                    roomID: room.id, date: date, samples: samples,
                    gatewayPing: PingResult(host: "192.168.1.1", sent: 50, received: 50 - lost, timesMs: times),
                    internetPing: PingResult(host: "1.1.1.1", sent: 50, received: 50 - lost, timesMs: times.map { $0 + 11 }),
                    speed: SpeedResult(downMbps: s.down, upMbps: s.up, responsivenessRPM: 720, idleLatencyMs: s.rtt + 11),
                    heard: s.own + neighbours))
            }
        }
        return data
    }

    /// Living room to office and back, with a late roam on the way.
    public static func walk(rooms: [Room], now: Date = Date()) -> Recording {
        var recording = Recording(kind: .walk, intervalSeconds: 1)
        let start = now.addingTimeInterval(-3_600)
        for i in 0..<90 {
            let fading = -47 - i / 2, onOffice = i >= 62
            let rssi = (onOffice ? min(-46 - (i - 62) / 3, -46) : fading) + [0, 1, -1][i % 3]
            let lost = i == 61 || i == 62 || i == 63
            recording.points.append(RecordingPoint(
                date: start.addingTimeInterval(Double(i)),
                sample: WifiSample(date: start.addingTimeInterval(Double(i)), ssid: ssid, bssid: onOffice ? office5 : hallway5, rssi: rssi, noise: -93,
                                   txRateMbps: 600, channel: onOffice ? 157 : 44, band: .ghz5, widthMHz: 80, phyMode: "Wi-Fi 6"),
                gateway: lost ? .lost : .reply(ms: 4 + Double(i % 4)),
                internet: lost ? .lost : .reply(ms: 16 + Double(i % 5)),
                roomID: rooms.isEmpty ? nil : rooms[min(i / 30, rooms.count - 1)].id))
        }
        if rooms.count >= 3 {
            recording.scans = [(28, -61, -78), (58, -76, -58), (88, -80, -55)].enumerated().map { index, scan in
                let point = recording.points[scan.0]
                return RoomScan(date: point.date, roomID: rooms[index].id, link: point.sample!, heard: [
                    HeardNetwork(ssid: ssid, bssid: hallway5, rssi: scan.1, channel: 44, band: .ghz5, widthMHz: 80),
                    HeardNetwork(ssid: ssid, bssid: office5, rssi: scan.2, channel: 157, band: .ghz5, widthMHz: 80),
                ])
            }
        }
        return recording
    }
}
