import Foundation
import Observation
import WifiCore

/// What you tell an AI about your home.
@MainActor @Observable
final class AnalysisModel {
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
    }

    /// Forgets what you said about rooms that are gone.
    func roomsChanged() {
        // Without the saved rooms, all of them would seem gone.
        if app.canSave { change { $0.profile.keepOnly(app.saved.rooms) } }
    }

    func fillAccessPointModels() {
        if let snapshot = app.snapshot { change { $0.profile.fillAccessPointModels(from: snapshot.accessPoints) } }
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
