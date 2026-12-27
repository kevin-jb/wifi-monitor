import Foundation

/// One reply of an AI, what the app could read from it, and what became of its fixes.
public struct Analysis: Codable, Equatable, Identifiable, Sendable {
    public enum Source: String, Codable, CaseIterable, Sendable {
        case claude, chatGPT, other

        public var name: String {
            switch self {
            case .claude: "Claude"
            case .chatGPT: "ChatGPT"
            case .other: "Another AI"
            }
        }
    }

    public struct Fix: Codable, Equatable, Identifiable, Sendable {
        public enum State: Codable, Equatable, Sendable { case open, dismissed
            /// `issues` are the suggestions that were marked together with it.
            case fixed(Date, note: String, issues: [Issue.ID])
        }

        public var id = UUID()
        public var advice: AgentReply.Fix
        public var state = State.open
    }

    public var id = UUID()
    public var date: Date
    public var source: Source
    /// The package it answers. Asked for if the reply doesn't say.
    public var package: Int?
    /// The whole reply.
    public var text: String
    public var summary = ""
    public var causes: [AgentReply.Cause] = []
    public var fixes: [Fix] = []
    public var tests: [AgentReply.TestRequest] = []
    /// Why it's only kept as a note, if it is.
    public var note: AgentReply.Unreadable?
    /// Whether an AI saved it and you haven't looked at it yet. Nil if you pasted it.
    public var isNew: Bool?

    public init(text: String, source: Source, date: Date = Date()) {
        self.date = date
        self.source = source
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch AgentReply.read(text) {
        case .success(let reply):
            package = reply.package
            summary = reply.summary
            causes = reply.causes
            fixes = reply.fixes.map { Fix(advice: $0) }
            tests = reply.tests
        case .failure(let reason): note = reason
        }
    }
}
