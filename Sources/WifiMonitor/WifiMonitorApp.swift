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

    init() {
        let model = AppModel(demo: CommandLine.arguments.contains("--demo"))
        _model = ViewState(initialValue: model)
        let analysis = AnalysisModel(app: model)
        _analysis = ViewState(initialValue: analysis)
        _scan = ViewState(initialValue: ScanModel(app: model, analysis: analysis))
    }

    var body: some Scene {
        // A single window, because two would each drive the same measurements.
        Window("WiFi Monitor", id: "main") {
            ContentView().environment(model).environment(analysis).environment(scan)
        }
        .defaultSize(width: 1000, height: 700)
    }
}
