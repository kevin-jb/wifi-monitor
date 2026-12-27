import Foundation

/// A made-up house with typical problems, for trying the app without walking around.
public enum DemoData {
    static let ssid = "Demo Home"
    static let hallway5 = "02:00:00:00:10:02", hallway2 = "02:00:00:00:10:01"
    static let office5 = "02:00:00:00:20:02"

    /// As read when a scan starts.
    public static let snapshot: UniFiSnapshot = {
        var snapshot = basics
        snapshot.networks = [
            .init(name: ssid, isOn: true, isForSmartHome: false, bands: [.ghz2, .ghz5], security: "WPA2 or WPA3, Personal", fastRoaming: false, bssTransition: false, bandSteering: false),
            .init(name: ssid + " Things", isOn: true, isForSmartHome: true, bands: [.ghz2], security: "WPA2 Personal", fastRoaming: false, bssTransition: false, bandSteering: false),
        ]
        let hall = "ap-hall", office = "ap-office"
        let devices: [(type: String?, band: Band, ap: String, signal: Int)] = [
            ("Smartphone", .ghz5, hall, -58), ("Smartphone", .ghz2, hall, -76), ("Tablet", .ghz5, hall, -66), ("Smart TV", .ghz5, hall, -52), ("Game Console", .ghz5, hall, -61),
            ("Printer", .ghz2, office, -55), ("IP Camera", .ghz2, hall, -82), ("Smart Speaker", .ghz2, hall, -63), ("Smart Plug", .ghz2, hall, -71), (nil, .ghz2, hall, -84), ("Laptop", .ghz5, office, -49),
        ]
        snapshot.devices = devices.map { .init(type: $0.type, band: $0.band, accessPointID: $0.ap, signalDBm: $0.signal) }
        snapshot.refused = []
        for index in snapshot.accessPoints.indices {
            for radio in snapshot.accessPoints[index].radios.indices { snapshot.accessPoints[index].radios[radio].minimumRSSI = .off }
        }
        return snapshot
    }()

    private static let basics = UniFiSnapshot(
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

    /// Records the suggestions as if you had used the app all along, with a fix between the
    /// two rounds of measurements.
    public static func recordIssues(in data: inout SavedData, snapshot: UniFiSnapshot = snapshot) {
        let dates = data.measurements.map(\.date)
        guard let first = dates.min(), let last = dates.max() else { return }
        let middle = first.addingTimeInterval(last.timeIntervalSince(first) / 2)
        let earlier = RoomSummary.latest(rooms: data.rooms, measurements: data.measurements.filter { $0.date < middle })
        data.issues.record(Diagnosis(rooms: earlier, allRooms: data.rooms, unifi: nil, directory: APDirectory(snapshot: snapshot)))
        for change in fixes(data.rooms) {
            guard let index = data.issues.firstIndex(where: { $0.id == change.issue }) else { continue }
            data.issues[index].fixes = [Issue.Fix(date: middle, note: change.note)]
        }
    }

    /// What the owner of the demo house filled in.
    public static func home(_ rooms: [Room]) -> HomeProfile {
        var home = HomeProfile()
        home.kind = .house
        home.areaM2 = 140
        home.floors = 2
        home.walls = .brick
        home.planDownMbps = 500
        home.planUpMbps = 50
        home.accessPointModels = "U6 Pro, U6 Mesh"
        home.isOwned = true
        home.canDrill = true
        home.canAddCable = true
        home.budget = "300"
        guard rooms.count >= 5 else { return home }
        home.routerRoom = rooms[0].id
        home.rooms = [
            rooms[0].id: .init(floor: "Ground", use: "Streaming", hasAccessPoint: false, hasNetworkSocket: true),
            rooms[1].id: .init(floor: "Ground", use: "Music and recipes", hasAccessPoint: false, hasNetworkSocket: false),
            rooms[2].id: .init(floor: "First", use: "Video calls", hasAccessPoint: true, hasNetworkSocket: false),
            rooms[3].id: .init(floor: "First", use: "Reading", hasAccessPoint: false, hasNetworkSocket: false),
            rooms[4].id: .init(floor: "Ground", use: "Charging the car", hasAccessPoint: false, hasNetworkSocket: false),
        ]
        home.problems = [
            .init(text: "Video calls freeze in the office", rooms: [rooms[2].id], when: "Every day", devices: "MacBook"),
            .init(text: "No Wi-Fi in the garage", rooms: [rooms[4].id], devices: "Everything"),
        ]
        return home
    }

    /// Everything the app would know about the demo house.
    public static func input(now: Date = Date()) -> PackageInput {
        var data = data(now: now), unifi = snapshot
        unifi.date = now
        recordIssues(in: &data, snapshot: unifi)
        let walk = walk(rooms: data.rooms, now: now), directory = APDirectory(snapshot: unifi)
        data.issues.record(Diagnosis(rooms: RoomSummary.latest(rooms: data.rooms, measurements: data.measurements), allRooms: data.rooms, recordings: [walk], unifi: unifi, directory: directory))
        return PackageInput(data: data, recordings: [walk], unifi: [unifi], directory: directory, home: home(data.rooms), number: 1, date: now)
    }

    /// A guided scan that's halfway through the demo house.
    public static func scan(_ data: SavedData, unifi: UniFiSnapshot?, now: Date = Date()) -> HomeScan {
        var scan = HomeScan(number: 1, kind: .full, rooms: data.rooms, routerRoom: data.rooms.first?.id, speedTests: HomeScan.firstSpots(data.rooms), warnings: [], unifi: unifi, now: now.addingTimeInterval(-900))
        for index in 0..<3 {
            guard let measurement = data.measurements.last(where: { $0.spotID == scan.steps[index].spotID }) else { continue }
            scan.set(index == 2 ? .skipped : .done(measurement.id), for: index)
        }
        return scan
    }

    /// What an AI could answer to the demo house's first package. One of the fixes comes
    /// without the warning it should have, so that the app adds its own.
    public static func analysis(now: Date = Date()) -> Analysis {
        Analysis(text: """
        **package-1**

        The Hallway access point does nearly all the work. It's loud on 2.4 GHz, so your Mac stays on it in the office and the bedroom although a better option is close by. The garage simply has no coverage.

        ```json
        {
          "package": "package-1",
          "summary": "The Hallway access point is so loud on 2.4 GHz that your Mac holds on to it in the office and the bedroom. The garage is a separate problem: nothing reaches it.",
          "causes": [
            {"text": "In the office your Mac stays on Hallway although Office is much stronger there. That explains the video calls that freeze.", "evidence": ["m-5", "finding-3", "walk-1"], "confidence": "high"},
            {"text": "Hallway's 2.4 GHz radio is on High, which draws your Mac to the slow band in the bedroom.", "evidence": ["m-6", "unifi-1"], "confidence": "medium"},
            {"text": "No access point is close enough to the garage.", "evidence": ["m-7"], "confidence": "high"}
          ],
          "fixes": [
            {"title": "Lower Hallway's 2.4 GHz power", "change": "In UniFi, set the transmit power of Hallway's 2.4 GHz radio from High to Low.", "setting": "power", "access_point": "ap-1", "places": ["spot-3a", "spot-4a"],
             "why": "Your Mac then notices sooner that another access point or band is better.", "evidence": ["finding-16", "m-6", "unifi-1"], "confidence": "high", "effort": "minutes", "cost": "free",
             "check": "Measure the bedroom again. It should be on 5 GHz.", "risk": "Wi-Fi is interrupted for a few seconds.", "undo": "Set the power back to High."},
            {"title": "Make your Mac leave Hallway sooner", "change": "Turn on Minimum RSSI for Hallway's 5 GHz radio, at -75 dBm.", "setting": "minimum_rssi", "access_point": "ap-1", "places": ["spot-3a"],
             "why": "Office is much stronger there, but your Mac doesn't switch by itself.", "evidence": ["m-5", "finding-3", "walk-1"], "confidence": "medium", "effort": "minutes", "cost": "free",
             "check": "Do the Walk Test again and watch for the switch on the way into the office.", "risk": "", "undo": ""},
            {"title": "Give the Office access point a cable", "change": "Run a network cable to the Office access point, or use a pair of adapters for the TV cable.", "setting": "placement", "access_point": "ap-2", "places": ["room-3"],
             "why": "It's connected by mesh, which halves its speed. You said that a new cable is possible.", "evidence": ["finding-15", "unifi-1"], "confidence": "medium", "effort": "day", "cost": "20 to 150 euros",
             "check": "Run a speed test in the office before and after.", "risk": "", "undo": ""},
            {"title": "Add an access point near the garage", "change": "Mount one on the ground floor, on the wall that's closest to the garage.", "setting": "hardware", "access_point": "", "places": ["room-5"],
             "why": "The signal is too weak for any setting to help.", "evidence": ["m-7", "finding-2"], "confidence": "high", "effort": "day", "cost": "100 to 180 euros",
             "check": "Measure the garage. -65 dBm or better is enough.", "risk": "", "undo": ""}
          ],
          "tests": [
            {"test": "drops", "place": "", "why": "To see whether the freezes also happen when your Mac stays in one place."},
            {"test": "room", "place": "spot-2b", "why": "The balcony door may improve once the power is lower."}
          ]
        }
        ```
        """, source: .claude, date: now)
    }

    /// Packages for finding out whether an AI gives good advice. What it should say is known,
    /// because the house is made up.
    public static func packages(now: Date = Date()) throws -> [(name: String, draft: PackageDraft)] {
        func changed(_ draft: PackageDraft, _ change: (inout ScanPackage) -> Void) throws -> PackageDraft {
            var draft = draft
            change(&draft.package)
            draft.json = try draft.package.json()
            return draft
        }
        // Without the app's findings, so that the AI has to work from the measurements.
        let a = try changed(PackageBuilder.build(input(now: now))) {
            $0.findings = .unknown
            $0.rules = .unknown
            $0.contains.removeAll { $0 == "findings" }
            $0.gaps.append(.init(what: "findings", where: "home", why: "left out on purpose"))
        }
        // With one finding that is wrong: the living room has the best signal of all.
        var rented = input(now: now)
        rented.number = 2
        rented.home.isOwned = false
        rented.home.canDrill = false
        rented.home.canAddCable = false
        let b = try changed(PackageBuilder.build(rented)) { package in
            let list = package.findings.value ?? [], evidence = package.measurements.last { $0.spot == "spot-1a" }
            package.findings = .known(list + [.init(id: "finding-\(list.count + 1)", kind: Finding.Topic.weak.rawValue, severity: "warning", about: ["spot-1a"], band: "any", evidence: [evidence?.id ?? ""],
                                                    seen: 1, checks: 1, cameBack: false, lastSeen: evidence?.measuredAt ?? "")])
            package.rules = .known(PackageBuilder.rules(package.findings.value ?? []))
        }
        var large = largeHome(now: now)
        large.number = 3
        return try [("A-cable-allowed", a), ("B-cable-ruled-out", b), ("Large", PackageBuilder.build(large))]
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
                // In steps, because the compiler takes long for all of it at once.
                let samples = (0..<25).map {
                    WifiSample(date: date.addingTimeInterval(Double($0)), ssid: ssid, bssid: link.bssid, rssi: link.rssi - 12 + better + $0 % 5, noise: -90 - $0 % 3, txRateMbps: 432.4 + Double($0 % 4) * 72,
                               channel: link.channel, band: link.band, widthMHz: 80, phyMode: "Wi-Fi 6E")
                }
                let neighbours = (0..<24).map { i in
                    HeardNetwork(ssid: "Neighbour \(i)", bssid: "06:0\(i / 10):0\(i % 10):00:00:01", rssi: -62 - i % 9, channel: i < 12 ? 1 + i : 36 + (i - 12) * 4, band: i < 12 ? .ghz2 : .ghz5, widthMHz: 20)
                }
                var m = RoomMeasurement(spotID: room.id, date: date, samples: samples, gatewayPing: PingResult(host: "192.0.2.1", sent: 70, received: 69, timesMs: times), internetPing: PingResult(host: "1.1.1.1", sent: 50, received: 50, timesMs: times.map { $0 + 11.3 }),
                speed: SpeedResult(downMbps: 410.2 - Double(r) * 31, upMbps: 41.9, responsivenessRPM: 240, idleLatencyMs: 14.2),
                heard: (0..<6).map { own(r, $0) } + neighbours)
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
        unifi.networks = (0..<3).map { .init(name: $0 == 0 ? ssid : "\(ssid) \($0)", isOn: true, isForSmartHome: $0 == 1, bands: [.ghz2, .ghz5, .ghz6], security: "WPA2 or WPA3, Personal", fastRoaming: true, bssTransition: true, bandSteering: false) }
        unifi.devices = (0..<45).map { .init(type: ["Smartphone", "Smart Speaker", "Laptop"][$0 % 3], band: $0 % 2 == 0 ? .ghz2 : .ghz5, accessPointID: "ap-\($0 % 6)", signalDBm: -50 - $0 % 35) }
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
