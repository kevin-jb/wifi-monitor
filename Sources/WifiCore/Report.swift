import Foundation

public enum Report {
    /// A Markdown report to keep or share. Full BSSIDs, IP addresses and neighbours'
    /// network names are left out because they can reveal where someone lives.
    public static func markdown(rooms: [RoomSummary], findings: [Finding], directory: APDirectory, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        func text(_ value: Double?, _ unit: String) -> String { value.map { Diagnosis.number($0) + " " + unit } ?? "–" }
        // Room names are free text; a pipe would break the table.
        func cell(_ value: String) -> String { value.replacingOccurrences(of: "|", with: "\\|") }

        var lines = ["# Wi-Fi report", "", formatter.string(from: date), "", "## Rooms", "",
                     "| Room | Score | Signal | Access point | Band | Router delay | Loss | Down | Up |",
                     "|---|---|---|---|---|---|---|---|---|"]
        for room in rooms {
            let m = room.measurement
            lines.append("| " + [
                cell(room.room.name), "\(room.score) (\(room.grade.rawValue))", "\(room.rssi) dBm",
                cell(directory.name(room.link.bssid) ?? "–"), room.link.band?.rawValue ?? "–",
                text(m.gatewayPing?.medianMs, "ms"), text(m.gatewayPing?.lossPercent, "%"),
                text(m.speed?.downMbps, "Mbps"), text(m.speed?.upMbps, "Mbps"),
            ].joined(separator: " | ") + " |")
        }
        lines += ["", "## Suggestions", ""]
        if findings.isEmpty { lines.append("No problems found.") }
        for finding in findings {
            lines += ["### \(finding.title)", "", finding.evidence, ""]
            lines += finding.suggestions.map { "- \($0)" }
            lines.append("")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
