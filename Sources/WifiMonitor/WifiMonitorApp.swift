import SwiftUI
import WifiCore

@main @MainActor
enum Main {
    static func main() {
        guard CommandLine.arguments.contains("--check-unifi") else { return WifiMonitorApp.main() }
        Task { exit(await UniFiCheck.run()) }
        RunLoop.main.run()
    }
}

struct WifiMonitorApp: App {
    @ViewState private var model: AppModel
    @ViewState private var analysis: AnalysisModel
    @ViewState private var scan: ScanModel
    @ViewState private var navigation: Navigation

    init() {
        let model = AppModel(demo: CommandLine.arguments.contains("--demo"))
        _model = ViewState(initialValue: model)
        let analysis = AnalysisModel(app: model)
        _analysis = ViewState(initialValue: analysis)
        let navigation = Navigation()
        _navigation = ViewState(initialValue: navigation)
        _scan = ViewState(initialValue: ScanModel(app: model, analysis: analysis, navigation: navigation))
    }

    var body: some Scene {
        // A single window, because two would each drive the same measurements.
        Window("WiFi Monitor", id: "main") {
            ContentView().environment(model).environment(analysis).environment(scan).environment(navigation)
        }
        .defaultSize(width: 1000, height: 700)
    }
}
