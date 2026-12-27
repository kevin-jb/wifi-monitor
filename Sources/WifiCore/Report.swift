import Foundation

public enum Report {
    static let problemLimit = 100

    /// A Markdown report to keep or share. Addresses, also parts of them, and neighbours'
    /// network names are left out because they can reveal where someone lives.
    public static func markdown(rooms: [RoomSummary], issues: [IssueState], recordings: [Recording], directory: APDirectory, date: Date = Date()) -> String {
        let minutes = formatter(.short)
        let names = ShareNames(directory: directory, addresses: ownAddresses(rooms: rooms, recordings: recordings),
                               text: issues.flatMap { [$0.finding.title, $0.finding.evidence] + $0.finding.suggestions })
        func line(_ text: String) -> String { oneLine(names.clean(text)) }
        var lines = ["# Wi-Fi report", "", minutes.string(from: date), ""]
        if !rooms.isEmpty { lines += table(rooms, names: names) + [""] }

        let open = issues.filter { $0.status == .open }, fixed = issues.filter { $0.status == .fixed }
        lines += ["## Open suggestions", ""]
        if open.isEmpty { lines += [issues.isEmpty ? "No problems found." : "No open suggestions.", ""] }
        for issue in open {
            lines += ["### \(line(issue.finding.title))", "", line(issue.finding.evidence), "",
                      "Seen in \(issue.seen) of \(Diagnosis.count(issue.total, "check", "checks")), last seen \(minutes.string(from: issue.lastSeen))."
                          + (issue.cameBack ? " Came back after a fix." : ""), ""]
            lines += issue.finding.suggestions.map { "- \(line($0))" } + [""]
        }
        if !fixed.isEmpty { lines += ["## Fixed", ""] }
        for issue in fixed {
            lines += ["### \(line(issue.finding.title))", ""]
            guard let fix = issue.fixes.last else { continue }
            let note = oneLine(names.cleanNote(fix.note))
            lines += ["Fixed \(minutes.string(from: fix.date))." + (note.isEmpty ? "" : " What was changed: \(note)"), ""]
        }

        let recorded = recordings.filter { !$0.points.isEmpty }
        if !recorded.isEmpty { lines += ["## Problems recorded", ""] }
        for recording in recorded { lines += problems(in: recording, directory: directory, names: names) + [""] }
        return lines.dropLast().joined(separator: "\n") + "\n"
    }

    private static func table(_ rooms: [RoomSummary], names: ShareNames) -> [String] {
        func text(_ value: Double?, _ unit: String) -> String { value.map { Diagnosis.number($0) + " " + unit } ?? "–" }
        return ["## Rooms", "",
                "| Room | Score | Signal | Access point | Band | Router delay | Loss | Down | Up |",
                "|---|---|---|---|---|---|---|---|---|"] + rooms.map { room in
            let m = room.measurement
            return row([
                room.place.name, "\(room.score) (\(room.grade.rawValue))", "\(room.rssi) dBm",
                room.link.bssid.map(names.accessPoint) ?? "–", room.link.band?.rawValue ?? "–",
                text(m.gatewayPing?.medianMs, "ms"), text(m.gatewayPing?.lossPercent, "%"),
                text(m.speed?.downMbps, "Mbps"), text(m.speed?.upMbps, "Mbps"),
            ])
        }
    }

    // MARK: Recordings

    /// Exact times, so that they can be compared with a provider's or router's log.
    private static func problems(in recording: Recording, directory: APDirectory, names: ShareNames) -> [String] {
        let seconds = formatter(.medium)
        let found = RecordingAnalysis.events(in: recording, directory: directory).filter(isTrouble)
        var lines = ["### \(recording.kind == .walk ? "Walk Test" : "Drop Monitor"), \(seconds.string(from: recording.start ?? .distantPast))", "",
                     "Recorded for \(length(RecordingAnalysis.activeTime(of: recording))).", ""]
        guard !found.isEmpty else { return lines + ["No problems."] }
        if found.count > problemLimit { lines += ["The newest \(problemLimit) of \(found.count) problems.", ""] }
        lines += ["| Start | Length | Cause |", "|---|---|---|"]
        return lines + found.suffix(problemLimit).map { row([seconds.string(from: $0.start), length($0.duration), cause($0, names: names)]) }
    }

    /// Switching access points is normal unless it was late or interrupted traffic.
    private static func isTrouble(_ event: RecordingEvent) -> Bool {
        if case .roam(let roam) = event.kind { return roam.wasLate || roam.lostProbes >= 2 }
        return true
    }

    private static func cause(_ event: RecordingEvent, names: ShareNames) -> String {
        switch event.kind {
        case .disconnected: return "Wi-Fi disconnected"
        case .routerUnreachable: return "The router stopped answering" + (event.rssi.map { ", at \($0) dBm" } ?? "")
        case .internetDown: return "Internet down while Wi-Fi worked"
        case .unexplainedOutage: return "Connection lost, cause unknown"
        case .namesFailing: return "Looking up website names failed while the internet worked"
        case .degraded(let trouble):
            let place = switch trouble.side {
            case .wifi: "Wi-Fi"
            case .internet: "Internet"
            case .unknown: "Connection"
            }
            let what = switch trouble.problem {
            case .patchy(let loss): "patchy, \(Diagnosis.number(loss))% of replies lost"
            case .slow(let delay): "slow to respond, typically \(Diagnosis.number(delay)) ms\(trouble.side == .internet ? " longer than from the router" : "")"
            }
            return "\(place) \(what)" + (trouble.side == .unknown ? ", cause unknown" : "")
        case .roam(let roam):
            let from = names.accessPoint(roam.from), to = names.accessPoint(roam.to)
            let what = roam.betweenAccessPoints ? "Switched from \(from) to \(to)" : "Changed band on \(to)"
            return what + (roam.wasLate ? " later than it should" : "") + (roam.lostProbes >= 2 ? ", with a short interruption" : "")
                + ", \(roam.rssiBefore) to \(roam.rssiAfter) dBm"
        }
    }

    /// The addresses of your own access points in what the report covers.
    private static func ownAddresses(rooms: [RoomSummary], recordings: [Recording]) -> Set<String> {
        func own(_ link: WifiSample, _ heard: [HeardNetwork]) -> [String] {
            [link.bssid].compactMap { $0 } + heard.filter { $0.ssid != nil && $0.ssid == link.ssid }.compactMap(\.bssid)
        }
        return Set(rooms.flatMap { room in own(room.link, room.measurement.heard) + room.measurement.samples.compactMap(\.bssid) }
            + recordings.flatMap { recording in
                recording.points.compactMap { $0.sample?.bssid } + (recording.scans ?? []).flatMap { own($0.link, $0.heard) }
            })
    }

    // MARK: Wording

    private static func formatter(_ time: DateFormatter.Style) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = time
        return formatter
    }

    private static func length(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded())
        if whole < 60 { return Diagnosis.number(seconds) + " s" }
        return whole < 3600 ? "\(whole / 60) min \(whole % 60) s" : "\(whole / 3600) h \(whole % 3600 / 60) min"
    }

    /// Names and notes are free text, and a line break in one could start a heading or list.
    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " / ")
    }

    /// A pipe would start a new column.
    private static func row(_ cells: [String]) -> String {
        "| " + cells.map { oneLine($0).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
    }
}
