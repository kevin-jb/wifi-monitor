import Foundation
import Observation
import WifiCore

/// Runs a guided scan. The app model does the measuring, and this keeps track of what's done.
@MainActor @Observable
final class ScanModel {
    /// Newest first. At most one isn't finished.
    private(set) var scans: [HomeScan] = []
    /// Whether the scan has the page to itself. Pausing only closes it.
    var isOpen = false
    /// UniFi can take a few seconds to answer.
    private(set) var isReadingUniFi = false
    /// A step you went back to.
    var chosen: HomeScan.Step.Task?

    private var walk: UUID?

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let analysis: AnalysisModel
    @ObservationIgnored private let navigation: Navigation

    init(app: AppModel, analysis: AnalysisModel, navigation: Navigation) {
        self.app = app
        self.analysis = analysis
        self.navigation = navigation
        if app.isDemo {
            scans = [DemoData.scan(app.saved, unifi: app.snapshot)]
            return
        }
        Task {
            let loaded = await Task.detached { [store = app.store] in store.loadScans() }.value
            scans += loaded.filter { scan in !scans.contains { $0.id == scan.id } }
            roomsChanged()
        }
    }

    /// The one that isn't finished.
    var current: HomeScan? { scans.first { $0.finished == nil } }
    var finished: [HomeScan] { scans.filter { $0.finished != nil } }

    /// The step you went back to, or the next one.
    var step: HomeScan.Step? {
        guard let current else { return nil }
        return current.steps.first { $0.task == chosen } ?? current.next.map { current.steps[$0] }
    }

    func warnings() -> Set<HomeScan.Warning> {
        HomeScan.warnings(otherRoute: WifiReader.interfaceName.map { Route.current(interface: $0).otherRouteActive } ?? false,
                          hasLocation: app.location.granted, lastJoin: app.lastReconnect, launched: app.launched)
    }

    // MARK: Start and finish

    /// With `only`, just these spots are measured.
    func start(_ kind: HomeScan.Kind, speedTests: Set<UUID>, only: Set<UUID>? = nil, fix: Date? = nil) async {
        guard current == nil, !app.isDemo, !isReadingUniFi else { return }
        let warnings = warnings(), unifi = await readUniFi(full: true)
        let scan = HomeScan(number: analysis.nextScan(after: scans.map(\.number).max() ?? 0), kind: kind, rooms: app.saved.rooms, routerRoom: analysis.profile.routerRoom,
                            speedTests: kind == .quick ? [] : speedTests, only: only, warnings: warnings, unifi: unifi, fix: fix)
        chosen = nil
        scans.insert(scan, at: 0)
        save(scan)
    }

    /// Measures the spots that a fix is about once more, to see whether it helped.
    func recheck(_ spots: Set<UUID>, after fix: Date) async {
        let recheck = HomeScan.recheck(spots, after: fix, in: app.saved)
        await start(.recheck, speedTests: recheck.speedTests, only: recheck.spots, fix: fix)
        show()
    }

    /// Measures what an AI asked for.
    func measure(_ spots: Set<UUID>, speedTest: Bool) async {
        await start(.recheck, speedTests: speedTest ? spots : [], only: spots)
        show()
    }

    private func show() {
        guard current != nil else { return }
        analysis.closeReview()
        analysis.opened = nil
        isOpen = true
        navigation.page = .analysis
    }

    /// When measuring makes sense again after the Mac joined Wi-Fi, which a fix can cause.
    /// Only matters if the result is compared with an earlier one.
    func waitEnds(at now: Date) -> Date? { current?.fix == nil ? nil : HomeScan.waitEnds(lastJoin: app.lastReconnect, now: now) }

    /// Steps that are left count as skipped. Then shows what came of it.
    func finish() async {
        guard let id = current?.id, !app.isDemo, !isReadingUniFi else { return }
        let unifi = await readUniFi(full: false)
        change(id) { $0.finish(unifi: unifi) }
        isOpen = false
        chosen = nil
        guard let scan = scans.first(where: { $0.id == id }) else { return }
        if scan.fix != nil {
            navigation.suggestions = .fixed
            navigation.page = .suggestions
        } else {
            // A few spots alone would tell an AI less than everything together.
            analysis.startReview(of: scan.kind == .recheck ? nil : scan)
        }
    }

    private func readUniFi(full: Bool) async -> UniFiSnapshot? {
        isReadingUniFi = true
        defer { isReadingUniFi = false }
        await app.refreshConsole(full: full)
        return app.console == .connected ? app.snapshot : nil
    }

    // MARK: Steps

    func measure(_ step: HomeScan.Step) {
        guard let id = current?.id, case .spot(let spot, let speedTest) = step.task, let place = app.saved.places.first(where: { $0.id == spot }) else { return }
        app.measure(place, speedTest: speedTest) { [weak self] result in
            switch result {
            case .success(let measurement): self?.set(.done(measurement), for: step.task, in: id)
            case .failure(let error): self?.set(.failed(error.localizedDescription), for: step.task, in: id)
            }
        }
    }

    func startWalk() {
        guard let id = current?.id else { return }
        app.startRecording(.walk) { [weak self] recording in
            self?.set(recording.map(HomeScan.Step.State.done) ?? .failed("The recording was too short."), for: .walk, in: id)
        }
        walk = app.recording?.id
    }

    /// Whether the recording that's running belongs to the scan.
    var isWalking: Bool { walk != nil && app.recording?.id == walk }

    func skip(_ step: HomeScan.Step) {
        if let id = current?.id { set(.skipped, for: step.task, in: id) }
    }

    private func set(_ state: HomeScan.Step.State, for task: HomeScan.Step.Task, in id: UUID) {
        change(id) { scan in
            if let index = scan.steps.firstIndex(where: { $0.task == task }) { scan.set(state, for: index) }
        }
        chosen = nil
        if current?.id == id, current?.isComplete == true { Task { await finish() } }
    }

    // MARK: Afterwards

    /// Long enough to be attached, newest first.
    var attachable: [Recording] { app.recordings.filter(HomeScan.canAttach) }

    func attach(_ recording: Recording, to scan: HomeScan) { change(scan.id) { _ = $0.attach(recording) } }

    func delete(_ scan: HomeScan) {
        do { if !app.isDemo { try app.store.delete(scan: scan.id) } } catch {
            app.errorMessage = "The scan couldn't be deleted: \(error.localizedDescription)"
            return
        }
        scans.removeAll { $0.id == scan.id }
        if current == nil { isOpen = false }
    }

    /// Takes deleted rooms and spots out of every scan.
    func roomsChanged() {
        // Without the saved rooms, all of them would seem gone.
        guard app.canSave else { return }
        for scan in scans { change(scan.id) { _ = $0.keepOnly(app.saved.rooms) } }
    }

    private func change(_ id: UUID, _ change: (inout HomeScan) -> Void) {
        guard let index = scans.firstIndex(where: { $0.id == id }) else { return }
        var changed = scans[index]
        change(&changed)
        guard changed != scans[index] else { return }
        scans[index] = changed
        save(changed)
    }

    private func save(_ scan: HomeScan) {
        guard !app.isDemo else { return }
        do { try app.store.save(scan) } catch { app.errorMessage = "The scan couldn't be saved: \(error.localizedDescription)" }
    }
}
