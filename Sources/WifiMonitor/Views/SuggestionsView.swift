import SwiftUI
import UniformTypeIdentifiers
import WifiCore

struct SuggestionsView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var exporting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Based on each room's latest measurement and your latest recordings. This app never changes a setting: you decide what to try.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Export Report…") { exporting = true }.disabled(model.summaries.isEmpty)
                }
                if model.issues.filter { $0.status == .open }.map(\.finding).isEmpty {
                    if model.summaries.isEmpty && model.recordings.isEmpty {
                        ContentUnavailableView("Nothing measured yet", systemImage: "lightbulb", description: Text("Measure a few rooms first, including the one nearest your router."))
                            .frame(minHeight: 300)
                    } else {
                        ContentUnavailableView("No problems found", systemImage: "checkmark.circle").frame(minHeight: 300)
                    }
                } else {
                    Text("Change one thing at a time, then measure the same rooms again to see whether it helped.").foregroundStyle(.secondary)
                }
                ForEach([Finding.Severity.critical, .warning, .info], id: \.self) { severity in
                    let group = model.issues.filter { $0.status == .open }.map(\.finding).filter { $0.severity == severity }
                    if !group.isEmpty {
                        heading(severity, count: group.count)
                        ForEach(group) { FindingCard(finding: $0) }
                    }
                }
            }
            .padding(20)
        }
        .fileExporter(isPresented: $exporting,
                      document: TextFile(text: Report.markdown(rooms: model.summaries, findings: model.issues.filter { $0.status == .open }.map(\.finding), directory: model.directory)),
                      contentType: UTType(filenameExtension: "md") ?? .plainText, defaultFilename: "Wi-Fi report") { result in
            if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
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

private struct FindingCard: View {
    var finding: Finding

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text(finding.title).font(.headline)
                Text(finding.evidence.withMinusSigns)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(finding.suggestions.enumerated()), id: \.offset) { index, suggestion in
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(suggestion.withMinusSigns)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}

private struct TextFile: FileDocument {
    static let readableContentTypes: [UTType] = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
    var text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
