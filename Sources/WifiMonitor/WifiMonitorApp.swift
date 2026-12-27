import SwiftUI
import WifiCore

@main
struct WifiMonitorApp: App {
    @ViewState private var model: AppModel
    @ViewState private var analysis: AnalysisModel

    init() {
        let model = AppModel(demo: CommandLine.arguments.contains("--demo"))
        _model = ViewState(initialValue: model)
        _analysis = ViewState(initialValue: AnalysisModel(app: model))
    }

    var body: some Scene {
        // A single window, because two would each drive the same measurements.
        Window("WiFi Monitor", id: "main") {
            ContentView().environment(model).environment(analysis)
        }
        .defaultSize(width: 1000, height: 700)
    }
}
