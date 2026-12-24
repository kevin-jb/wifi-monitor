import SwiftUI
import WifiCore

@main
struct WifiMonitorApp: App {
    @ViewState private var model = AppModel(demo: CommandLine.arguments.contains("--demo"))

    var body: some Scene {
        // A single window, because two would each drive the same measurements.
        Window("WiFi Monitor", id: "main") {
            ContentView().environment(model)
        }
        .defaultSize(width: 1000, height: 700)
    }
}
