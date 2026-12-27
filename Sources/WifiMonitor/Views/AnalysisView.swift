import SwiftUI
import WifiCore

/// Everything about getting advice from an AI.
struct AnalysisView: View {
    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis

    var body: some View {
        PageBody {
            if let review = analysis.review {
                PackageReview(review: review)
            } else {
                if let problem = analysis.problem { Notice(text: problem, symbol: "exclamationmark.triangle", tint: .bad).textSelection(.enabled) }
                PackageList()
                VStack(alignment: .leading, spacing: 8) {
                    Text("What an AI can't measure").pageTitle()
                    Text("Fill in what you know and leave the rest. It's saved as you type and stays on this Mac until you share a package.")
                        .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 640, alignment: .leading)
                }
                .padding(.top, 12)
                HomeForm()
            }
        }
        // "-review YES" on the command line opens a package directly, for screenshots.
        .onAppear { if model.isDemo, analysis.review == nil, UserDefaults.standard.bool(forKey: "review") { analysis.startReview() } }
    }
}

private struct PackageList: View {
    @Environment(AnalysisModel.self) private var analysis
    @ViewState private var deleting: SavedPackage?

    var body: some View {
        Panel {
            PanelHeader(title: "Packages for an AI") {
                Button("Review a New Package") { analysis.startReview() }.buttonStyle(.consolePrimary).disabled(!analysis.hasMeasurements || analysis.problem != nil)
            }
            PanelRow {
                Text("A package holds your measurements, what the app found and what you tell it below. Claude, ChatGPT or another AI can use it to find causes and suggest fixes. You see all of it first, and nothing leaves this Mac until you copy or export it.")
                    .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 720, alignment: .leading)
                if !analysis.hasMeasurements { Notice(text: "Measure at least one room first.") }
                if analysis.isOutdated, let newest = analysis.packages.first { Notice(text: "You've measured since package \(newest.number). Review a new one to include that.") }
            }
            ForEach(analysis.packages) { package in
                Rule()
                HStack(spacing: 16) {
                    Text("Package \(package.number)").font(.strong)
                    if let date = package.date() { Stamp(date.formatted(date: .abbreviated, time: .shortened)) }
                    Spacer()
                    Button("Open") { analysis.open(package) }.accessibilityLabel("Open package \(package.number)")
                    Button("Delete…") { deleting = package }.accessibilityLabel("Delete package \(package.number)")
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .confirmationDialog("Delete package \(deleting?.number ?? 0)?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { package in
            Button("Delete", role: .destructive) { analysis.delete(package) }
        } message: { _ in
            Text("Your measurements stay. This doesn't remove copies you've already given to an AI.")
        }
    }
}
