import Observation
import SwiftUI
import WifiCore

enum Page: String, CaseIterable, Identifiable {
    case live = "Live", rooms = "Rooms", walk = "Walk Test", watch = "Drop Monitor", suggestions = "Suggestions", analysis = "AI Analysis", unifi = "UniFi"

    // The sidebar selects by id, so this must match the selection type.
    var id: Self { self }
    var symbol: String {
        switch self {
        case .live: "wifi"
        case .rooms: "house"
        case .walk: "figure.walk"
        case .watch: "waveform.path.ecg"
        case .suggestions: "lightbulb"
        case .analysis: "text.magnifyingglass"
        case .unifi: "wifi.router"
        }
    }
}

/// What the window shows, so that a button on one page can open another.
@MainActor @Observable
final class Navigation {
    // "-page Rooms" on the command line opens a page directly, for screenshots.
    var page: Page? = UserDefaults.standard.string(forKey: "page").flatMap(Page.init) ?? .live
    var suggestions = IssueState.Status.open
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis
    @Environment(ScanModel.self) private var scan
    @Environment(Navigation.self) private var navigation

    var body: some View {
        @Bindable var model = model
        @Bindable var navigation = navigation
        let current = navigation.page ?? .live
        let problemCount: Int = model.issues.filter { $0.status == .open && $0.finding.severity > .info }.count
        NavigationSplitView {
            List(Page.allCases, selection: $navigation.page) { page in
                let isOpen = page == current
                Label { Text(page.rawValue).foregroundStyle(isOpen ? .person : .ink) } icon: { Image(systemName: page.symbol).foregroundStyle(isOpen ? .person : .muted).frame(width: 22) }
                    .font(.strong)
                    .badge(page == .suggestions ? problemCount : 0)
                    .padding(.vertical, 3)
                    .listRowBackground(RoundedRectangle(cornerRadius: 6).fill(isOpen ? .personSoft : .clear).padding(.horizontal, 10))
                    .background(NoSystemSelection())
            }
            .scrollContentBackground(.hidden).background(.paper)
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
        } detail: {
            VStack(spacing: 0) {
                banner
                switch current {
                case .live: LiveView()
                case .rooms: RoomsView()
                case .walk: RecordingPage(kind: .walk).id(Page.walk)
                case .watch: RecordingPage(kind: .watch).id(Page.watch)
                case .suggestions: SuggestionsView()
                case .analysis: AnalysisView()
                case .unifi: UniFiView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.paper)
            .toolbarBackground(.paper, for: .windowToolbar)
        }
        .font(.copy).foregroundStyle(.ink).tint(.person)
        .buttonStyle(.console).toggleStyle(ConsoleCheckboxStyle())
        .navigationTitle(current.rawValue)
        .task { await model.start() }
        .onChange(of: model.saved.places.map(\.id)) {
            analysis.roomsChanged()
            scan.roomsChanged()
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
    }

    @ViewBuilder private var banner: some View {
        if model.isDemo {
            bar { label("Demo with made-up data. Measuring is off.", symbol: "theatermasks") }
        } else if !model.location.granted {
            bar {
                label("macOS hides access point names until you allow Location. Without it, roaming and channel checks don't work. Your location is never read.",
                      symbol: "location.slash", tint: .person)
                Spacer()
                if model.location.status == .notDetermined {
                    Button("Allow…") { model.location.request() }
                } else {
                    Link("Open Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
                }
            }
        }
    }

    /// Not a `Notice`: its fixed height would set the window's smallest height.
    private func label(_ text: String, symbol: String, tint: Color = .muted) -> some View {
        Label { Text(text).foregroundStyle(.ink2) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 16) { content() }
            .padding(.horizontal, 24).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading).background(.panel)
            .overlay(alignment: .bottom) { Rule() }.overlay(alignment: .top) { Rule() }
    }
}
