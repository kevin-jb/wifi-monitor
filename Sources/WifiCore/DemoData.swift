import Foundation

/// A made-up house with typical problems, for trying the app without walking around.
public enum DemoData {
    static let ssid = "Demo Home"
    static let hallway5 = "02:00:00:00:10:02", hallway2 = "02:00:00:00:10:01"
    static let office5 = "02:00:00:00:20:02"

    public static let snapshot = UniFiSnapshot(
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
        let specs: [(name: String, spot: String, bssid: String, rssi: Int, rate: Double, down: Double, up: Double, rtt: Double, wobble: Double, lost: Int, own: [HeardNetwork])] = [
            ("Living room", "", hallway5, -48, 1201, 480, 42, 3.1, 1.2, 0, own(-48, -78)),
            ("Kitchen", "Table", hallway5, -61, 864, 410, 41, 3.8, 2.0, 0, own(-61, -80)),
            ("Kitchen", "Balcony door", hallway5, -74, 288, 196, 29, 5.6, 3.5, 0, own(-74, -85)),
            ("Office", "", hallway5, -73, 306, 118, 30, 9.5, 8.0, 1, own(-73, -46)),
            ("Bedroom", "", hallway2, -64, 144, 52, 21, 8.2, 6.5, 0, own(-68, -84)),
            ("Garage", "", hallway2, -81, 26, 6.4, 1.8, 28, 24, 5, own(-89, -90)),
        ]
        var data = SavedData()
        for (index, s) in specs.enumerated() {
            if data.rooms.last?.name != s.name {
                var room = Room(name: s.name)
                room.spots[0].name = s.spot
                data.rooms.append(room)
            } else {
                data.rooms[data.rooms.count - 1].spots.append(Spot(name: s.spot))
            }
            let spot = data.rooms.last!.spots.last!
            for (age, shift) in [(3.0, s.spot == "Table" ? -11 : -3), (0.0, 0)] {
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
                    spotID: spot.id, date: date, samples: samples,
                    gatewayPing: PingResult(host: "192.168.1.1", sent: 50, received: 50 - lost, timesMs: times),
                    internetPing: PingResult(host: "1.1.1.1", sent: 50, received: 50 - lost, timesMs: times.map { $0 + 11 }),
                    speed: SpeedResult(downMbps: s.down, upMbps: s.up, responsivenessRPM: 720, idleLatencyMs: s.rtt + 11),
                    heard: s.own + neighbours))
            }
        }
        return data
    }

    /// A made-up home of ten rooms with every kind of data, to see how large a package gets.
    public static func largeHome(now: Date = Date()) -> PackageInput {
        let names = ["Hallway upstairs", "Hallway downstairs", "Living room", "Attic", "Garden house", "Garage"]
        let accessPoints = names.enumerated().map { i, name in
            AccessPoint(id: "ap-\(i)", name: name, model: "U6 Pro", mac: "02:00:00:0\(i):00:00", radios: Band.allCases.enumerated().map { j, band in
                .init(band: band, channel: [6, 44, 37][j], widthMHz: [20, 80, 160][j], retriesPercent: 9.4, txPowerDBm: 22, powerMode: "high", utilizationPercent: 66.5, clientCount: 14)
            }, wirelessUplink: i > 3)
        }
        func own(_ room: Int, _ ap: Int) -> HeardNetwork {
            let band = Band.allCases[(room + ap) % 3]
            return HeardNetwork(ssid: ssid, bssid: "02:00:00:0\(ap):00:0\(band == .ghz2 ? 1 : band == .ghz5 ? 2 : 3)", rssi: -45 - (room * 7 + ap * 11) % 40, channel: [6, 44, 37][Band.allCases.firstIndex(of: band)!], band: band, widthMHz: 80)
        }
        var data = SavedData()
        for r in 0..<10 {
            let room = Room(name: "Upstairs bedroom \(r + 1)")
            data.rooms.append(room)
            for (age, better) in [(20.0, 0), (0.0, 9)] {
                let date = now.addingTimeInterval(-age * 86_400 + Double(r) * 300 - 7_200)
                let link = own(r, 0)
                let times = (0..<70).map { 6 + Double($0 * 7 % 13) * 1.7 }
                var m = RoomMeasurement(spotID: room.id, date: date, samples: (0..<25).map {
                    WifiSample(date: date.addingTimeInterval(Double($0)), ssid: ssid, bssid: link.bssid, rssi: link.rssi - 12 + better + $0 % 5, noise: -90 - $0 % 3, txRateMbps: 432.4 + Double($0 % 4) * 72,
                               channel: link.channel, band: link.band, widthMHz: 80, phyMode: "Wi-Fi 6E")
                }, gatewayPing: PingResult(host: "192.0.2.1", sent: 70, received: 69, timesMs: times), internetPing: PingResult(host: "1.1.1.1", sent: 50, received: 50, timesMs: times.map { $0 + 11.3 }),
                speed: SpeedResult(downMbps: 410.2 - Double(r) * 31, upMbps: 41.9, responsivenessRPM: 240, idleLatencyMs: 14.2),
                heard: (0..<6).map { own(r, $0) } + (0..<24).map { HeardNetwork(ssid: "Neighbour \($0)", bssid: "06:0\($0 / 10):0\($0 % 10):00:00:01", rssi: -62 - $0 % 9, channel: $0 < 12 ? 1 + $0 : 36 + ($0 - 12) * 4, band: $0 < 12 ? .ghz2 : .ghz5, widthMHz: 20) })
                m.dns = PingResult(host: "dns", sent: 3, received: 3, timesMs: [11.2, 12, 19.7])
                m.afterReconnect = false
                data.measurements.append(m)
            }
        }
        let signal = data.measurements[1].samples[0]
        var walk = Recording(kind: .walk, intervalSeconds: 1), watch = Recording(kind: .watch, intervalSeconds: 5)
        for i in 0..<600 {
            var sample = signal
            sample.bssid = own(i / 60, i % 60 < 20 ? 0 : 1).bssid
            sample.rssi = i % 60 < 20 ? -77 : -55
            walk.points.append(RecordingPoint(date: now.addingTimeInterval(Double(i) - 3_600), sample: sample, gateway: .reply(ms: 5), internet: .reply(ms: 18), spotID: data.rooms[i / 60].id))
        }
        walk.scans = data.rooms.enumerated().map { r, room in RoomScan(date: walk.points[r * 60 + 30].date, spotID: room.id, link: walk.points[r * 60 + 30].sample!, heard: (0..<6).map { own(r, $0) }) }
        for i in 0..<7_200 {
            watch.points.append(RecordingPoint(date: now.addingTimeInterval(Double(i) * 5 - 60_000), sample: signal, gateway: .reply(ms: 5), internet: i % 60 < 4 ? .lost : .reply(ms: 18)))
        }
        var unifi = UniFiSnapshot(date: now.addingTimeInterval(-9_000), siteName: "Large house", accessPoints: accessPoints, thisMacAccessPointID: "ap-0", thisMacSignalAtAP: -61, hasExtendedStats: true)
        let first = unifi
        unifi.date = now
        let directory = APDirectory(snapshot: unifi)
        for part in [data.measurements.filter { $0.date < now.addingTimeInterval(-86_400) }, data.measurements] {
            data.issues.record(Diagnosis(rooms: RoomSummary.latest(rooms: data.rooms, measurements: part), allRooms: data.rooms, recordings: [walk, watch], unifi: unifi, directory: directory))
        }
        for i in data.issues.indices.prefix(5) { data.issues[i].fixes = [Issue.Fix(date: now.addingTimeInterval(-10 * 86_400), note: "Moved the access point out of the cupboard and lowered its power by one step")] }
        var home = HomeProfile()
        home.kind = .house
        home.areaM2 = 260
        home.problems = (0..<4).map { HomeProfile.Problem(text: "Calls drop most evenings, usually when somebody streams TV in the next room", rooms: [data.rooms[$0].id], when: "Evenings", devices: "Work laptop") }
        home.rooms = Dictionary(uniqueKeysWithValues: data.rooms.map { ($0.id, .init(floor: "First floor", use: "Video calls and streaming", hasAccessPoint: true)) })
        return PackageInput(data: data, recordings: [walk, watch], unifi: [first, unifi], directory: directory, home: home, number: 1, date: now)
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
                spotID: rooms.isEmpty ? nil : rooms[min(i / 30, rooms.count - 1)].id))
        }
        if rooms.count >= 3 {
            recording.scans = [(28, -61, -78), (58, -76, -58), (88, -80, -55)].enumerated().map { index, scan in
                let point = recording.points[scan.0]
                return RoomScan(date: point.date, spotID: rooms[index].id, link: point.sample!, heard: [
                    HeardNetwork(ssid: ssid, bssid: hallway5, rssi: scan.1, channel: 44, band: .ghz5, widthMHz: 80),
                    HeardNetwork(ssid: ssid, bssid: office5, rssi: scan.2, channel: 157, band: .ghz5, widthMHz: 80),
                ])
            }
        }
        return recording
    }
}
