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
                if model.findings.isEmpty {
                    if model.summaries.isEmpty && model.recordings.isEmpty {
                        ContentUnavailableView("Nothing measured yet", systemImage: "lightbulb", description: Text("Measure a few rooms first, including the one nearest your router."))
                            .frame(minHeight: 300)
                    } else {
                        ContentUnavailableView("No problems found", systemImage: "checkmark.circle").frame(minHeight: 300)
                    }
                } else {
                    Notice(text: "Change one thing at a time, then measure the same rooms again to see whether it helped.", symbol: "arrow.triangle.2.circlepath")
                }
                ForEach(model.findings) { finding in
                    Card {
                        VStack(alignment: .leading, spacing: 4) {
                            Label { Text(finding.severity.label).foregroundStyle(.secondary) } icon: {
                                Image(systemName: finding.severity.symbol).foregroundStyle(finding.severity.color)
                            }.font(.callout)
                            Text(finding.title).font(.headline)
                            Text(finding.evidence)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(finding.suggestions.enumerated()), id: \.offset) { index, suggestion in
                                HStack(alignment: .firstTextBaseline) {
                                    Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                                    Text(suggestion)
                                }
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                }
            }
            .padding(20)
        }
        .fileExporter(isPresented: $exporting,
                      document: TextFile(text: Report.markdown(rooms: model.summaries, findings: model.findings, directory: model.directory)),
                      contentType: UTType(filenameExtension: "md") ?? .plainText, defaultFilename: "Wi-Fi report") { result in
            if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
    }
}

private struct TextFile: FileDocument {
    static let readableContentTypes: [UTType] = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
    var text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
