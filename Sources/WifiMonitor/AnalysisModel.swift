import Foundation
import Observation
import WifiCore

/// What you tell an AI about your home, and the packages you give it.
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

    /// Why the answers can't be saved.
    private(set) var problem: String?
    private var file = HomeFile()

    @ObservationIgnored private let app: AppModel
    /// One message is enough while you type.
    @ObservationIgnored private var saveFailed = false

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
            return
        }
        do { file = try app.store.loadHome() } catch {
            problem = "Your answers couldn't be read, perhaps because a newer version of the app saved them. To protect the file, nothing can be changed here. It's in \(app.store.path)/home.json."
        }
        roomsChanged()
        Task {
            let loaded = await Task.detached { [store = app.store] in store.loadPackages() }.value
            // One made in the meantime may already be on disk too.
            packages += loaded.filter { package in !packages.contains { $0.number == package.number } }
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

    /// The one before the package you're looking at.
    var previous: SavedPackage? { packages.first { $0.number < review?.number ?? 0 } }

    private func build(number: Int, date: Date, scan: HomeScan?) {
        let input = PackageInput(data: app.saved, recordings: app.recordings, unifi: app.snapshot.map { [$0] } ?? [], directory: app.directory, home: file.profile,
                                 hidesNames: file.hidesNames, scan: scan, number: number, date: date)
        do { show(try PackageBuilder.build(input), number: number, date: date, scan: scan, isKept: false) } catch {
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
        return true
    }

    func delete(_ package: SavedPackage) {
        do { if !app.isDemo { try app.store.delete(package: package.number) } } catch {
            app.errorMessage = "The package couldn't be deleted: \(error.localizedDescription)"
            return
        }
        packages.removeAll { $0.number == package.number }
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
