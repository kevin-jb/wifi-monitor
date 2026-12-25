import AppKit
import Observation
import WifiCore

/// How the app reaches the UniFi console.
enum ConsoleRoute: String { case cloud, local }

@MainActor @Observable
final class AppModel {
    enum Stage: String {
        case signal = "Checking signal and delay", speed = "Testing internet speed", scan = "Scanning for access points"
    }
    struct Measuring: Equatable { var room: Room; var stage: Stage }

    enum Console: Equatable {
        case off, connecting, connected
        case needsTrust(UntrustedCertificate)
        /// The cloud key can see more than one.
        case needsChoice([CloudConsole])
        case failed(String)
    }

    /// Progress of the scan made once per room visit.
    enum WalkScan: Equatable { case waiting(seconds: Int), scanning, done, failed }
    /// Long enough for the Mac to settle on an access point after entering a room.
    private static let walkScanDelay = 30.0

    /// How long after joining Wi-Fi the choice of access point says little about roaming.
    private static let reconnectWindow: TimeInterval = 600

    let isDemo: Bool
    let location = LocationPermission()

    private(set) var saved = SavedData()
    private(set) var recordings: [Recording] = []
    private(set) var summaries: [RoomSummary] = []
    /// Worst first. Every problem found so far, including fixed and dismissed ones.
    private(set) var issues: [IssueState] = []
    private(set) var directory = APDirectory()
    private(set) var roaming = RoamingAnalysis(rooms: [], unifi: nil, directory: APDirectory())
    private(set) var deviceHistory = DeviceHistory()

    /// The last few minutes of readings. A nil sample means not connected.
    private(set) var live: [RecordingPoint] = []
    /// Every access point in `live` since launch, in the order first used. Outlasts the
    /// readings, so that a chart colour stays with its access point.
    private(set) var liveBSSIDs: [String] = []
    /// Only made when asked for, because scanning briefly interrupts Wi-Fi.
    private(set) var accessPointScan: AccessPointScan?
    private(set) var isScanning = false
    private(set) var measuring: Measuring?
    private(set) var recording: Recording?
    var walkRoom: UUID?
    private(set) var walkScan: WalkScan?
    var errorMessage: String?

    private(set) var console: Console = .off
    private(set) var snapshot: UniFiSnapshot?
    /// Nil until UniFi says, and always for a local key.
    private(set) var keyCanWrite: Bool?

    @ObservationIgnored private let store: Store
    @ObservationIgnored private var canSave = true
    @ObservationIgnored private var started = false
    /// False until UniFi has answered or failed, because it names the access points that
    /// findings are about.
    @ObservationIgnored private var canRecordIssues = false
    @ObservationIgnored private var lastReconnect: Date?
    @ObservationIgnored private var measureTask: Task<Void, Never>?
    @ObservationIgnored private var recordTask: Task<Void, Never>?
    @ObservationIgnored private var deviceTask: Task<Void, Never>?

    var consoleAddress: String { UserDefaults.standard.string(forKey: "consoleAddress") ?? "" }
    /// An address without a route was saved before the cloud was an option.
    var consoleRoute: ConsoleRoute {
        UserDefaults.standard.string(forKey: "consoleRoute").flatMap(ConsoleRoute.init) ?? (consoleAddress.isEmpty ? .cloud : .local)
    }

    init(demo: Bool) {
        isDemo = demo
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        store = Store(folder: support.appendingPathComponent("WiFi Monitor"))
        if demo {
            saved = DemoData.data()
            canRecordIssues = true
            recordings = [DemoData.walk(rooms: saved.rooms)]
            snapshot = DemoData.snapshot
            deviceHistory = DemoData.deviceHistory()
            console = .connected
            for (index, point) in recordings[0].points.enumerated() {
                var point = point
                point.date = Date().addingTimeInterval(Double(index - 90))
                addLive(point)
            }
            recordDemoIssues()
        } else {
            do { saved = try store.load() } catch {
                canSave = false
                errorMessage = "Your saved rooms couldn't be read, so nothing will be saved this time, to protect the file. It's in \(support.path)/WiFi Monitor/data.json."
            }
            Task { await loadRecordings() }
        }
        refresh()
        // In the model, because closing the window can remove the views before the app quits.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopRecording() }
        }
    }

    private func loadRecordings() async {
        let loaded = await Task.detached { [store] in store.loadRecordings() }.value
        // One made in the meantime may already be on disk too.
        let known = Set(recordings.map(\.id) + [recording?.id].compactMap { $0 })
        recordings += loaded.filter { !known.contains($0.id) }
        refresh()
    }

    /// Replays the made-up measurements in order, with a fix in between.
    private func recordDemoIssues() {
        let dates = saved.measurements.map(\.date)
        guard let first = dates.min(), let last = dates.max() else { return }
        let middle = first.addingTimeInterval(last.timeIntervalSince(first) / 2)
        let earlier = RoomSummary.latest(rooms: saved.rooms, measurements: saved.measurements.filter { $0.date < middle })
        saved.issues.record(Diagnosis(rooms: earlier, allRooms: saved.rooms, unifi: nil, directory: APDirectory(snapshot: snapshot)))
        for change in DemoData.fixes(saved.rooms) {
            guard let index = saved.issues.firstIndex(where: { $0.id == change.issue }) else { continue }
            saved.issues[index].fixes = [Issue.Fix(date: middle, note: change.note)]
        }
    }

    func start() async {
        guard !isDemo, !started else { return }
        started = true
        if location.status == .notDetermined { location.request() }
        let route = consoleRoute
        if route == .cloud || !consoleAddress.isEmpty, let key = Keychain.read(route) {
            Task { await connect(route, address: consoleAddress, key: key) }
        } else {
            canRecordIssues = true
            refresh()
        }
        while !Task.isCancelled {
            addLive(RecordingPoint(date: Date(), sample: await WifiReader.sample()))
            try? await Task.sleep(for: .seconds(1))
        }
        started = false
    }

    private func addLive(_ point: RecordingPoint) {
        // One missing reading can be a switch between access points.
        if point.sample != nil, live.count > 1, live.suffix(2).allSatisfy({ $0.sample == nil }) { lastReconnect = point.date }
        live.append(point)
        live.removeFirst(max(0, live.count - 180))
        if let bssid = point.sample?.bssid, !liveBSSIDs.contains(bssid) { liveBSSIDs.append(bssid) }
    }

    private func refresh() {
        directory = APDirectory(snapshot: snapshot, known: saved.knownAccessPoints, learned: saved.learnedAccessPoints)
        summaries = RoomSummary.latest(rooms: saved.rooms, measurements: saved.measurements, tests: saved.tests)
        if canRecordIssues {
            let before = saved.issues
            let newest = [Recording.Kind.walk, .watch].compactMap { kind in
                recordings.first { $0.kind == kind && !saved.tests.contains($0.id.uuidString) }
            }
            saved.issues.record(Diagnosis(rooms: summaries, allRooms: saved.rooms, recordings: newest, unifi: snapshot, directory: directory), tests: saved.tests)
            if saved.issues != before { write() }
        }
        issues = saved.issues.states(tests: saved.tests)
        analyseRoaming()
    }

    private func analyseRoaming() {
        let walk = recordings.first { $0.kind == .walk && !saved.tests.contains($0.id.uuidString) }
        roaming = RoamingAnalysis(rooms: summaries, allRooms: saved.rooms, measurements: saved.measurements.filter { !saved.tests.contains($0.id.uuidString) },
                                  recordings: walk.map { [$0] } ?? [], unifi: snapshot,
                                  directory: directory, history: deviceHistory)
    }

    private func save() {
        refresh()
        write()
    }

    private func write() {
        guard !isDemo, canSave else { return }
        do { try store.save(saved) } catch { errorMessage = "Couldn't save: \(error.localizedDescription)" }
    }

    // MARK: Issues

    private func update(_ id: Issue.ID, _ change: (inout Issue) -> Void) {
        guard let index = saved.issues.firstIndex(where: { $0.id == id }) else { return }
        change(&saved.issues[index])
        save()
    }

    /// `note` says what you changed.
    func markFixed(_ id: Issue.ID, note: String) {
        update(id) { $0.fixes.append(.init(date: Date(), note: note.trimmingCharacters(in: .whitespacesAndNewlines))) }
    }

    /// Takes back the latest fix.
    func reopen(_ id: Issue.ID) { update(id) { _ = $0.fixes.popLast() } }
    func keepTracking(_ id: Issue.ID) { update(id) { $0.keptOpen = Date() } }
    func dismiss(_ id: Issue.ID) { update(id) { $0.dismissed = Date() } }
    func restore(_ id: Issue.ID) { update(id) { $0.dismissed = nil } }

    /// `id` is a `CheckSource.id`: the UUID string of a measurement or a recording.
    func isTest(_ id: String) -> Bool { saved.tests.contains(id) }

    /// Tests stay in the history but don't count for suggestions, scores or comparisons.
    func setTest(_ id: String, _ isTest: Bool) {
        if isTest { saved.tests.insert(id) } else { saved.tests.remove(id) }
        save()
    }

    // MARK: Rooms

    func addRoom(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        saved.rooms.append(Room(name: name))
        save()
    }

    func rename(_ room: Room, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = saved.rooms.firstIndex(where: { $0.id == room.id }) else { return }
        for issue in saved.issues.indices { saved.issues[issue].renameRoom(room.id, from: saved.rooms[index].name, to: name) }
        saved.rooms[index].name = name
        save()
    }

    func delete(_ room: Room) {
        if measuring?.room.id == room.id { cancelMeasuring() }
        saved.rooms.removeAll { $0.id == room.id }
        saved.measurements.removeAll { $0.roomID == room.id }
        // Those about other rooms too stay.
        let left = Set(saved.rooms.map(\.id))
        saved.issues.removeAll { !$0.roomIDs.isEmpty && $0.roomIDs.isDisjoint(with: left) }
        save()
    }

    func measurements(of room: Room) -> [RoomMeasurement] {
        saved.measurements.filter { $0.roomID == room.id }.sorted { $0.date < $1.date }
    }

    // MARK: Measuring

    var isBusy: Bool { measuring != nil || recording != nil || isScanning }

    func measure(_ room: Room, speedTest: Bool) {
        guard !isBusy, !isDemo else { return }
        measuring = Measuring(room: room, stage: .signal)
        measureTask = Task {
            defer { measuring = nil }
            do {
                let result = try await runMeasurement(room, speedTest: speedTest)
                guard saved.rooms.contains(where: { $0.id == room.id }) else { return }
                saved.measurements.append(result)
                save()
            } catch is CancellationError {
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func cancelMeasuring() { measureTask?.cancel() }

    private struct NotConnected: LocalizedError {
        var errorDescription: String? { "This Mac isn't connected to Wi-Fi. Connect to your network, then try again." }
    }

    private func runMeasurement(_ room: Room, speedTest: Bool) async throws -> RoomMeasurement {
        guard let interface = WifiReader.interfaceName, await WifiReader.sample() != nil else { throw NotConnected() }
        let route = Route.current(interface: interface)
        var result = RoomMeasurement(roomID: room.id, date: Date(), samples: [], otherRouteActive: route.otherRouteActive)
        result.afterReconnect = lastReconnect.map { Date().timeIntervalSince($0) < Self.reconnectWindow } ?? false

        async let gateway = pingIfKnown(route.gateway, interface)
        async let internet = pingIfKnown(NetworkTests.internetHost, interface)
        async let secondInternet = pingIfKnown(NetworkTests.secondInternetHost, interface)
        async let names = lookUpNames(route, interface)
        for _ in 0..<15 {
            if let sample = await WifiReader.sample() { result.samples.append(sample) }
            try await Task.sleep(for: .seconds(1))
        }
        result.gatewayPing = try await gateway
        // The better one, because the other's loss is that server's own trouble.
        result.internetPing = try await [internet, secondInternet].compactMap { $0 }.min { $0.lossPercent < $1.lossPercent }
        result.dns = await names
        guard !result.samples.isEmpty else { throw NotConnected() }

        if route.gateway == nil { result.problems.append("Your router's address wasn't found, so delay to it wasn't tested.") }
        var internetWorks = (result.internetPing?.received ?? 0) > 0
        if result.internetPing?.received == 0, await NetworkTests.web(interface: interface).ms != nil {
            internetWorks = true
            result.internetPing = nil
            result.problems.append("This network blocks pings to the internet, so loss there wasn't tested. Web connections work.")
        }
        // If the router is silent too, macOS may be blocking the local network, where DNS usually is.
        if result.dns?.received == 0, (result.gatewayPing?.received ?? 0) == 0 { result.dns = nil }
        if result.gatewayPing?.received == 0, internetWorks {
            // The router is clearly working, so total loss says nothing about Wi-Fi.
            result.gatewayPing = nil
            result.problems.append("Your router didn't answer pings although the internet did. Allow WiFi Monitor under System Settings > Privacy & Security > Local Network. If it's already allowed, your router ignores pings.")
        }

        if speedTest {
            measuring?.stage = .speed
            result.speed = try await NetworkTests.speed(interface: interface)
            if result.speed == nil { result.problems.append("The speed test didn't finish.") }
        }

        // UniFi must see the same access point as the Mac for the match to be right.
        await refreshConsole()
        await learnAccessPoint(from: result, now: WifiReader.sample())

        measuring?.stage = .scan
        do { result.heard = try await WifiReader.scan() } catch {
            result.problems.append("macOS refused to scan for nearby networks. Wait a minute, then measure again.")
        }
        try Task.checkCancellation()
        return result
    }

    private func pingIfKnown(_ host: String?, _ interface: String) async throws -> PingResult? {
        guard let host else { return nil }
        return try await NetworkTests.ping(host, interface: interface, count: 70)
    }

    /// Three lookups, spread out a little. Nil if none could be tried.
    private func lookUpNames(_ route: Route, _ interface: String) async -> PingResult? {
        var tried: [Probe] = []
        for _ in 0..<3 {
            let result = await NetworkTests.lookup(route, interface: interface)
            if result != .notRun { tried.append(result) }
            try? await Task.sleep(for: .seconds(1))
        }
        let times = tried.compactMap(\.ms)
        return tried.isEmpty ? nil : PingResult(host: "DNS", sent: tried.count, received: times.count, timesMs: times)
    }

    private func learnAccessPoint(from result: RoomMeasurement, now: WifiSample?) {
        guard let bssid = now?.bssid, result.samples.allSatisfy({ $0.bssid == bssid }),
              let id = snapshot?.thisMacAccessPointID,
              let ap = snapshot?.accessPoints.first(where: { $0.id == id }) else { return }
        saved.learnedAccessPoints[bssid] = ap.name
    }

    // MARK: Access points

    func scanAccessPoints() async {
        guard !isBusy else { return }
        if isDemo {
            // The office, where the demo's live readings end.
            guard let link = live.last?.sample, let room = saved.rooms.dropFirst(2).first, let heard = measurements(of: room).last?.heard else { return }
            accessPointScan = AccessPointScan(date: Date(), heard: heard, link: link)
            return
        }
        isScanning = true
        defer { isScanning = false }
        do {
            let heard = try await WifiReader.scan()
            guard let link = await WifiReader.sample() else { throw NotConnected() }
            accessPointScan = AccessPointScan(date: Date(), heard: heard, link: link)
        } catch let error as NotConnected {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = "macOS refused to scan for access points. Wait a minute, then try again."
        }
    }

    // MARK: Recording

    func startRecording(_ kind: Recording.Kind) {
        guard !isBusy, !isDemo else { return }
        guard let interface = WifiReader.interfaceName else {
            errorMessage = "This Mac has no Wi-Fi interface."
            return
        }
        let interval = kind == .walk ? 1.0 : 5.0
        recording = Recording(kind: kind, intervalSeconds: interval)
        // Keeps the Mac from idling to sleep mid-recording. The display may still sleep.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Recording Wi-Fi")
        recordTask = Task {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var visit: (room: UUID, since: Date, scanned: Bool)?
            var routerAnswered = false
            while !Task.isCancelled {
                let began = Date()
                let room = kind == .walk ? walkRoom : nil
                if room != visit?.room { visit = room.map { ($0, began, false) } }
                // A scan takes the radio off its channel, so lost replies would mean nothing.
                let isQuiet = isScanning
                // Read each time, because the router can change when Wi-Fi reconnects.
                let route = Route.current(interface: interface)
                async let router: Probe = isQuiet ? .notRun : NetworkTests.probe(route.gateway, interface: interface)
                async let internet: Probe = isQuiet ? .notRun : NetworkTests.probe(NetworkTests.internetHost, interface: interface)
                async let secondInternet: Probe = isQuiet ? .notRun : NetworkTests.probe(NetworkTests.secondInternetHost, interface: interface)
                async let names: Probe? = kind == .walk ? nil : isQuiet ? .notRun : NetworkTests.lookup(route, interface: interface)
                var point = await RecordingPoint(date: began, sample: WifiReader.sample(), gateway: router, internet: internet, roomID: room, secondInternet: secondInternet)
                if point.gateway.ms != nil { routerAnswered = true }
                // On a walk, a router that has just gone silent explains it. Trying more would
                // only slow down the readings around a switch of access points.
                if point.internetLost, kind == .watch || point.gateway.ms != nil || !routerAnswered {
                    point.web = await NetworkTests.web(interface: interface)
                }
                point.dns = await names
                if Task.isCancelled { break }
                recording?.points.append(point)
                if let current = visit, current.room == walkRoom {
                    let left = Self.walkScanDelay - Date().timeIntervalSince(current.since)
                    if !current.scanned {
                        if left > 0 {
                            walkScan = .waiting(seconds: Int(left.rounded(.up)))
                        } else if !isScanning {
                            visit?.scanned = true
                            scanDuringWalk(in: current.room)
                        }
                    }
                } else {
                    walkScan = nil
                }
                if let recording, recording.points.count % 60 == 0 { persist(recording) }
                try? await Task.sleep(for: .seconds(max(0, interval - Date().timeIntervalSince(began))))
            }
        }
    }

    private func scanDuringWalk(in room: UUID) {
        guard let id = recording?.id, var link = recording?.points.last?.sample else {
            walkScan = .failed
            return
        }
        // Single readings jump around, so judge by the last few.
        let recent = recording?.points.suffix(5).compactMap(\.sample).filter { $0.bssid == link.bssid }.map(\.rssi) ?? []
        link.rssi = Stats.median(recent) ?? link.rssi
        let date = Date()
        walkScan = .scanning
        isScanning = true
        Task {
            defer { isScanning = false }
            let heard = (try? await WifiReader.scan()) ?? []
            // If you've moved on, the result no longer describes the room.
            guard recording?.id == id, walkRoom == room else { return }
            // Read first: reading `recording` while assigning into it crashes.
            let earlier = recording?.scans ?? []
            recording?.scans = earlier + [RoomScan(date: date, roomID: room, link: link, heard: heard)]
            walkScan = heard.isEmpty ? .failed : .done
        }
    }

    func stopRecording() {
        recordTask?.cancel()
        guard let finished = recording else { return }
        recording = nil
        walkRoom = nil
        walkScan = nil
        guard finished.points.count > 1 else { return }
        persist(finished)
        recordings.insert(finished, at: 0)
        refresh()
    }

    private func persist(_ recording: Recording) {
        do { try store.save(recording) } catch { errorMessage = "Couldn't save the recording: \(error.localizedDescription)" }
    }

    func delete(_ recording: Recording) {
        if !isDemo {
            do { try store.delete(recording: recording.id) } catch CocoaError.fileNoSuchFile {
                // It was never saved, so there is only the list to remove it from.
            } catch {
                errorMessage = "Couldn't delete the recording: \(error.localizedDescription)"
                return
            }
        }
        recordings.removeAll { $0.id == recording.id }
        refresh()
    }

    // MARK: UniFi

    func connect(_ route: ConsoleRoute, address: String = "", key: String, trusting fingerprint: String? = nil) async {
        guard !isDemo else { return }
        let defaults = UserDefaults.standard
        defaults.set(route.rawValue, forKey: "consoleRoute")
        keyCanWrite = nil
        // Another key may see other consoles.
        if Keychain.save(key, for: route), route == .cloud { defaults.removeObject(forKey: "cloudConsoleID") }
        if route == .local { saveAddress(address, trusting: fingerprint) }
        console = .connecting
        await refreshConsole()
    }

    func chooseConsole(_ id: String) async {
        UserDefaults.standard.set(id, forKey: "cloudConsoleID")
        console = .connecting
        await refreshConsole()
    }

    private func saveAddress(_ address: String, trusting fingerprint: String?) {
        let defaults = UserDefaults.standard
        if let fingerprint { defaults.set(fingerprint, forKey: "consoleFingerprint") }
        // A certificate approved for one console says nothing about another.
        else if address != consoleAddress { defaults.removeObject(forKey: "consoleFingerprint") }
        defaults.set(address, forKey: "consoleAddress")
    }

    private struct KeyUnreadable: LocalizedError {
        var errorDescription: String? { "The API key couldn't be saved to or read from your Mac's keychain. Paste it again, and choose Allow if macOS asks." }
    }

    func refreshConsole() async {
        guard !isDemo, console != .off else { return }
        let defaults = UserDefaults.standard
        let route = consoleRoute
        let transport = consoleTransport()
        defer { transport.close() }
        do {
            guard let key = Keychain.read(route) else { throw KeyUnreadable() }
            let localIP = WifiReader.interfaceName.flatMap { Route.current(interface: $0).localIP }
            if route == .cloud {
                if defaults.string(forKey: "cloudConsoleID") == nil {
                    let consoles = try await UniFiClient.cloudConsoles(apiKey: key, transport: transport)
                    guard console != .off, !Task.isCancelled else { return }
                    guard consoles.count == 1 else {
                        console = .needsChoice(consoles)
                        canRecordIssues = true
                        refresh()
                        return
                    }
                    defaults.set(consoles[0].id, forKey: "cloudConsoleID")
                }
                if keyCanWrite == nil { keyCanWrite = await UniFiClient.cloudKeyCanWrite(apiKey: key, transport: transport) }
            }
            var new = try await consoleClient(key: key, transport: transport).snapshot(localIP: localIP)
            if route == .cloud { new.forgetThisMac(unlessOn: await WifiReader.sample()?.bssid) }
            // Disconnected while waiting, or cancelled, which leaves the answer incomplete.
            guard console != .off, !Task.isCancelled else { return }
            snapshot = new
            watchDevices()
            let known = new.accessPoints.map { AccessPoint(id: $0.id, name: $0.name, mac: $0.mac, bssids: $0.bssids) }
            if known != saved.knownAccessPoints {
                saved.knownAccessPoints = known
                write()
            }
            console = .connected
            canRecordIssues = true
        } catch {
            guard console != .off, !Task.isCancelled else { return }
            snapshot = nil
            console = (error as? UntrustedCertificate).map(Console.needsTrust) ?? .failed(error.localizedDescription)
            canRecordIssues = true
        }
        refresh()
    }

    /// Notes once a minute which access point each device is on, while the app is open.
    private func watchDevices() {
        guard deviceTask == nil else { return }
        deviceHistory.record(snapshot?.devices ?? [], at: Date())
        deviceTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self else { return }
                await self.checkDevices()
            }
        }
    }

    /// Skipped quietly if UniFi doesn't answer: the next one is a minute away.
    private func checkDevices() async {
        // Not during a measurement, which the traffic could disturb.
        guard console == .connected, measuring == nil, let key = Keychain.read(consoleRoute) else { return }
        let transport = consoleTransport()
        defer { transport.close() }
        guard let devices = try? await consoleClient(key: key, transport: transport).devices(),
              console == .connected, !Task.isCancelled else { return }
        snapshot?.devices = devices
        deviceHistory.record(devices, at: Date())
        analyseRoaming()
    }

    private func consoleTransport() -> ConsoleTransport {
        consoleRoute == .cloud ? .cloud() : ConsoleTransport(trustedFingerprint: UserDefaults.standard.string(forKey: "consoleFingerprint"))
    }

    private func consoleClient(key: String, transport: ConsoleTransport) throws -> UniFiClient {
        switch consoleRoute {
        case .cloud: UniFiClient(cloudConsole: UserDefaults.standard.string(forKey: "cloudConsoleID") ?? "", apiKey: key, transport: transport)
        case .local: try UniFiClient(address: consoleAddress, apiKey: key, transport: transport)
        }
    }

    /// Keeps the address and key, because another network can have a different device at
    /// the same address. The key isn't sent until a certificate is accepted.
    func declineCertificate() {
        console = .failed("Not connected, because you didn't trust the certificate. Your console's address and key are still saved.")
    }

    func disconnectConsole() {
        guard !isDemo else { return }
        Keychain.delete(.cloud)
        Keychain.delete(.local)
        for key in ["consoleRoute", "consoleAddress", "consoleFingerprint", "cloudConsoleID"] { UserDefaults.standard.removeObject(forKey: key) }
        keyCanWrite = nil
        deviceTask?.cancel()
        deviceTask = nil
        deviceHistory = DeviceHistory()
        console = .off
        canRecordIssues = true
        snapshot = nil
        refresh()
    }
}
