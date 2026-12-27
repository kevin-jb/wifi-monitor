import SwiftUI
import UniformTypeIdentifiers
import WifiCore

struct SuggestionsView: View {
    /// What the sheet asks about.
    private struct Fixing: Identifiable {
        var id: String
        var title: String
        var together: [String] = []
        var save: (String) -> Void
    }

    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis
    @Environment(Navigation.self) private var navigation
    @ViewState private var fixing: Fixing?
    /// Written when you press Export, because it reads whole recordings.
    @ViewState private var report: TextFile?
    @ViewState private var exporting = false

    /// The ones that suggestions rest on.
    private var latestRecordings: [Recording] {
        [Recording.Kind.walk, .watch].compactMap { kind in model.recordings.first { $0.kind == kind && !model.isTest($0.id.uuidString) } }
    }
    private var nothingMeasured: Bool { model.summaries.isEmpty && latestRecordings.isEmpty }

    private var shown: IssueState.Status { navigation.suggestions }

    var body: some View {
        @Bindable var navigation = navigation
        let issues = model.issues.filter { $0.status == shown }, advice = analysis.advice(shown)
        PageBody {
            HStack(alignment: .top, spacing: 40) {
                Text("Suggestions stay here until you say what happened to them. This app never changes a setting: you decide what to try.")
                    .lineSpacing(4).foregroundStyle(.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520, alignment: .leading)
                Spacer(minLength: 0)
                Button("Export Report…") {
                    report = TextFile(text: Report.markdown(rooms: model.summaries, issues: model.issues, recordings: latestRecordings, directory: model.directory))
                    exporting = true
                }
                .disabled(nothingMeasured)
            }
            Segments(options: [(.open, title("Open", .open)), (.fixed, title("Fixed", .fixed)), (.dismissed, title("Dismissed", .dismissed))], selection: $navigation.suggestions)
                .accessibilityElement(children: .contain).accessibilityLabel("Show")
            if issues.isEmpty && advice.isEmpty { empty } else {
                switch shown {
                case .open: open(issues, advice)
                case .fixed:
                    Text("If a fixed problem is seen again, its suggestion reopens by itself.").foregroundStyle(.ink2)
                    ForEach(advice) { FixedAdviceCard(advice: $0) }
                    // Latest first, because that's the one you're waiting to see the effect of.
                    ForEach(issues.sorted { ($0.fixes.last?.date ?? .distantPast) > ($1.fixes.last?.date ?? .distantPast) }) { FixedIssueCard(issue: $0) }
                case .dismissed:
                    Text("These stay hidden, even when they're seen again, until you restore them.").foregroundStyle(.ink2)
                    ForEach(advice) { DismissedAdviceCard(advice: $0) }
                    ForEach(issues) { DismissedIssueCard(issue: $0) }
                }
            }
        }
        .onDisappear { analysis.markSeen() }
        .sheet(item: $fixing) { item in
            FixSheet(title: item.title, together: item.together) { note in
                item.save(note)
                // Where you can measure again.
                navigation.suggestions = .fixed
            }
        }
        .fileExporter(isPresented: $exporting, document: report,
                      contentType: TextFile.markdown, defaultFilename: "Wi-Fi report") { result in
            if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
    }

    private func title(_ name: String, _ status: IssueState.Status) -> String {
        "\(name) (\(model.issues.filter { $0.status == status }.count + analysis.advice(status).count))"
    }

    @ViewBuilder private func open(_ issues: [IssueState], _ advice: [Advice]) -> some View {
        Text("Change one thing at a time, then measure the same rooms again to see whether it helped.").foregroundStyle(.ink2)
        if !advice.isEmpty {
            heading("From AI", symbol: "text.magnifyingglass", color: .instrument, count: advice.count)
            ForEach(advice) { item in
                OpenAdviceCard(advice: item) {
                    fixing = Fixing(id: item.id.uuidString, title: item.fix.advice.title, together: analysis.openIssues(citedBy: item).map(\.finding.title)) { analysis.markFixed(item, note: $0) }
                }
            }
        }
        ForEach([Finding.Severity.critical, .warning, .info], id: \.self) { severity in
            let group = issues.filter { $0.finding.severity == severity }
            if !group.isEmpty {
                heading(severity.label, symbol: severity.symbol, color: severity.color, count: group.count)
                ForEach(group) { issue in
                    OpenIssueCard(issue: issue) { fixing = Fixing(id: issue.id, title: issue.finding.title) { model.markFixed(issue.id, note: $0) } }
                }
            }
        }
    }

    private var empty: some View {
        Group {
            switch shown {
            case .open where nothingMeasured:
                EmptyNote("Nothing measured yet", "Measure a few rooms first, including the one nearest your router.")
            case .open:
                EmptyNote(model.issues.isEmpty ? "No problems found" : "No open suggestions")
            case .fixed:
                EmptyNote("Nothing fixed yet", "After you change something, press I Fixed It on its suggestion. You can then compare your rooms before and after.")
            case .dismissed:
                EmptyNote("Nothing dismissed", "Dismiss a suggestion you don't want to follow. It stays hidden, even when it's seen again, until you restore it here.")
            }
        }
    }

    private func heading(_ title: String, symbol: String, color: Color, count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(title)
            Text("\(count)").foregroundStyle(.muted)
        }
        .font(.heading)
        .padding(.top, 12).padding(.bottom, -8) // Closer to its own cards than to the ones above.
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// A file to export, byte for byte.
struct TextFile: FileDocument {
    static let markdown = UTType(filenameExtension: "md") ?? .plainText
    static let readableContentTypes: [UTType] = [markdown, .plainText, .json]
    var data: Data
    var type = markdown

    init(text: String) { data = Data(text.utf8) }
    init(json: Data) { data = json; type = .json }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
