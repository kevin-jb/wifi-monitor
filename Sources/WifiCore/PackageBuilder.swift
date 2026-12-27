import Foundation

/// What a package is made from.
public struct PackageInput: Sendable {
    public var data: SavedData
    /// Without a scan, the latest Walk Test and the latest Drop Monitor recording are used.
    public var recordings: [Recording]
    /// Oldest first. A scan brings its own.
    public var unifi: [UniFiSnapshot]
    public var directory: APDirectory
    public var home: HomeProfile
    /// Replaces the names of rooms, spots and access points.
    public var hidesNames = false
    /// Its measurements and recordings are used instead of the latest.
    public var scan: HomeScan?
    public var number: Int
    public var date: Date
    public var timeZone: TimeZone

    public init(data: SavedData, recordings: [Recording], unifi: [UniFiSnapshot], directory: APDirectory, home: HomeProfile,
                hidesNames: Bool = false, scan: HomeScan? = nil, number: Int, date: Date = Date(), timeZone: TimeZone = .current) {
        self.data = data
        self.recordings = recordings
        self.unifi = unifi
        self.directory = directory
        self.home = home
        self.hidesNames = hidesNames
        self.scan = scan
        self.number = number
        self.date = date
        self.timeZone = timeZone
    }
}

/// A package for you to review. It only becomes a real one when you share it.
public struct PackageDraft: Equatable, Sendable {
    public var package: ScanPackage
    /// Exactly what would be shared.
    public var json: Data
    /// Which saved record each short ID stands for. Never shared.
    public var ids: [String: String]
    /// What was replaced in the text you typed.
    public var replaced: [Replacement]

}

/// One you shared. It never changes.
public struct SavedPackage: Equatable, Identifiable, Sendable {
    public var number: Int
    public var draft: PackageDraft
    public var id: Int { number }

    public init(number: Int, draft: PackageDraft) {
        self.number = number
        self.draft = draft
    }

    /// The kinds of data that weren't in this one. They deserve a closer look.
    public func newKinds(in package: ScanPackage) -> Set<String> { Set(package.contains).subtracting(draft.package.contains) }

    public func date(in timeZone: TimeZone = .current) -> Date? { PackageBuilder.formatter(timeZone).date(from: draft.package.madeAt) }
}

public struct PackageBuilder {
    static let fixLimit = 10
    /// Far more would hardly help, and a busy home has a hundred.
    static let deviceLimit = 30

    /// Each once, because a busy home can have the same kind of finding in every room.
    static func rules(_ findings: [ScanPackage.Finding]) -> [String: String] {
        Dictionary(findings.compactMap { finding in Finding.Topic(rawValue: finding.kind).map { (finding.kind, $0.rule) } }) { first, _ in first }
    }

    private let input: PackageInput
    private let tests: Set<String>
    private let names: ShareNames
    private let typed: TypedText
    /// Those this Mac was on.
    private let usedNetworks: Set<String>
    private let formatter: DateFormatter
    private var ids: [String: String] = [:]
    /// The other way round.
    private var shortIDs: [String: String] = [:]
    private var replaced: [Replacement] = []
    private var gaps: [ScanPackage.Gap] = []
    /// By `APDirectory.identity`, in the order of their IDs.
    private var accessPoints: [(identity: String, name: String)] = []

    public static func build(_ input: PackageInput) throws -> PackageDraft {
        var builder = PackageBuilder(input)
        let package = builder.package()
        return PackageDraft(package: package, json: try package.json(), ids: builder.ids, replaced: builder.replaced)
    }

    private init(_ given: PackageInput) {
        var input = given
        if let scan = input.scan { input.unifi = [scan.unifiAtStart, scan.unifiAtEnd].compactMap { $0 } }
        self.input = input
        tests = input.data.tests
        let around = Surroundings(measurements: input.data.measurements, recordings: input.recordings), home = input.home
        let words = input.data.issues.flatMap(\.fixes).map(\.note) + home.problems.flatMap { [$0.text, $0.when, $0.devices] } + [home.budget, home.mustStay]
        names = ShareNames(directory: input.directory, addresses: around.addresses, text: words, hidesNames: input.hidesNames)

        let places = input.data.places
        var hidden: [String: String] = [:]
        if input.hidesNames {
            for ap in input.directory.accessPoints { hidden[ap.name] = names.accessPoint(ap) }
            let sameSpot = Dictionary(grouping: places.filter { !$0.spotName.isEmpty }) { $0.spotName.lowercased() }
            for (index, room) in input.data.rooms.enumerated() {
                for (number, place) in room.places.enumerated() where !place.spotName.isEmpty {
                    hidden[place.spotName] = sameSpot[place.spotName.lowercased()]!.count > 1 ? "a spot" : Self.hiddenName(room: index, spot: number)
                }
            }
            // Last, because a room's name matters most if two are alike.
            for (index, room) in input.data.rooms.enumerated() { hidden[room.name] = Self.hiddenName(room: index) }
        }
        usedNetworks = around.ownNetworks
        let ownNetworks = usedNetworks.union(input.unifi.flatMap { $0.networks ?? [] }.map(\.name))
        typed = TypedText(names: names, ownNetworks: ownNetworks, otherNetworks: around.otherNetworks.subtracting(ownNetworks),
                          keep: Set(places.flatMap { [$0.roomName, $0.spotName] } + input.directory.accessPoints.map(\.name)), hidden: hidden)
        formatter = Self.formatter(input.timeZone)
    }

    static func formatter(_ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }

    // MARK: Everything together

    private mutating func package() -> ScanPackage {
        let rooms = self.rooms()
        for ap in input.directory.accessPoints.map({ (identity: $0.name, name: names.accessPoint($0)) }).sorted(by: { ($0.name, $0.identity) < ($1.name, $1.identity) }) {
            _ = accessPoint(identity: ap.identity, name: ap.name)
        }
        let current = currentMeasurements(), chosen = chosenMeasurements(current)
        let measurements = chosen.map { measurement($0) }
        for place in input.data.places where !current.contains(where: { $0.spotID == place.id }) { gap("measurement", place: place.id, reason(.spot(place.id, speedTest: false))) }
        if let deleted = input.scan?.deletedSpots, deleted > 0 { gap(Diagnosis.count(deleted, "spot", "spots"), "deleted after the scan started") }
        let walk = recording(.walk), watch = recording(.watch)
        let walked = Known(walk.map { self.walk($0) }), dropped = Known(watch.map { drops($0) })
        if walk == nil { gap("Walk Test", reason(.walk)) }
        if watch == nil { gap("Drop Monitor recording", input.scan == nil ? "not made" : input.scan?.watch == nil ? "not attached to the scan" : "deleted or marked as a test") }
        let unifi = input.unifi.isEmpty ? Known<[ScanPackage.UniFiReading]>.unknown : .known(input.unifi.map { reading($0) })
        if input.unifi.isEmpty { gap("UniFi readings", "UniFi isn't connected") }
        else if let scan = input.scan, scan.unifiAtStart == nil || scan.unifiAtEnd == nil { gap("UniFi reading at the \(scan.unifiAtStart == nil ? "start" : "end")", "UniFi didn't answer") }
        let refused = input.unifi.reduce(into: [UniFiSnapshot.Refusal]()) { all, snapshot in
            for refusal in snapshot.refused ?? [] where !all.contains(where: { $0.what == refusal.what }) { all.append(refusal) }
        }
        for refusal in refused { gap(refusal.what.missing, "UniFi didn't send this (\(message(refusal.reason)))") }
        if let last = input.unifi.last, !last.hasExtendedStats, !refused.contains(where: { $0.what == .power }) { gap(UniFiSnapshot.Refusal.What.power.missing, "UniFi didn't offer them") }
        let networks = Known(input.unifi.first { $0.networks != nil }.map { self.networks($0.networks!) }), devices = Known(input.unifi.first { $0.devices != nil }.map { self.devices($0) })
        if networks == .unknown, devices == .unknown, !input.unifi.isEmpty, !refused.contains(where: { $0.what == .networks || $0.what == .signals }) { gap("Wi-Fi settings and other devices", "only read when a guided scan starts") }

        let hasChecks = !measurements.isEmpty || walk != nil || watch != nil || !input.unifi.isEmpty
        let findings = hasChecks ? Known.known(self.findings()) : .unknown, history = self.history()
        let problems = self.problems()
        let dates = chosen.map(\.measurement.date) + [walk, watch].compactMap { $0?.start }
        let home = self.home(), limits = self.limits()
        let contains: [(String, Bool)] = [
            ("home", home != Self.nothingSaid.home), ("limits", limits != Self.nothingSaid.limits), ("problems", !problems.isEmpty), ("measurements", !measurements.isEmpty), ("speed tests", measurements.contains { $0.speed != .unknown }),
            ("access points heard", measurements.contains { $0.heard != .unknown }), ("UniFi readings", unifi != .unknown), ("Wi-Fi settings", networks != .unknown), ("other devices", devices != .unknown),
            ("Walk Test", walk != nil), ("Drop Monitor recording", watch != nil), ("findings", findings.value?.isEmpty == false), ("earlier fixes", !history.isEmpty),
        ]
        return ScanPackage(
            package: "package-\(input.number)", madeAt: time(input.date), contains: contains.filter(\.1).map(\.0),
            scan: input.scan.map { scan in
                .init(kind: scan.kind.rawValue, startedAt: .known(time(scan.started)), finishedAt: Known(scan.finished.map(time)), warnings: .known(scan.warnings.map(\.rawValue).sorted()))
            } ?? .init(kind: "separate", startedAt: Known(dates.min().map(time)), finishedAt: Known(dates.max().map(time)), warnings: .unknown),
            home: home, limits: limits, problems: problems, rooms: rooms, measurements: measurements,
            accessPoints: accessPointList(), unifi: unifi, networks: networks, otherDevices: devices, walk: walked, drops: dropped, findings: findings, rules: Known(findings.value.map(Self.rules)), history: history, gaps: gaps)
    }

    // MARK: What you typed

    private mutating func short(_ text: String) -> String { keep(typed.short(text.trimmingCharacters(in: .whitespacesAndNewlines))) }
    private mutating func long(_ text: String) -> String { keep(typed.long(text.trimmingCharacters(in: .whitespacesAndNewlines))) }
    private mutating func keep(_ result: TypedText.Result) -> String {
        for replacement in result.replaced where !replaced.contains(replacement) { replaced.append(replacement) }
        return result.text
    }
    /// What a test said when it failed, which can name an address.
    private func message(_ text: String) -> String { typed.short(names.clean(text)).text }
    private func unlessEmpty(_ text: String) -> Known<String> { text.isEmpty ? .unknown : .known(text) }

    private static let nothingSaid = (
        home: ScanPackage.Home(type: .unknown, areaM2: .unknown, floors: .unknown, walls: .unknown, internetPlanMbps: .init(down: .unknown, up: .unknown), routerModel: .unknown, accessPointModels: .unknown),
        limits: ScanPackage.Limits(ownership: .unknown, drillingPossible: .unknown, newCablePossible: .unknown, budget: .unknown, mustStay: .unknown)
    )

    private mutating func home() -> ScanPackage.Home {
        let home = input.home
        return .init(type: Known(home.kind?.rawValue), areaM2: Self.tenth(home.areaM2), floors: Known(home.floors), walls: Known(home.walls?.rawValue),
                     internetPlanMbps: .init(down: Self.tenth(home.planDownMbps), up: Self.tenth(home.planUpMbps)),
                     routerModel: unlessEmpty(short(home.routerModel)), accessPointModels: unlessEmpty(short(home.accessPointModels)))
    }

    private mutating func limits() -> ScanPackage.Limits {
        let home = input.home
        return .init(ownership: Known(home.isOwned.map { $0 ? "own" : "rent" }), drillingPossible: Known(home.canDrill), newCablePossible: Known(home.canAddCable),
                     budget: unlessEmpty(long(home.budget)), mustStay: unlessEmpty(long(home.mustStay)))
    }

    private mutating func problems() -> [ScanPackage.Problem] {
        var list: [ScanPackage.Problem] = []
        for problem in input.home.problems {
            let rooms = input.data.rooms.filter { problem.rooms.contains($0.id) }.compactMap { shortIDs[$0.id.uuidString + "/room"] }
            let text = long(problem.text), when = long(problem.when), devices = long(problem.devices)
            guard !text.isEmpty || !rooms.isEmpty || !when.isEmpty || !devices.isEmpty || problem.connectionDrops else { continue }
            let id = assign("problem-\(list.count + 1)", problem.id.uuidString)
            list.append(.init(id: id, text: unlessEmpty(text), rooms: rooms, when: unlessEmpty(when), devices: unlessEmpty(devices), connectionDrops: problem.connectionDrops))
        }
        return list
    }

    // MARK: Rooms

    private static func hiddenName(room: Int, spot: Int? = nil) -> String {
        "Room \(room + 1)" + (spot.map { " (spot \(letters($0).uppercased()))" } ?? "")
    }

    /// a to z, then aa, ab and so on.
    private static func letters(_ index: Int) -> String {
        let letter = String(UnicodeScalar(UInt8(97 + index % 26)))
        return index < 26 ? letter : letters(index / 26 - 1) + letter
    }

    private mutating func rooms() -> [ScanPackage.Room] {
        let router = input.home.routerRoom.flatMap { id in input.data.rooms.contains { $0.id == id } ? id : nil }
        var list: [ScanPackage.Room] = []
        for (index, room) in input.data.rooms.enumerated() {
            let answers = input.home.rooms[room.id] ?? .init(), number = index + 1
            // The first spot has the room's own ID, so tell the two apart.
            let id = assign("room-\(number)", room.id.uuidString, key: room.id.uuidString + "/room")
            var spots: [ScanPackage.Spot] = []
            for (position, place) in room.places.enumerated() {
                let name = place.spotName.isEmpty ? "" : input.hidesNames ? "spot \(Self.letters(position).uppercased())" : short(place.spotName)
                spots.append(.init(id: assign("spot-\(number)\(Self.letters(position))", place.id.uuidString), name: unlessEmpty(name)))
            }
            list.append(.init(id: id, name: input.hidesNames ? Self.hiddenName(room: index) : short(room.name), floor: unlessEmpty(long(answers.floor)), use: unlessEmpty(long(answers.use)),
                              hasRouter: Known(router.map { $0 == room.id }), hasAccessPoint: Known(answers.hasAccessPoint), hasNetworkSocket: Known(answers.hasNetworkSocket), spots: spots))
        }
        return list
    }

    // MARK: Measurements

    /// The scan's, or each spot's latest.
    private func currentMeasurements() -> [RoomMeasurement] {
        let data = input.data
        guard let scan = input.scan else { return RoomSummary.latest(rooms: data.rooms, measurements: data.measurements, tests: tests).map(\.measurement) }
        let ids = Set(scan.steps.compactMap { step -> UUID? in if step.task != .walk, case .done(let id) = step.state { id } else { nil } })
        return data.measurements.filter { ids.contains($0.id) && !tests.contains($0.id.uuidString) }
    }

    /// Why a step has no result.
    private func reason(_ task: HomeScan.Step.Task) -> String {
        guard let scan = input.scan else { return "not made" }
        let step = scan.steps.first { if case .spot(let id, _) = task { $0.spotID == id } else { $0.task == .walk } }
        switch step?.state {
        case nil: return "not part of this scan"
        case .pending: return "not done yet"
        case .skipped: return "skipped"
        case .failed(let why): return "failed: " + message(why)
        case .done(let id): return tests.contains(id.uuidString) ? "marked as a test" : "deleted"
        }
    }

    /// And the one in which an open problem was last seen, if that's an older one.
    private func chosenMeasurements(_ current: [RoomMeasurement]) -> [RoomSummary] {
        let data = input.data, best = current.compactMap { $0.speed?.downMbps }.max()
        var chosen = Set(current.map(\.id))
        for issue in data.issues where issue.state(tests: tests)?.status == .open {
            if let source = issue.checks.last(where: { $0.finding != nil && !tests.contains($0.source.id) })?.source, source.kind == .measurement, let id = UUID(uuidString: source.id) { chosen.insert(id) }
        }
        return data.places.flatMap { place in
            data.measurements.filter { $0.spotID == place.id && chosen.contains($0.id) }.sorted { $0.date < $1.date }
                .compactMap { RoomSummary(place: place, measurement: $0, bestDownMbps: best) }
        }
    }

    private mutating func measurement(_ summary: RoomSummary) -> ScanPackage.Measurement {
        let m = summary.measurement, samples = m.samples, link = summary.link
        let speed = m.speed.map {
            ScanPackage.Speed(downMbps: Self.tenth($0.downMbps), upMbps: Self.tenth($0.upMbps), responsivenessRpm: Self.tenth($0.responsivenessRPM), idleDelayMs: Self.tenth($0.idleLatencyMs))
        }
        let notTested = m.problems.map(message)
        if m.speed == nil { gap("speed test", place: summary.id, notTested.isEmpty ? "not run" : "not run or not finished, see not_tested") }
        if (m.gatewayPing?.sent ?? 0) == 0 { gap("router ping", place: summary.id, "not run") }
        if (m.internetPing?.sent ?? 0) == 0 { gap("internet ping", place: summary.id, "not run") }
        if (m.dns?.sent ?? 0) == 0 { gap("name lookups", place: summary.id, "not run") }
        if link.bssid == nil { gap("access point", place: summary.id, "macOS hid it, because Location isn't allowed") }
        let heard = self.heard(m.heard, summary.typicalLink, at: m.date)
        if heard == .unknown { gap("access point scan", place: summary.id, "the scan failed, or macOS hid the names") }
        return .init(
            id: assign("m-\(shortIDs.values.count { $0.hasPrefix("m-") } + 1)", m.id.uuidString),
            room: shortIDs[summary.place.roomID.uuidString + "/room"] ?? "", spot: shortIDs[summary.id.uuidString] ?? "", measuredAt: time(m.date), score: summary.score,
            accessPoint: Known(link.bssid.map { accessPoint($0) }), band: Known(link.band?.rawValue), channel: Known(link.channel), widthMhz: Known(link.widthMHz), wifiGeneration: Known(link.phyMode),
            signalDbm: Self.numbers(samples.map { Double($0.rssi) }, worst: 0), noiseDbm: Self.numbers(samples.compactMap(\.noise).map(Double.init), worst: 1), linkRateMbps: Self.numbers(samples.compactMap(\.txRateMbps), worst: 0),
            routerPing: Self.ping(m.gatewayPing), internetPing: Self.ping(m.internetPing), nameLookups: Self.ping(m.dns), speed: Known(speed), heard: heard,
            onEthernetOrVpn: m.otherRouteActive, justJoinedWifi: Known(m.afterReconnect), notTested: notTested)
    }

    private mutating func heard(_ heard: [HeardNetwork], _ link: WifiSample, at date: Date) -> Known<ScanPackage.Heard> {
        guard heard.contains(where: { $0.bssid != nil }) else { return .unknown }
        let own = AccessPointScan(date: date, heard: heard, link: link).radios(directory: input.directory).map { radio in
            ScanPackage.HeardAccessPoint(accessPoint: accessPoint(radio.bssid), band: radio.band.rawValue, channel: radio.channel, signalDbm: radio.rssi)
        }
        struct Channel: Hashable { var band: Band; var number: Int }
        let others = Dictionary(grouping: Diagnosis.neighbours(of: link, heard: heard, directory: input.directory)) { Channel(band: $0.band, number: $0.channel) }
            .sorted { ($0.key.band.rawValue, $0.key.number) < ($1.key.band.rawValue, $1.key.number) }
            .map { channel, networks in
                ScanPackage.Neighbours(band: channel.band.rawValue, channel: channel.number, count: Set(networks.compactMap { $0.bssid.map(input.directory.identity) }).count,
                                       strongestDbm: networks.map(\.rssi).max()!)
            }
        return .known(.init(accessPoints: own, neighbours: others))
    }

    // MARK: Access points

    private mutating func accessPoint(_ bssid: String) -> String {
        accessPoint(identity: input.directory.identity(bssid), name: names.accessPoint(bssid))
    }

    private mutating func accessPoint(identity: String, name: String) -> String {
        if let known = accessPoints.firstIndex(where: { $0.identity == identity }) { return "ap-\(known + 1)" }
        accessPoints.append((identity, name))
        return assign("ap-\(accessPoints.count)", identity, key: identity + "/ap")
    }

    /// One in a UniFi reading, which may have been renamed since.
    private mutating func accessPoint(_ ap: AccessPoint) -> String {
        let known = input.directory.accessPoints.first { $0.id == ap.id } ?? ap
        return accessPoint(identity: known.name, name: names.accessPoint(known))
    }

    private mutating func accessPointList() -> [ScanPackage.AccessPoint] {
        var list: [ScanPackage.AccessPoint] = []
        for (index, ap) in accessPoints.enumerated() {
            let known = input.directory.accessPoints.first { $0.name == ap.identity }
            // Only a reading knows how it is now.
            let current = known.flatMap { known in input.unifi.last?.accessPoints.first { $0.id == known.id } }
            let name = short(ap.name)
            list.append(.init(id: "ap-\(index + 1)", name: name.isEmpty ? "Unnamed" : name, model: unlessEmpty(short(known?.model ?? "")), online: Known(current?.online),
                              connectedBy: Known(current?.wirelessUplink.map { $0 ? "mesh" : "cable" }), updateAvailable: Known(current?.firmwareUpdatable)))
        }
        return list
    }

    private mutating func reading(_ snapshot: UniFiSnapshot) -> ScanPackage.UniFiReading {
        let id = assign("unifi-\(shortIDs.values.count { $0.hasPrefix("unifi-") } + 1)", CheckSource(snapshot).id)
        var radios: [ScanPackage.Radio] = []
        for ap in snapshot.accessPoints {
            let short = accessPoint(ap)
            for radio in ap.radios {
                let setting = radio.powerMode.flatMap { ["low", "medium", "high", "auto", "custom", "disabled"].contains($0) ? $0 : nil }
                radios.append(.init(accessPoint: short, band: radio.band.rawValue, channel: Known(radio.channel), widthMhz: Known(radio.widthMHz), powerDbm: Known(radio.txPowerDBm), powerSetting: Known(setting),
                                    airtimePercent: Self.tenth(radio.utilizationPercent), retriesPercent: Self.tenth(radio.retriesPercent), devices: Known(radio.clientCount),
                                    minimumRssi: Known(radio.minimumRSSI.map { if case .dBm(let limit) = $0 { "\(limit) dBm" } else { "off" } })))
            }
        }
        radios.sort { ($0.accessPoint.count, $0.accessPoint, $0.band) < ($1.accessPoint.count, $1.accessPoint, $1.band) }
        let mine = snapshot.accessPoints.first { $0.id == snapshot.thisMacAccessPointID }.map { accessPoint($0) }
        let mac = mine != nil || snapshot.thisMacSignalAtAP != nil ? ScanPackage.ThisMac(accessPoint: Known(mine), signalDbm: Known(snapshot.thisMacSignalAtAP)) : nil
        return .init(id: id, readAt: time(snapshot.date), radios: radios, thisMac: Known(mac))
    }

    private mutating func networks(_ networks: [UniFiSnapshot.Network]) -> [ScanPackage.WifiNetwork] {
        networks.enumerated().map { index, network in
            .init(id: assign("network-\(index + 1)", network.name, key: "network \(index)"), isOn: Known(network.isOn), usedByThisMac: usedNetworks.isEmpty ? .unknown : .known(usedNetworks.contains(network.name)),
                  forSmartHome: Known(network.isForSmartHome), bands: Known(network.bands?.map(\.rawValue)), security: Known(network.security),
                  fastRoaming: Known(network.fastRoaming), bssTransition: Known(network.bssTransition), bandSteering: Known(network.bandSteering))
        }
    }

    /// The weakest first, because those are the ones with problems.
    private mutating func devices(_ snapshot: UniFiSnapshot) -> [ScanPackage.OtherDevice] {
        var devices: [ScanPackage.OtherDevice] = (snapshot.devices ?? []).map { device in
            let ap = snapshot.accessPoints.first { $0.id == device.accessPointID }.map { accessPoint($0) }
            return .init(id: "", type: Known(device.type.map(message)), accessPoint: Known(ap), band: Known(device.band?.rawValue), signalDbm: Known(device.signalDBm))
        }
        func order(_ d: ScanPackage.OtherDevice) -> (Int, String, String, String) { (d.signalDbm.value ?? 0, d.type.value ?? "", d.accessPoint.value ?? "", d.band.value ?? "") }
        devices.sort { order($0) < order($1) }
        if devices.count > Self.deviceLimit {
            gap(Diagnosis.count(devices.count - Self.deviceLimit, "other device", "other devices"), "only the \(Self.deviceLimit) with the weakest signal are included")
            devices.removeLast(devices.count - Self.deviceLimit)
        }
        for index in devices.indices { devices[index].id = assign("device-\(index + 1)", "", key: "device \(index)") }
        return devices
    }

    // MARK: Recordings

    /// The scan's, or the latest.
    private func recording(_ kind: Recording.Kind) -> Recording? {
        let usable = input.recordings.filter { $0.kind == kind && !$0.points.isEmpty && !tests.contains($0.id.uuidString) }
        guard let scan = input.scan else { return usable.max { $0.start! < $1.start! } }
        let ids = kind == .watch ? [scan.watch] : scan.steps.map { step -> UUID? in if step.task == .walk, case .done(let id) = step.state { id } else { nil } }
        return usable.first { ids.contains($0.id) }
    }

    private mutating func walk(_ recording: Recording) -> ScanPackage.Walk {
        let id = assign("walk-1", recording.id.uuidString), directory = input.directory
        let events = RecordingAnalysis.events(in: recording, directory: directory)
        var visits: [ScanPackage.Visit] = []
        for visit in RecordingAnalysis.visits(in: recording, events: events) {
            guard let place = input.data.places.first(where: { $0.id == visit.spotID }) else { continue }
            var switches: [ScanPackage.Switch] = []
            for change in visit.switches {
                let roam = change.roam
                switches.append(.init(afterSeconds: Int(change.after.rounded()), from: accessPoint(roam.from), to: accessPoint(roam.to), signalBeforeDbm: roam.rssiBefore, signalAfterDbm: roam.rssiAfter,
                                      lostReplies: roam.lostProbes, late: roam.wasLate))
            }
            var stronger: Known<[ScanPackage.Stronger]> = .unknown
            if let scan = visit.scan, RoomRoaming(link: scan.link, heard: scan.heard, directory: directory) != nil {
                let better = Diagnosis.betterAccessPoint(than: scan.link, heard: scan.heard, directory: directory)
                stronger = .known(better.map { [.init(accessPoint: accessPoint($0.bssid ?? ""), band: $0.band.rawValue, signalDbm: $0.rssi, strongerByDb: $0.rssi - scan.link.rssi)] } ?? [])
            }
            visits.append(.init(id: "visit-\(visits.count + 1)", room: shortIDs[place.roomID.uuidString + "/room"] ?? "", spot: shortIDs[place.id.uuidString] ?? "", startedAt: time(visit.start),
                                seconds: Int(visit.end.timeIntervalSince(visit.start).rounded()), typicalSignalDbm: Known(visit.typical), weakestSignalDbm: Known(visit.weakest),
                                accessPoint: Known(visit.lastBSSID.map { accessPoint($0) }), switches: switches, strongerAccessPoint: stronger))
        }
        return .init(id: id, startedAt: time(recording.start!), minutes: Self.tenth(RecordingAnalysis.activeTime(of: recording) / 60), visits: visits, problems: troubles(events, in: id, prefix: "walk-problem"))
    }

    private mutating func drops(_ recording: Recording) -> ScanPackage.Drops {
        let id = assign("drops-1", recording.id.uuidString)
        return .init(id: id, startedAt: time(recording.start!), minutes: Self.tenth(RecordingAnalysis.activeTime(of: recording) / 60),
                     problems: troubles(RecordingAnalysis.events(in: recording, directory: input.directory), in: id, prefix: "drop"))
    }

    private mutating func troubles(_ events: [RecordingEvent], in recording: String, prefix: String) -> [ScanPackage.Trouble] {
        let all = events.filter(\.isTrouble), left = all.count - Report.problemLimit
        if left > 0 { gaps.append(.init(what: Diagnosis.count(left, "older problem", "older problems"), where: recording, why: "only the newest \(Report.problemLimit) are included")) }
        return all.suffix(Report.problemLimit).enumerated().map { index, event in
            var loss: Double?, delay: Double?
            if case .degraded(let trouble) = event.kind {
                switch trouble.problem {
                case .patchy(let percent): loss = percent
                case .slow(let ms): delay = ms
                }
            }
            return .init(id: "\(prefix)-\(index + 1)", startedAt: time(event.start), seconds: Self.tenth(event.duration), cause: Self.cause(event.kind), signalDbm: Known(event.rssi),
                         lostPercent: Self.tenth(loss), delayMs: Self.tenth(delay))
        }
    }

    private static func cause(_ kind: RecordingEvent.Kind) -> String {
        switch kind {
        case .disconnected: return "wifi_disconnected"
        case .routerUnreachable: return "router_not_answering"
        case .internetDown: return "internet_down"
        case .unexplainedOutage: return "connection_lost_side_unknown"
        case .namesFailing: return "name_lookups_failing"
        case .roam(let roam): return roam.wasLate ? "late_switch" : "interrupted_switch"
        case .degraded(let trouble):
            let side = switch trouble.side {
            case .wifi: "wifi"
            case .internet: "internet"
            case .unknown: "connection"
            }
            if case .patchy = trouble.problem { return side + "_patchy" }
            return side + "_slow"
        }
    }

    // MARK: Findings

    private mutating func findings() -> [ScanPackage.Finding] {
        var list: [ScanPackage.Finding] = []
        for state in input.data.issues.states(tests: tests) where state.status == .open {
            guard let issue = input.data.issues.first(where: { $0.id == state.id }) else { continue }
            var evidence: [String] = []
            for check in issue.checks where check.finding != nil && !tests.contains(check.source.id) {
                if let id = shortIDs[check.source.id], !evidence.contains(id) { evidence.append(id) }
            }
            let finding = state.finding
            list.append(.init(id: assign("finding-\(list.count + 1)", issue.id), kind: finding.topic.rawValue, severity: finding.severity.name, about: about(finding), band: finding.band?.rawValue ?? "any",
                              evidence: evidence, seen: state.seen, checks: state.total, cameBack: state.cameBack, lastSeen: time(state.lastSeen)))
        }
        return list
    }

    private mutating func about(_ finding: Finding) -> [String] {
        if let ap = finding.accessPointID.flatMap({ id in input.directory.accessPoints.first { $0.id == id } }) { return [accessPoint(ap)] }
        return input.data.places.filter { finding.spotIDs.contains($0.id) }.compactMap { shortIDs[$0.id.uuidString] }
    }

    private mutating func history() -> [ScanPackage.Fix] {
        let states = Dictionary(uniqueKeysWithValues: input.data.issues.states(tests: tests).map { ($0.id, $0) })
        var fixes: [(issue: Issue, finding: Finding, fix: Issue.Fix)] = []
        for issue in input.data.issues {
            guard let state = states[issue.id], state.status != .dismissed else { continue }
            fixes += issue.fixes.map { (issue, state.finding, $0) }
        }
        var list: [ScanPackage.Fix] = []
        for (issue, finding, fix) in fixes.sorted(by: { ($1.fix.date, $0.issue.id) < ($0.fix.date, $1.issue.id) }).prefix(Self.fixLimit) {
            let compared = RoomComparison.around(fix.date, rooms: input.data.rooms, measurements: input.data.measurements, tests: tests)
            list.append(.init(id: assign("fix-\(list.count + 1)", fix.id.uuidString), fixedAt: time(fix.date), kind: finding.topic.rawValue, about: about(finding), note: unlessEmpty(long(fix.note)),
                              cameBack: issue.checks.contains { $0.finding != nil && !tests.contains($0.source.id) && $0.source.date > fix.date },
                              spots: compared.map { change in
                                  .init(spot: shortIDs[change.id.uuidString] ?? "", scoreBefore: change.before.score, scoreAfter: change.after.score, signalBeforeDbm: change.before.rssi, signalAfterDbm: change.after.rssi,
                                        result: change.verdict == .better ? "better" : change.verdict == .worse ? "worse" : "same")
                              }))
        }
        return list
    }

    // MARK: Small parts

    private mutating func assign(_ id: String, _ saved: String, key: String? = nil) -> String {
        ids[id] = saved
        shortIDs[key ?? saved] = id
        return id
    }

    private mutating func gap(_ what: String, place: UUID? = nil, _ why: String) {
        gaps.append(.init(what: what, where: place.flatMap { shortIDs[$0.uuidString] } ?? "home", why: why))
    }

    /// Local and without a time zone, so that it matches a provider's log.
    private func time(_ date: Date) -> String { formatter.string(from: date) }

    private static func tenth(_ value: Double) -> Double { (value * 10).rounded() / 10 + 0 }
    private static func tenth(_ value: Double?) -> Known<Double> { Known(value.flatMap { $0.isFinite ? tenth($0) : nil }) }

    /// `worst` is the percentile that counts as the worst, from 0 to 1.
    private static func numbers(_ values: [Double], worst: Double) -> Known<ScanPackage.Numbers> {
        guard let typical = Stats.median(values), let bad = Stats.percentile(values, worst), let low = Stats.percentile(values, 0.1), let high = Stats.percentile(values, 0.9) else { return .unknown }
        return .known(.init(typical: tenth(typical), worst: tenth(bad), spread: tenth(high - low)))
    }

    private static func ping(_ result: PingResult?) -> Known<ScanPackage.Ping> {
        Known(result.flatMap { $0.sent > 0 ? .init(sent: $0.sent, lostPercent: tenth($0.lossPercent), delayMs: numbers($0.timesMs, worst: 0.95), jitterMs: tenth($0.jitterMs)) : nil })
    }
}

extension Finding.Severity {
    var name: String {
        switch self {
        case .info: "info"
        case .warning: "warning"
        case .critical: "critical"
        }
    }
}

private extension UniFiSnapshot.Refusal.What {
    /// For the list of gaps.
    var missing: String {
        switch self {
        case .channels: "channels and widths of access points"
        case .retries: "how much data access points repeat"
        case .thisMac: "which access point this Mac uses, according to UniFi"
        case .power: "airtime, power, and cable or mesh"
        case .networks: "Wi-Fi settings"
        case .signals: "other devices, and how well access points hear this Mac"
        case .types: "types of other devices"
        }
    }
}
