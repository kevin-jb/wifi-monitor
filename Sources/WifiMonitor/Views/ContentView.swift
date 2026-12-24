import SwiftUI
import WifiCore

enum Page: String, CaseIterable, Identifiable {
    case live = "Live", rooms = "Rooms", walk = "Walk Test", watch = "Drop Monitor", suggestions = "Suggestions", unifi = "UniFi"

    // The sidebar selects by id, so this must match the selection type.
    var id: Self { self }
    var symbol: String {
        switch self {
        case .live: "wifi"
        case .rooms: "house"
        case .walk: "figure.walk"
        case .watch: "waveform.path.ecg"
        case .suggestions: "lightbulb"
        case .unifi: "wifi.router"
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    // "-page Rooms" on the command line opens a page directly, for screenshots.
    @ViewState private var page: Page? = UserDefaults.standard.string(forKey: "page").flatMap(Page.init) ?? .live

    var body: some View {
        @Bindable var model = model
        let problemCount: Int = model.issues.filter { $0.status == .open && $0.finding.severity > .info }.count
        NavigationSplitView {
            List(Page.allCases, selection: $page) { page in
                Label(page.rawValue, systemImage: page.symbol)
                    .badge(page == .suggestions ? problemCount : 0)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            Group {
                switch page ?? .live {
                case .live: LiveView()
                case .rooms: RoomsView()
                case .walk: RecordingPage(kind: .walk).id(Page.walk)
                case .watch: RecordingPage(kind: .watch).id(Page.watch)
                case .suggestions: SuggestionsView()
                case .unifi: UniFiView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) { banner }
        }
        .navigationTitle((page ?? .live).rawValue)
        .task { await model.start() }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
    }

    @ViewBuilder private var banner: some View {
        if model.isDemo {
            bar { Label("Demo with made-up data. Measuring is off.", systemImage: "theatermasks") }
        } else if !model.location.granted {
            bar {
                Label("macOS hides access point names until you allow Location. Without it, roaming and channel checks don't work. Your location is never read.",
                      systemImage: "location.slash")
                Spacer()
                if model.location.status == .notDetermined {
                    Button("Allow…") { model.location.request() }
                } else {
                    Link("Open Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
                }
            }
        }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        HStack { content() }
            .font(.callout).padding(.horizontal, 20).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading).background(.bar)
    }
}
