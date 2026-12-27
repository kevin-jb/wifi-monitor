import Foundation
import Observation
import WifiCore

/// What you tell an AI about your home, the packages you give it, and what it answered.
@MainActor @Observable
final class AnalysisModel {
    /// A package while you look at it.
    struct Review {
        var number: Int
        var date: Date
        var draft: PackageDraft
        /// What an AI gets, to the letter.
        var text: String
        var sections: [PackageExport.Section]
        /// The guided scan it's made from, if any.
        var scan: HomeScan?
        /// Whether it was shared and can't change any more.
        var isKept: Bool
    }

    private(set) var review: Review?
    /// Newest first.
    private(set) var packages: [SavedPackage] = []

    /// What AIs answered, newest first.
    private(set) var analyses: [Analysis] = []
    /// One that has the page to itself.
    var opened: Analysis.ID? {
        didSet { if let opened, analyses.contains(where: { $0.id == opened && $0.isNew == true }) { change(opened) { $0.isNew = nil } } }
    }

    /// Whether the page about desktop apps is open.
    var isSettingUpApps = false
    /// When desktop apps last read each package.
    private(set) var lastRead: [Int: ConnectorFolder.Reading] = [:]
    /// Lists that an AI saved and the app can't read.
    private(set) var damagedReplies = 0

    /// Why the answers can't be saved.
    private(set) var problem: String?
    private var file = HomeFile()

    @ObservationIgnored private let app: AppModel
    /// One message is enough while you type.
    @ObservationIgnored private var saveFailed = false
    /// By package.
    @ObservationIgnored private var records: [Int: PackageRecords] = [:]

    var profile: HomeProfile {
        get { file.profile }
        set { change { $0.profile = newValue } }
    }

    var hidesNames: Bool {
        get { file.hidesNames }
        set {
            change { $0.hidesNames = newValue }
            if let review, !review.isKept { build(number: review.number, date: review.date, scan: review.scan) }
        }
    }

    init(app: AppModel) {
        self.app = app
        if app.isDemo {
            file.profile = DemoData.home(app.saved.rooms)
            if let draft = try? PackageBuilder.build(input(number: 1, date: Date(), scan: nil)) {
                packages = [SavedPackage(number: 1, draft: draft)]
                analyses = [DemoData.analysis()]
                file.connector.isOn = true
                lastRead = [1: .init(date: Date().addingTimeInterval(-300), app: "Claude")]
            }
            return
        }
        do { file = try app.store.loadHome() } catch {
            problem = "Your answers couldn't be read, perhaps because a newer version of the app saved them. To protect the file, nothing can be changed here. It's in \(app.store.path)/home.json."
        }
        roomsChanged()
        Task {
            let (loaded, replies) = await Task.detached { [store = app.store] in (store.loadPackages(), store.loadAnalyses()) }.value
            // One made in the meantime may already be on disk too.
            packages += loaded.filter { package in !packages.contains { $0.number == package.number } }
            analyses += replies.filter { analysis in !analyses.contains { $0.id == analysis.id } }
            updateConnector()
            // An AI can save a list at any time.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if connector.isOn { takeSavedReplies() }
            }
        }
    }

    /// Forgets what you said about rooms that are gone.
    func roomsChanged() {
        // Without the saved rooms, all of them would seem gone.
        if app.canSave { change { $0.profile.keepOnly(app.saved.rooms) } }
    }

    func fillAccessPointModels() {
        if let snapshot = app.snapshot { change { $0.profile.fillAccessPointModels(from: snapshot.accessPoints) } }
    }

    // MARK: Packages

    var hasMeasurements: Bool { !app.summaries.isEmpty || !app.recordings.isEmpty }

    /// Whether the newest package lacks something you measured later.
    var isOutdated: Bool {
        guard let made = packages.first?.date(), let measured = app.saved.measurements.map(\.date).max() else { return false }
        return measured > made.addingTimeInterval(1)
    }

    /// Without a scan, each spot's latest measurement is used.
    func startReview(of scan: HomeScan? = nil) {
        guard problem == nil else { return }
        build(number: app.isDemo ? (packages.first?.number ?? 0) + 1 : app.store.nextPackage(after: file.lastPackage), date: Date(), scan: scan)
    }

    /// The number for the next guided scan, which is then taken.
    func nextScan(after last: Int) -> Int {
        let number = max(file.lastScan, last) + 1
        change { $0.lastScan = number }
        return number
    }

    func open(_ package: SavedPackage) { show(package.draft, number: package.number, date: package.date() ?? Date(), scan: nil, isKept: true) }
    func closeReview() { review = nil }

    /// Whether desktop apps can open the package you're looking at.
    var sharesReview: Bool { review.map { $0.isKept && connector.isOn && connector.chosen?.contains($0.number) ?? true } ?? false }

    func shareReview() {
        guard keep(), let number = review?.number else { return }
        if connector.chosen != nil { connector.chosen?.insert(number) }
    }

    /// The one before the package you're looking at.
    var previous: SavedPackage? { packages.first { $0.number < review?.number ?? 0 } }

    private func input(number: Int, date: Date, scan: HomeScan?) -> PackageInput {
        PackageInput(data: app.saved, recordings: app.recordings, unifi: app.snapshot.map { [$0] } ?? [], directory: app.directory, home: file.profile,
                     hidesNames: file.hidesNames, scan: scan, number: number, date: date)
    }

    private func build(number: Int, date: Date, scan: HomeScan?) {
        do { show(try PackageBuilder.build(input(number: number, date: date, scan: scan)), number: number, date: date, scan: scan, isKept: false) } catch {
            app.errorMessage = "The package couldn't be made: \(error.localizedDescription)"
        }
    }

    private func show(_ draft: PackageDraft, number: Int, date: Date, scan: HomeScan?, isKept: Bool) {
        review = Review(number: number, date: date, draft: draft, text: PackageExport.markdown(draft), sections: PackageExport.sections(draft.package), scan: scan, isKept: isKept)
    }

    /// Fixes the package under its number, because it's about to leave the app or just did.
    func keep() -> Bool {
        guard let review else { return false }
        guard !review.isKept else { return true }
        let package = SavedPackage(number: review.number, draft: review.draft)
        do { if !app.isDemo { try app.store.save(package) } } catch {
            app.errorMessage = "The package couldn't be saved on this Mac: \(error.localizedDescription)"
            return false
        }
        change { $0.lastPackage = max($0.lastPackage, review.number) }
        packages.insert(package, at: 0)
        self.review?.isKept = true
        updateConnector()
        return true
    }

    func delete(_ package: SavedPackage) {
        do { if !app.isDemo { try app.store.delete(package: package.number) } } catch {
            app.errorMessage = "The package couldn't be deleted: \(error.localizedDescription)"
            return
        }
        packages.removeAll { $0.number == package.number }
        records[package.number] = nil
        updateConnector()
    }

    // MARK: Desktop apps

    /// What the helper for desktop AI apps may read and save.
    var connector: ConnectorSettings {
        get { file.connector }
        set {
            change { $0.connector = newValue }
            updateConnector()
        }
    }

    /// Keeps the helper's folder in step with your settings and packages. If the settings
    /// can't be read, nothing is shared.
    private func updateConnector() {
        guard !app.isDemo else { return }
        do { try app.store.connector.share(connector.shared(packages), maySave: connector.allowsSaving) } catch {
            app.errorMessage = "What desktop apps can read couldn't be changed: \(error.localizedDescription)"
        }
        takeSavedReplies()
    }

    /// Takes over what an AI saved, and sees what was read.
    private func takeSavedReplies() {
        let folder = app.store.connector
        let damaged = folder.takeReplies { analysis in
            try app.store.save(analysis)
            analyses.removeAll { $0.id == analysis.id }
            analyses.insert(analysis, at: 0)
        }
        // Setting them unchanged would redraw the page every time.
        if damaged != damagedReplies { damagedReplies = damaged }
        let read = folder.lastRead
        if read != lastRead { lastRead = read }
    }

    /// Once you've seen the fixes that an AI saved, they aren't new any more.
    func markSeen() {
        for analysis in analyses where analysis.isNew == true && !analysis.fixes.isEmpty { change(analysis.id) { $0.isNew = nil } }
    }

    // MARK: Replies

    func advice(_ status: IssueState.Status) -> [Advice] { analyses.advice(status) }

    /// Nil if the package isn't on this Mac, or the reply doesn't say which one it is.
    func lookup(for analysis: Analysis) -> PackageLookup? {
        guard let package = package(of: analysis) else { return nil }
        let known = records[package.number] ?? PackageRecords(json: package.draft.json)
        records[package.number] = known
        return PackageLookup(package, records: known, rooms: app.saved.rooms, issues: app.issues)
    }

    private func package(of analysis: Analysis) -> SavedPackage? { packages.first { $0.number == analysis.package } }

    /// Saves a reply and shows it.
    func add(_ analysis: Analysis) {
        guard save(analysis) else { return }
        analyses.insert(analysis, at: 0)
        opened = analysis.id
    }

    func setPackage(_ number: Int?, of analysis: Analysis) { change(analysis.id) { $0.package = number } }

    func delete(_ analysis: Analysis) {
        do { if !app.isDemo { try app.store.delete(analysis: analysis.id) } } catch {
            app.errorMessage = "The reply couldn't be deleted: \(error.localizedDescription)"
            return
        }
        analyses.removeAll { $0.id == analysis.id }
        if opened == analysis.id { opened = nil }
    }

    // MARK: What became of a fix

    /// The app's own suggestions that would be marked together with it.
    func openIssues(citedBy advice: Advice) -> [IssueState] {
        let cited = package(of: advice.analysis)?.issues(citedBy: advice.fix.advice) ?? []
        return app.issues.filter { $0.status == .open && cited.contains($0.id) }
    }

    func markFixed(_ advice: Advice, note: String) {
        let date = Date(), note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let marked = app.markFixed(openIssues(citedBy: advice).map(\.id), note: note, date: date)
        set(.fixed(date, note: note, issues: marked), for: advice)
    }

    func dismiss(_ advice: Advice) { set(.dismissed, for: advice) }

    /// Opens it again, and what was marked as fixed together with it.
    func reopen(_ advice: Advice) {
        if case .fixed(let date, _, let issues) = advice.fix.state { app.takeBack(issues, date: date) }
        set(.open, for: advice)
    }

    /// For one of the app's own suggestions, which an AI's fix may have marked.
    func reopen(_ issue: IssueState) {
        let together = advice(.fixed).first { advice in
            if case .fixed(let date, _, let issues) = advice.fix.state { issues.contains(issue.id) && issue.fixes.last?.date == date } else { false }
        }
        if let together { reopen(together) } else { app.reopen(issue.id) }
    }

    private func set(_ state: Analysis.Fix.State, for advice: Advice) {
        change(advice.analysis.id) { analysis in
            if let index = analysis.fixes.firstIndex(where: { $0.id == advice.fix.id }) { analysis.fixes[index].state = state }
        }
    }

    private func change(_ id: Analysis.ID, _ change: (inout Analysis) -> Void) {
        guard let index = analyses.firstIndex(where: { $0.id == id }) else { return }
        change(&analyses[index])
        _ = save(analyses[index])
    }

    private func save(_ analysis: Analysis) -> Bool {
        do { if !app.isDemo { try app.store.save(analysis) } } catch {
            app.errorMessage = "The reply couldn't be saved: \(error.localizedDescription)"
            return false
        }
        return true
    }

    private func change(_ change: (inout HomeFile) -> Void) {
        guard problem == nil else { return }
        var changed = file
        change(&changed)
        guard changed != file else { return }
        file = changed
        guard !app.isDemo else { return }
        do {
            try app.store.save(file)
            saveFailed = false
        } catch {
            if !saveFailed { app.errorMessage = "Your answers couldn't be saved: \(error.localizedDescription)" }
            saveFailed = true
        }
    }
}
