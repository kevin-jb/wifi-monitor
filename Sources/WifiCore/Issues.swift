import Foundation

/// One measurement, recording or UniFi reading that a finding rests on.
public struct CheckSource: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case measurement, recording, unifi }

    public var id: String
    public var kind: Kind
    public var date: Date
    /// The Mac had only just joined Wi-Fi, so it had freshly picked an access point.
    public var afterReconnect: Bool

    public init(id: String, kind: Kind, date: Date, afterReconnect: Bool = false) {
        self.id = id
        self.kind = kind
        self.date = date
        self.afterReconnect = afterReconnect
    }

    public init(_ measurement: RoomMeasurement) {
        self.init(id: measurement.id.uuidString, kind: .measurement, date: measurement.date, afterReconnect: measurement.afterReconnect == true)
    }

    /// `date` is when the recording started unless something more exact is known, so that
    /// one begun before a fix doesn't count against it.
    public init(_ recording: Recording, date: Date? = nil) {
        self.init(id: recording.id.uuidString, kind: .recording, date: date ?? recording.start ?? .distantPast)
    }

    public init(_ snapshot: UniFiSnapshot) {
        self.init(id: "unifi-\(Int(snapshot.date.timeIntervalSince1970))", kind: .unifi, date: snapshot.date)
    }
}

/// A finding that is kept, with every check that could have seen it, until you say what
/// became of it. What it amounts to now is worked out by `state(tests:)`.
public struct Issue: Codable, Equatable, Identifiable, Sendable {
    public struct Check: Codable, Equatable, Sendable {
        public var source: CheckSource
        /// Nil if the check didn't see the problem.
        public var finding: Finding?

        public init(source: CheckSource, finding: Finding?) {
            self.source = source
            self.finding = finding
        }
    }

    public struct Fix: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public var date: Date
        /// What you changed.
        public var note: String

        public init(id: UUID = UUID(), date: Date, note: String) {
            self.id = id
            self.date = date
            self.note = note
        }
    }

    /// The finding's id.
    public var id: String
    /// Oldest first.
    public var checks: [Check]
    /// Oldest first. A problem that came back can be fixed again.
    public var fixes: [Fix] = []
    public var dismissed: Date?
    /// When you last said that it's still real although a check didn't see it.
    public var keptOpen: Date?

    static let checkLimit = 50

    mutating func add(_ check: Check, tests: Set<String> = [], canChange: Bool = false) {
        if let index = checks.firstIndex(where: { $0.source.id == check.source.id }) {
            if canChange { checks[index].finding = check.finding }
            // Names of access points may be known by now.
            if check.finding != nil, checks[index].finding != nil { checks[index].finding = check.finding }
            return
        }
        // UniFi is read before every measurement, and those readings are nearly the same.
        if check.source.kind == .unifi, let last = checks.last, last.source.kind == .unifi,
           (last.finding == nil) == (check.finding == nil), check.source.date.timeIntervalSince(last.source.date) < 3600,
           !(fixes.last.map { last.source.date <= $0.date && $0.date < check.source.date } ?? false) {
            checks[checks.count - 1] = check
            return
        }
        let index = checks.lastIndex { $0.source.date <= check.source.date }.map { $0 + 1 } ?? 0
        checks.insert(check, at: index)
        // The last real sighting holds the text to show, so it's never dropped.
        while checks.count > Self.checkLimit {
            let lastSeen = checks.lastIndex { $0.finding != nil && !tests.contains($0.source.id) }
            checks.remove(at: lastSeen == 0 ? 1 : 0)
        }
    }

    /// Every room it was ever seen in.
    public var roomIDs: Set<UUID> { Set(checks.flatMap { $0.finding?.roomIDs ?? [] }) }

    /// Findings are kept as text, so a room's new name has to be written into them.
    public mutating func renameRoom(_ room: UUID, from old: String, to new: String) {
        let word = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: old) + "(?![\\p{L}\\p{N}])"
        for index in checks.indices {
            guard var finding = checks[index].finding, finding.roomIDs.contains(room) else { continue }
            if finding.title.hasPrefix(old + ": ") { finding.title = new + finding.title.dropFirst(old.count) }
            // Rooms are listed after the last "in". Elsewhere it could be an access point of that name.
            if finding.topic.combinesRooms || finding.topic.comparesRooms,
               let start = finding.evidence.range(of: " in ", options: .backwards)?.upperBound ?? finding.evidence.range(of: "In ", options: .anchored)?.upperBound {
                finding.evidence.replaceSubrange(start..., with: finding.evidence[start...].replacingOccurrences(
                    of: word, with: NSRegularExpression.escapedTemplate(for: new), options: .regularExpression))
            }
            checks[index].finding = finding
        }
    }
}

/// What an issue amounts to now.
public struct IssueState: Identifiable, Equatable, Sendable {
    public enum Status: Sendable { case open, fixed, dismissed }

    public var id: String
    public var status: Status
    /// As it was last seen.
    public var finding: Finding
    /// Checks that saw it, of all that could have. Tests and measurements made just after
    /// reconnecting that didn't see it are left out.
    public var seen: Int
    public var total: Int
    public var lastSeen: Date
    /// The most recent check, even one that doesn't count.
    public var latest: CheckSource
    /// The latest check didn't see it, and you haven't said why.
    public var needsAnswer: Bool
    /// It was seen again after you fixed it.
    public var cameBack: Bool
    /// The latest check didn't see it, but the Mac had just joined Wi-Fi.
    public var goneAfterReconnect: Bool
    public var fixes: [Issue.Fix]
}

extension Issue {
    /// `tests` holds the ids of checks to ignore. Nil if nothing else ever saw the problem.
    public func state(tests: Set<String>) -> IssueState? {
        let real = checks.filter { !tests.contains($0.source.id) }
        guard let lastSeen = real.last(where: { $0.finding != nil }), let finding = lastSeen.finding, let latest = real.last else { return nil }
        let hidesRoaming = finding.topic.dependsOnAccessPointChoice
        let counted = real.filter { $0.finding != nil || !($0.source.afterReconnect && hidesRoaming) }
        let isBack = fixes.last.map { fix in real.contains { $0.finding != nil && $0.source.date > fix.date } } ?? false
        let status: IssueState.Status = dismissed != nil ? .dismissed : !fixes.isEmpty && !isBack ? .fixed : .open
        return IssueState(
            id: id, status: status, finding: finding,
            seen: counted.filter { $0.finding != nil }.count, total: counted.count,
            lastSeen: lastSeen.source.date, latest: latest.source,
            needsAnswer: status == .open && counted.last?.finding == nil && (keptOpen ?? .distantPast) < lastSeen.source.date,
            cameBack: status == .open && isBack,
            goneAfterReconnect: latest.finding == nil && latest.source.afterReconnect && hidesRoaming,
            fixes: fixes)
    }
}

extension Array where Element == Issue {
    /// Adds what the latest checks saw or didn't see. Running it again changes nothing.
    public mutating func record(_ diagnosis: Diagnosis, tests: Set<String> = []) {
        let found = diagnosis.sightings()
        for finding in found {
            let index: Int
            if let known = firstIndex(where: { $0.id == finding.id }) { index = known } else {
                append(Issue(id: finding.id, checks: []))
                index = count - 1
            }
            for source in finding.sources { self[index].add(.init(source: source, finding: finding), tests: tests, canChange: finding.topic.comparesRooms) }
        }
        for index in indices {
            guard let first = self[index].checks.first?.source.date, let last = self[index].checks.last(where: { $0.finding != nil })?.finding else { continue }
            let canChange = last.topic.comparesRooms
            let current = found.filter { $0.id == self[index].id }
            // Another room's latest measurement still shows it.
            if last.topic.combinesRooms, !current.isEmpty { continue }
            let seenBy = Set(current.flatMap(\.sources))
            for source in diagnosis.sources(ableToSee: last) where (source.date > first || canChange && source.date == first) && !seenBy.contains(source) {
                self[index].add(.init(source: source, finding: nil), tests: tests, canChange: canChange)
            }
        }
    }

    /// Worst first, then most recently seen.
    public func states(tests: Set<String>) -> [IssueState] {
        compactMap { $0.state(tests: tests) }.sorted {
            ($1.finding.severity, $1.lastSeen, $0.id) < ($0.finding.severity, $0.lastSeen, $1.id)
        }
    }
}
