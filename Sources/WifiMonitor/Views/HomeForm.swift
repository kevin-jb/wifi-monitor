import SwiftUI
import WifiCore

/// Every answer is optional.
struct HomeForm: View {
    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis
    @AppStorage("areaUnit") private var areaUnit = Locale.current.measurementSystem == .us ? AreaUnit.squareFeet : .squareMetres

    var body: some View {
        @Bindable var analysis = analysis
        Group {
            home($analysis.profile)
            limits($analysis.profile)
            problems($analysis.profile)
            if !model.saved.rooms.isEmpty { rooms($analysis.profile) }
        }
        .disabled(analysis.problem != nil)
        .onAppear { analysis.fillAccessPointModels() }
        .onChange(of: model.snapshot) { analysis.fillAccessPointModels() }
    }

    // MARK: Groups

    private func home(_ profile: Binding<HomeProfile>) -> some View {
        Panel {
            PanelHeader(title: "Your home")
            PanelRow {
                AnswerRow("Type") { Segments(options: [(nil, "Unknown"), (.house, "House"), (.apartment, "Apartment"), (.other, "Other")], selection: profile.kind) }
                AnswerRow("Size") {
                    NumberField(title: "Size", value: Binding(get: { profile.wrappedValue.areaM2.map(areaUnit.shown) }, set: { profile.wrappedValue.areaM2 = $0.map(areaUnit.squareMetres) }))
                        // Shows the size in the other unit.
                        .id(areaUnit)
                    Segments(options: AreaUnit.allCases.map { ($0, $0.rawValue) }, selection: $areaUnit)
                }
                AnswerRow("Floors") { NumberField(title: "Floors", value: Binding(get: { profile.wrappedValue.floors.map(Double.init) }, set: { profile.wrappedValue.floors = $0.flatMap { Int(exactly: $0) } }), isWhole: true) }
                AnswerRow("Walls") {
                    Segments(options: [(nil, "Unknown"), (.light, "Plasterboard or wood"), (.brick, "Brick"), (.concrete, "Concrete"), (.mixed, "Mixed")], selection: profile.walls)
                }
                AnswerRow("Internet plan") {
                    NumberField(title: "Download, in Mbps", value: profile.planDownMbps)
                    Text("Mbps down").foregroundStyle(.ink2)
                    NumberField(title: "Upload, in Mbps", value: profile.planUpMbps)
                    Text("Mbps up").foregroundStyle(.ink2)
                }
                AnswerRow("Router model") { AnswerField("Router model", example: "FRITZ!Box 7590", text: profile.routerModel) }
                AnswerRow("Access point models") { AnswerField("Access point models", example: "U6 Pro, U6 Mesh", text: profile.accessPointModels) }
            }
        }
    }

    private func limits(_ profile: Binding<HomeProfile>) -> some View {
        Panel {
            PanelHeader(title: "What's possible")
            PanelRow {
                AnswerRow("Own or rent") { Segments(options: [(nil, "Unknown"), (true, "Own"), (false, "Rent")], selection: profile.isOwned) }
                AnswerRow("Drilling") { YesNo(answer: profile.canDrill) }
                AnswerRow("A new cable") { YesNo(answer: profile.canAddCable) }
                AnswerRow("Budget") { AnswerField("Budget", example: "Up to 300 euros", text: profile.budget) }
                AnswerRow("Has to stay") { AnswerField("Equipment that has to stay", example: "The provider's router", text: profile.mustStay) }
            }
        }
    }

    private func problems(_ profile: Binding<HomeProfile>) -> some View {
        Panel {
            PanelHeader(title: "What bothers you") {
                Button("Add Problem") { profile.wrappedValue.problems.append(.init()) }
            }
            if profile.wrappedValue.problems.isEmpty {
                PanelRow { Text("Say what goes wrong, in your own words. An AI looks at these first.").foregroundStyle(.ink2) }
            }
            ForEach(profile.problems) { $problem in
                if problem.id != profile.wrappedValue.problems.first?.id { Rule() }
                PanelRow {
                    AnswerRow("What happens") { AnswerField("What happens", example: "Video calls freeze", text: $problem.text) }
                    AnswerRow("When") { AnswerField("When", example: "Most evenings", text: $problem.when) }
                    AnswerRow("Devices") { AnswerField("Devices", example: "MacBook, both phones", text: $problem.devices) }
                    if !model.saved.rooms.isEmpty {
                        AnswerRow("Rooms") {
                            // Wraps, however many rooms there are.
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 0) {
                                ForEach(model.saved.rooms) { room in
                                    Toggle(isOn: Binding(get: { problem.rooms.contains(room.id) }, set: { isOn in
                                        problem.rooms.removeAll { $0 == room.id }
                                        if isOn { problem.rooms.append(room.id) }
                                    })) { Text(room.name).lineLimit(1) }
                                }
                            }
                        }
                    }
                    HStack {
                        Toggle("The connection drops", isOn: $problem.connectionDrops)
                        Spacer()
                        Button("Remove") { [id = problem.id] in profile.wrappedValue.problems.removeAll { $0.id == id } }
                            .buttonStyle(.consoleLink).accessibilityLabel("Remove this problem")
                    }
                }
            }
        }
    }

    private func rooms(_ profile: Binding<HomeProfile>) -> some View {
        Panel {
            PanelHeader(title: "Your rooms")
            ForEach(model.saved.rooms) { room in
                let answers = Binding(get: { profile.wrappedValue.rooms[room.id] ?? .init() }, set: { profile.wrappedValue.rooms[room.id] = $0 == .init() ? nil : $0 })
                if room.id != model.saved.rooms.first?.id { Rule() }
                PanelRow {
                    HStack {
                        Text(room.name).font(.heading).tracking(-0.2).lineLimit(2)
                        Spacer()
                        Toggle("The router is here", isOn: Binding(get: { profile.wrappedValue.routerRoom == room.id }, set: { profile.wrappedValue.routerRoom = $0 ? room.id : nil }))
                    }
                    AnswerRow("Floor") { AnswerField("Floor of \(room.name)", example: "Ground floor", text: answers.floor) }
                    AnswerRow("Used for") { AnswerField("What \(room.name) is used for", example: "Video calls", text: answers.use) }
                    AnswerRow("Access point here") { YesNo(answer: answers.hasAccessPoint) }
                    AnswerRow("Network socket here") { YesNo(answer: answers.hasNetworkSocket) }
                }
            }
        }
    }
}

// MARK: Controls

private struct AnswerRow<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(.muted).frame(width: 150, alignment: .leading).accessibilityHidden(true)
            content
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

private struct YesNo: View {
    @Binding var answer: Bool?
    var body: some View { Segments(options: [(nil, "Unknown"), (true, "Yes"), (false, "No")], selection: $answer) }
}

private struct AnswerField: View {
    var title: String
    var example: String
    @Binding var text: String

    init(_ title: String, example: String, text: Binding<String>) { self.title = title; self.example = example; _text = text }

    var body: some View {
        TextField(title, text: $text, prompt: Text(example).foregroundStyle(.muted)).fieldWell().frame(maxWidth: 420)
    }
}

/// Takes every keystroke. A field with a number format only takes the result.
private struct NumberField: View {
    var title: String
    @Binding var value: Double?
    var isWhole = false
    @ViewState private var text = ""

    private var typed: Double? {
        let number = TypedNumber.value(text)
        return isWhole ? number.flatMap { $0 == $0.rounded() && $0 < 1000 ? $0 : nil } : number
    }

    var body: some View {
        HStack(spacing: 6) {
            TextField(title, text: $text, prompt: Text("")).fieldWell().frame(width: 84)
            if typed == nil && !text.isEmpty {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.bad).help("This isn't a number that fits here.").accessibilityLabel("This isn't a number that fits here.")
            }
        }
        .onAppear { text = TypedNumber.text(value) }
        .onChange(of: text) {
            // What's shown is rounded, so only take it if you changed it.
            if text != TypedNumber.text(value) { value = typed }
        }
    }
}
