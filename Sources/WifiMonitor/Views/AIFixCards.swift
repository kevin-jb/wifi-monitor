import SwiftUI
import WifiCore

/// A fix that an AI suggested and that you haven't decided about.
struct OpenAdviceCard: View {
    @Environment(AnalysisModel.self) private var analysis
    var advice: Advice
    var fix: () -> Void

    var body: some View {
        IssuePanel(title: advice.fix.advice.title, source: advice.analysis.source.label + (advice.analysis.isNew == true ? ", new" : "")) {
            AdviceText(advice: advice).padding(16)
            Rule()
            HStack(spacing: 8) {
                Button("I Fixed It…", action: fix)
                Button("Dismiss") { analysis.dismiss(advice) }.buttonStyle(.consoleLink).padding(.leading, 8)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}

struct FixedAdviceCard: View {
    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis
    var advice: Advice

    var body: some View {
        IssuePanel(title: advice.fix.advice.title, source: advice.analysis.source.label) {
            if case .fixed(let date, let note, let issues) = advice.fix.state {
                FixNote(note: note, date: date)
                Rule()
                let together = model.issues.filter { issues.contains($0.id) && $0.status == .fixed }.map { "“\($0.finding.title)”" }
                if together.isEmpty { FixOutcome(date: date, about: analysis.lookup(for: advice.analysis)?.spots(advice.fix.advice) ?? []) } else {
                    PanelRow { Notice(text: "Marked together with \(together.joined(separator: ", ")), where you see your rooms before and after.") }
                    Rule()
                }
            }
            Button("Not Fixed After All") { analysis.reopen(advice) }.padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}

struct DismissedAdviceCard: View {
    @Environment(AnalysisModel.self) private var analysis
    var advice: Advice

    var body: some View {
        IssuePanel(title: advice.fix.advice.title, source: advice.analysis.source.label) {
            HStack(alignment: .firstTextBaseline) {
                Text("Suggested \(advice.analysis.date, format: .relative(presentation: .named))").foregroundStyle(.ink2)
                Spacer()
                Button("Restore") { analysis.reopen(advice) }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}

extension Analysis.Source {
    var label: String { self == .other ? "From AI" : "From AI (\(name))" }
}

/// What to change and why, in the AI's words.
struct AdviceText: View {
    @Environment(AnalysisModel.self) private var analysis
    var advice: Advice

    var body: some View {
        let fix = advice.fix.advice
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 10) {
                    if !fix.change.isEmpty { Text(fix.change) }
                    if let place { Text(place).foregroundStyle(.ink2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 10) {
                    if !fix.why.isEmpty { Text(fix.why) }
                    if !fix.check.isEmpty { Text("\(Text("To check:").font(.strong)) \(fix.check)") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .lineSpacing(3)
            if let warning = fix.warning {
                VStack(alignment: .leading, spacing: 4) {
                    Notice(text: warning.risk, symbol: "exclamationmark.triangle.fill", tint: .bad)
                    if !warning.undo.isEmpty { Text("\(Text("To undo:").font(.strong)) \(warning.undo)").foregroundStyle(.ink2) }
                    if warning.isFromApp { Text("The AI didn't mention this. WiFi Monitor added it.").font(.label).foregroundStyle(.muted) }
                }
            }
            if !facts.isEmpty { Text(facts).font(.label).foregroundStyle(.muted) }
            CitedIDs(ids: fix.evidence, analysis: advice.analysis)
        }
    }

    /// Where the change is made.
    private var place: String? {
        let fix = advice.fix.advice, lookup = analysis.lookup(for: advice.analysis)
        let names = AgentNames.names([fix.accessPoint].compactMap { $0 } + fix.places, lookup)
        return names.isEmpty ? nil : "Where: " + names.joined(separator: ", ")
    }

    private var facts: String {
        let fix = advice.fix.advice
        let effort: String? = switch fix.effort {
        case .minutes: "Takes minutes"
        case .hour: "Takes about an hour"
        case .day: "Takes about a day"
        case nil: nil
        }
        return [fix.confidence.map { "How sure: \($0.rawValue)" }, effort, fix.cost.isEmpty ? nil : "Cost: \(fix.cost)"].compactMap { $0 }.joined(separator: "  ·  ")
    }
}

enum AgentNames {
    /// What you call them, each once. An unknown ID stays as it is.
    static func names(_ ids: [String], _ lookup: PackageLookup?) -> [String] {
        ids.map { lookup?.title($0) ?? $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// The records behind a cause or a fix. Each opens when you click it.
struct CitedIDs: View {
    @Environment(AnalysisModel.self) private var analysis
    var ids: [String]
    var reply: Analysis

    init(ids: [String], analysis: Analysis) { self.ids = ids; reply = analysis }

    var body: some View {
        if !ids.isEmpty {
            let lookup = analysis.lookup(for: reply)
            VStack(alignment: .leading, spacing: 6) {
                Text("Based on").font(.label).foregroundStyle(.muted)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(ids, id: \.self) { CitedID(id: $0, lookup: lookup) }
                }
                if lookup != nil, ids.contains(where: { lookup?.title($0) == nil }) {
                    Notice(text: "What's marked isn't in the package, so the AI may have made it up. Be careful with this advice.", symbol: "questionmark.circle", tint: .bad)
                }
            }
        }
    }
}

private struct CitedID: View {
    var id: String
    var lookup: PackageLookup?
    @ViewState private var isOpen = false

    var body: some View {
        if let lookup, let title = lookup.title(id) {
            Button { isOpen = true } label: { HStack(spacing: 6) { Text(id).font(.measured).foregroundStyle(.instrument); Text(title).lineLimit(1) } }
                .buttonStyle(.consoleLink).help("Show what the package says about it")
                .popover(isPresented: $isOpen, arrowEdge: .bottom) { RecordDetails(id: id, title: title, details: lookup.details(id)) }
        } else {
            HStack(spacing: 6) {
                if lookup != nil { Image(systemName: "questionmark.circle").foregroundStyle(.bad).accessibilityLabel("Not in the package") }
                Text(id).font(.measured).foregroundStyle(lookup == nil ? .muted : .bad).lineLimit(1)
            }
        }
    }
}

private struct RecordDetails: View {
    var id: String
    var title: String
    var details: [PackageLookup.Detail]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.heading)
                    Text(id).font(.measured).foregroundStyle(.instrument)
                }
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 8) {
                    ForEach(details, id: \.title) { detail in
                        GridRow {
                            Text(detail.title).foregroundStyle(.muted)
                            Text(detail.value).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .textSelection(.enabled).padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 460).frame(maxHeight: 420)
        // A popover doesn't inherit these from the page.
        .font(.copy).foregroundStyle(.ink).background(.panel)
    }
}
