import SwiftUI
import WifiCore

/// The replies you've pasted or an AI saved, on the analysis page.
struct ReplyList: View {
    @Environment(AnalysisModel.self) private var analysis
    @ViewState private var pasting = false
    @ViewState private var deleting: Analysis?

    var body: some View {
        Panel {
            PanelHeader(title: "What the AI said") { Button("Paste a Reply…") { pasting = true } }
            PanelRow {
                Text("Copy the AI's whole answer and paste it here. Its fixes then appear in Suggestions, where you can mark them as fixed and see whether they helped.")
                    .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 720, alignment: .leading)
            }
            ForEach(analysis.analyses) { item in
                Rule()
                HStack(spacing: 16) {
                    Text(item.source.name).font(.strong)
                    Stamp(item.date.formatted(date: .abbreviated, time: .shortened))
                    Text(contents(item)).font(.label).foregroundStyle(.muted)
                    if item.isNew == true { Text("New").font(.label).foregroundStyle(.person) }
                    Spacer()
                    Button("Open") { analysis.opened = item.id }.accessibilityLabel("Open the reply from \(item.date.formatted(date: .abbreviated, time: .shortened))")
                    Button("Delete…") { deleting = item }.accessibilityLabel("Delete the reply from \(item.date.formatted(date: .abbreviated, time: .shortened))")
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .sheet(isPresented: $pasting) { PasteSheet() }
        .modifier(DeleteReply(deleting: $deleting))
    }

    private func contents(_ item: Analysis) -> String {
        (item.note != nil ? "Kept as a note" : item.fixes.count == 1 ? "1 fix" : "\(item.fixes.count) fixes") + (item.package.map { ", package \($0)" } ?? "")
    }
}

private struct DeleteReply: ViewModifier {
    @Environment(AnalysisModel.self) private var analysis
    @Binding var deleting: Analysis?

    func body(content: Content) -> some View {
        content.confirmationDialog("Delete this reply?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("Delete", role: .destructive) { analysis.delete(item) }
        } message: { _ in
            Text("Its fixes disappear from Suggestions. The app's own suggestions keep what you noted.")
        }
    }
}

// MARK: Pasting

private struct PasteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AnalysisModel.self) private var analysis
    @AppStorage("replySource") private var source = Analysis.Source.claude
    @ViewState private var text = ""
    /// What came out of the text, until you change it.
    @ViewState private var read: Analysis?
    @ViewState private var package: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Paste a reply").font(.heading)
            HStack(spacing: 12) {
                Text("From").foregroundStyle(.muted)
                Segments(options: Analysis.Source.allCases.map { ($0, $0.name) }, selection: $source)
                Spacer()
                PasteButton(payloadType: String.self) { strings in Task { @MainActor in text = strings.joined(separator: "\n") } }
            }
            TextEditor(text: $text).font(.measured).scrollContentBackground(.hidden).padding(8).background(.paper)
                .overlay { Rectangle().strokeBorder(.rule) }.frame(height: 240).accessibilityLabel("The AI's reply")
            if let read { result(read) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if let read, read.note != .isPackage {
                    Button(read.note == nil ? "Save" : "Keep as a Note") { save(read) }.buttonStyle(.consolePrimary).keyboardShortcut(.defaultAction)
                } else {
                    Button("Read Reply", action: readText).buttonStyle(.consolePrimary).keyboardShortcut(.defaultAction)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(20).frame(width: 640)
        // A sheet doesn't inherit these from the page.
        .font(.copy).foregroundStyle(.ink).tint(.person).buttonStyle(.console).background(.panel)
        .onChange(of: text) { read = nil }
    }

    @ViewBuilder private func result(_ read: Analysis) -> some View {
        if let note = read.note { Notice(text: note.explanation, symbol: "exclamationmark.triangle", tint: .person) } else {
            Notice(text: "Found \(read.fixes.count == 1 ? "1 fix" : "\(read.fixes.count) fixes").", symbol: "checkmark.circle.fill", tint: .good)
        }
        if read.note != .isPackage, !analysis.packages.isEmpty {
            HStack(spacing: 12) {
                Text(read.note == nil ? "The reply doesn't say which package it's about." : "Which package is it about?").foregroundStyle(.ink2)
                PackagePicker(selection: $package)
            }
        }
    }

    private func readText() {
        let result = Analysis(text: text, source: source)
        // With everything known there's nothing left to ask.
        if result.note == nil, result.package != nil || analysis.packages.isEmpty { return save(result) }
        package = analysis.packages.first?.number
        read = result
    }

    private func save(_ read: Analysis) {
        var read = read
        read.source = source
        if read.package == nil { read.package = package }
        dismiss()
        analysis.add(read)
    }
}

private struct PackagePicker: View {
    @Environment(AnalysisModel.self) private var analysis
    @Binding var selection: Int?

    var body: some View {
        let title = selection.map { "Package \($0)" } ?? "Not known"
        Menu {
            Picker("Package", selection: $selection) {
                ForEach(analysis.packages) { Text("Package \($0.number)").tag(Int?.some($0.number)) }
                Text("Not known").tag(Int?.none)
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 8) { Text(title); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.muted) }
        }
        .menuStyle(.button).buttonStyle(.console).menuIndicator(.hidden).fixedSize().accessibilityLabel("Package, \(title)")
    }
}

private extension AgentReply.Unreadable {
    var explanation: String {
        switch self {
        case .noList: "There's no list of fixes in this text that the app can read. Ask the AI to add the JSON block from the instructions, and paste its answer again. You can also keep this one as a note."
        case .cutOff: "The list at the end is cut off. Copy the whole answer, or ask the AI to repeat the JSON block. You can also keep this one as a note."
        case .damaged: "The list has a mistake that the app can't read past. Ask the AI to repeat the JSON block. You can also keep this one as a note."
        case .isPackage: "This is the package itself. Paste it into a chat with the AI, then copy its answer and paste that here."
        }
    }
}

// MARK: One reply

struct ReplyView: View {
    @Environment(AnalysisModel.self) private var analysis
    var item: Analysis
    @ViewState private var fixing: Advice?
    @ViewState private var deleting: Analysis?
    @ViewState private var showsText = false

    var body: some View {
        header
        if item.note != nil {
            Notice(text: "The app couldn't read a list of fixes from this reply, so it's kept as a note.", symbol: "note.text")
        }
        if item.package == nil || !analysis.packages.contains(where: { $0.number == item.package }) { package }
        if !item.summary.isEmpty || !item.causes.isEmpty { causes }
        ForEach(item.fixes) { fix in
            let advice = Advice(analysis: item, fix: fix)
            switch fix.state {
            case .open: OpenAdviceCard(advice: advice) { fixing = advice }
            case .fixed: FixedAdviceCard(advice: advice)
            case .dismissed: DismissedAdviceCard(advice: advice)
            }
        }
        if !item.tests.isEmpty { tests }
        Panel {
            PanelHeader(title: "The whole reply") {
                if item.note == nil { Button(showsText ? "Hide" : "Show") { showsText.toggle() }.accessibilityLabel(showsText ? "Hide the whole reply" : "Show the whole reply") }
            }
            if showsText || item.note != nil { LongText(text: item.text).frame(height: 360) }
        }
        .sheet(item: $fixing) { advice in
            FixSheet(title: advice.fix.advice.title, together: analysis.openIssues(citedBy: advice).map(\.finding.title)) { analysis.markFixed(advice, note: $0) }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Button { analysis.opened = nil } label: { Label("AI Analysis", systemImage: "chevron.left") }.buttonStyle(.consoleLink).keyboardShortcut(.cancelAction)
                Text(item.source == .other ? "An AI's reply" : "\(item.source.name)'s reply").pageTitle()
                Stamp(item.date.formatted(date: .abbreviated, time: .shortened) + (item.package.map { ", package \($0)" } ?? ""))
                Text("An AI can be wrong. Look at what each piece of advice is based on before you buy or drill anything.").foregroundStyle(.ink2)
            }
            Spacer(minLength: 0)
            Button("Delete…") { deleting = item }.padding(.top, 28)
        }
        .modifier(DeleteReply(deleting: $deleting))
    }

    /// Without it, nothing that the reply cites can be shown.
    private var package: some View {
        Panel {
            PanelRow {
                Notice(text: item.package.map { "Package \($0) isn't on this Mac, so the app can't check what this reply is based on." } ?? "The reply doesn't say which package it's about, so the app can't check what it's based on.",
                       symbol: "questionmark.circle", tint: .person)
                if !analysis.packages.isEmpty {
                    HStack(spacing: 12) {
                        Text("It's about").foregroundStyle(.ink2)
                        PackagePicker(selection: Binding(get: { item.package }, set: { analysis.setPackage($0, of: item) }))
                    }
                }
            }
        }
    }

    private var causes: some View {
        Panel {
            PanelHeader(title: "What's going on")
            if !item.summary.isEmpty { PanelRow { Text(item.summary).lineSpacing(4).frame(maxWidth: 720, alignment: .leading) } }
            ForEach(Array(item.causes.enumerated()), id: \.offset) { _, cause in
                Rule()
                PanelRow {
                    Text(cause.text).lineSpacing(3)
                    if let confidence = cause.confidence { Text("How sure: \(confidence.rawValue)").font(.label).foregroundStyle(.muted) }
                    CitedIDs(ids: cause.evidence, analysis: item)
                }
            }
        }
        .textSelection(.enabled)
    }

    private var tests: some View {
        Panel {
            PanelHeader(title: "Tests that would help")
            ForEach(Array(item.tests.enumerated()), id: \.offset) { index, test in
                if index > 0 { Rule() }
                PanelRow {
                    let place = test.place.map { AgentNames.names([$0], analysis.lookup(for: item))[0] }
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text([test.test?.name ?? "Another test", place].compactMap { $0 }.joined(separator: ", ")).font(.strong)
                            if !test.why.isEmpty { Text(test.why).foregroundStyle(.ink2) }
                        }
                        Spacer(minLength: 0)
                        TestButton(request: test, spots: test.place.flatMap { analysis.lookup(for: item)?.spots($0) } ?? [])
                    }
                }
            }
        }
        .textSelection(.enabled)
    }
}

/// Starts what the AI asked for.
private struct TestButton: View {
    @Environment(AppModel.self) private var model
    @Environment(ScanModel.self) private var scan
    @Environment(Navigation.self) private var navigation
    var request: AgentReply.TestRequest
    /// Empty if the AI named no place.
    var spots: [UUID]

    var body: some View {
        Group {
            switch request.test {
            case .room, .speed:
                Button(spots.isEmpty ? "Measure All Spots" : "Measure") {
                    Task { await scan.measure(Set(spots.isEmpty ? model.saved.places.map(\.id) : spots), speedTest: request.test == .speed) }
                }
                .disabled(scan.current != nil || scan.isReadingUniFi || model.saved.rooms.isEmpty)
                .help(scan.current.map { "Finish scan \($0.number) first" } ?? "The app shows you where to go")
            case .walk: Button("Start") { record(.walk, on: .walk) }
            case .drops: Button("Start") { record(.watch, on: .watch) }
            case .unifi:
                Button("Read Now") {
                    Task {
                        await model.refreshConsole()
                        navigation.page = .unifi
                    }
                }
            case nil: EmptyView()
            }
        }
        .disabled(model.isBusy || model.isDemo)
        .accessibilityHint(request.test?.name ?? "")
    }

    private func record(_ kind: Recording.Kind, on page: Page) {
        navigation.page = page
        model.startRecording(kind)
    }
}

extension AgentReply.Test {
    var name: String {
        switch self {
        case .room: "Measurement"
        case .speed: "Measurement with a speed test"
        case .walk: "Walk Test"
        case .drops: "Drop Monitor"
        case .unifi: "UniFi reading"
        }
    }
}
