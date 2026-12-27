import SwiftUI
import WifiCore

/// Everything about getting advice from an AI.
struct AnalysisView: View {
    @Environment(AnalysisModel.self) private var analysis

    var body: some View {
        PageBody {
            if let problem = analysis.problem {
                Notice(text: problem, symbol: "exclamationmark.triangle", tint: .bad).textSelection(.enabled)
            } else {
                Text("An AI gives better advice if it knows your home. Fill in what you know and leave the rest. It's saved as you type and stays on this Mac until you share it.")
                    .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 640, alignment: .leading)
            }
            HomeForm()
        }
    }
}
