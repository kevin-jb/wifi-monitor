import SwiftUI
import UniformTypeIdentifiers
import WifiCore

struct SuggestionsView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var shown = IssueState.Status.open
    @ViewState private var fixing: IssueState?
    /// Written when you press Export, because it reads whole recordings.
    @ViewState private var report: TextFile?
    @ViewState private var exporting = false

    /// The ones that suggestions rest on.
    private var latestRecordings: [Recording] {
        [Recording.Kind.walk, .watch].compactMap { kind in model.recordings.first { $0.kind == kind && !model.isTest($0.id.uuidString) } }
    }
    private var nothingMeasured: Bool { model.summaries.isEmpty && latestRecordings.isEmpty }

    var body: some View {
        let issues = model.issues.filter { $0.status == shown }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Suggestions stay here until you say what happened to them. This app never changes a setting: you decide what to try.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Export Report…") {
                        report = TextFile(text: Report.markdown(rooms: model.summaries, issues: model.issues, recordings: latestRecordings, directory: model.directory))
                        exporting = true
                    }
                    .disabled(nothingMeasured)
                }
                Picker("Show", selection: $shown) {
                    Text(title("Open", .open)).tag(IssueState.Status.open)
                    Text(title("Fixed", .fixed)).tag(IssueState.Status.fixed)
                    Text(title("Dismissed", .dismissed)).tag(IssueState.Status.dismissed)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if issues.isEmpty { empty } else {
                    switch shown {
                    case .open: open(issues)
                    case .fixed:
                        Text("If a fixed problem is seen again, its suggestion reopens by itself.").foregroundStyle(.secondary)
                        // Latest first, because that's the one you're waiting to see the effect of.
                        ForEach(issues.sorted { ($0.fixes.last?.date ?? .distantPast) > ($1.fixes.last?.date ?? .distantPast) }) { FixedIssueCard(issue: $0) }
                    case .dismissed:
                        Text("These stay hidden, even when they're seen again, until you restore them.").foregroundStyle(.secondary)
                        ForEach(issues) { DismissedIssueCard(issue: $0) }
                    }
                }
            }
            .padding(20)
        }
        .sheet(item: $fixing) { issue in FixSheet(issue: issue) { model.markFixed(issue.id, note: $0) } }
        .fileExporter(isPresented: $exporting, document: report,
                      contentType: UTType(filenameExtension: "md") ?? .plainText, defaultFilename: "Wi-Fi report") { result in
            if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
    }

    private func title(_ name: String, _ status: IssueState.Status) -> String {
        "\(name) (\(model.issues.filter { $0.status == status }.count))"
    }

    @ViewBuilder private func open(_ issues: [IssueState]) -> some View {
        Text("Change one thing at a time, then measure the same rooms again to see whether it helped.").foregroundStyle(.secondary)
        ForEach([Finding.Severity.critical, .warning, .info], id: \.self) { severity in
            let group = issues.filter { $0.finding.severity == severity }
            if !group.isEmpty {
                heading(severity, count: group.count)
                ForEach(group) { issue in OpenIssueCard(issue: issue) { fixing = issue } }
            }
        }
    }

    private var empty: some View {
        Group {
            switch shown {
            case .open where nothingMeasured:
                ContentUnavailableView("Nothing measured yet", systemImage: "lightbulb", description: Text("Measure a few rooms first, including the one nearest your router."))
            case .open:
                ContentUnavailableView(model.issues.isEmpty ? "No problems found" : "No open suggestions", systemImage: "checkmark.circle")
            case .fixed:
                ContentUnavailableView("Nothing fixed yet", systemImage: "wrench.and.screwdriver", description: Text("After you change something, press I Fixed It on its suggestion. You can then compare your rooms before and after."))
            case .dismissed:
                ContentUnavailableView("Nothing dismissed", systemImage: "eye.slash", description: Text("Dismiss a suggestion you don't want to follow. It stays hidden, even when it's seen again, until you restore it here."))
            }
        }
        .frame(minHeight: 300)
    }

    private func heading(_ severity: Finding.Severity, count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: severity.symbol).foregroundStyle(severity.color)
            Text(severity.label)
            Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.title3.weight(.medium))
        .padding(.top, 16).padding(.bottom, -4) // Closer to its own cards than to the ones above.
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

private struct TextFile: FileDocument {
    static let readableContentTypes: [UTType] = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
    var text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
