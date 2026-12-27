import Foundation

/// An AI's fix as Suggestions shows it.
public struct Advice: Equatable, Identifiable, Sendable {
    public var analysis: Analysis
    public var fix: Analysis.Fix
    public var id: UUID { fix.id }

    public init(analysis: Analysis, fix: Analysis.Fix) {
        self.analysis = analysis
        self.fix = fix
    }
}

extension Array where Element == Analysis {
    /// Open fixes come only from the newest list of each AI, so that an old list doesn't
    /// compete with it. What you fixed or dismissed stays, whichever list it's from.
    public func advice(_ status: IssueState.Status) -> [Advice] {
        let sorted = sorted { $0.date > $1.date }
        var newest: [Analysis.Source: Analysis.ID] = [:]
        for analysis in sorted where !analysis.fixes.isEmpty && newest[analysis.source] == nil { newest[analysis.source] = analysis.id }
        let all = sorted.flatMap { analysis in analysis.fixes.map { Advice(analysis: analysis, fix: $0) } }
        switch status {
        case .open: return all.filter { $0.fix.state == .open && newest[$0.analysis.source] == $0.analysis.id }
        case .dismissed: return all.filter { $0.fix.state == .dismissed }
        case .fixed: return all.filter { $0.fix.fixedAt != nil }.sorted { $0.fix.fixedAt! > $1.fix.fixedAt! }
        }
    }
}

extension Analysis.Fix {
    public var fixedAt: Date? { if case .fixed(let date, _, _) = state { date } else { nil } }
}

extension SavedPackage {
    /// The app's own suggestions that a fix refers to.
    public func issues(citedBy fix: AgentReply.Fix) -> [Issue.ID] { fix.evidence.filter { $0.hasPrefix("finding-") }.compactMap { draft.ids[$0] } }
}

extension Array where Element == Issue {
    /// Marks the ones that are still open, and says which.
    @discardableResult
    public mutating func markFixed(_ ids: [Issue.ID], note: String, date: Date, tests: Set<String> = []) -> [Issue.ID] {
        indices.filter { ids.contains(self[$0].id) && self[$0].state(tests: tests)?.status == .open }.map { index in
            self[index].fixes.append(.init(date: date, note: note.trimmingCharacters(in: .whitespacesAndNewlines)))
            return self[index].id
        }
    }

    /// Takes back what was marked at that time, but not something you fixed later.
    public mutating func takeBack(_ ids: [Issue.ID], date: Date) {
        for index in indices where ids.contains(self[index].id) && self[index].fixes.last?.date == date { self[index].fixes.removeLast() }
    }
}
