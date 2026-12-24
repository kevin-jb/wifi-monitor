import SwiftUI
import WifiCore

/// A problem that's still open, with what you can say about it.
struct OpenIssueCard: View {
    @Environment(AppModel.self) private var model
    var issue: IssueState
    var fix: () -> Void

    /// If the latest check doesn't count, the question is about an earlier one.
    private var canBeTest: Bool { issue.latest.kind != .unifi && !issue.goneAfterReconnect }

    var body: some View {
        IssueCard(issue: issue) {
            if issue.cameBack, let last = issue.fixes.last {
                Label {
                    Text("\(Text("Came back").fontWeight(.semibold)) after you marked it fixed on \(last.date.formatted(date: .abbreviated, time: .omitted)).\(last.note.isEmpty ? "" : " You had noted: “\(last.note)”")")
                } icon: {
                    Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(Color.statusWarning)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(issue.finding.evidence.withMinusSigns)
                Text("Seen in \(issue.seen) of \(issue.total) \(issue.total == 1 ? "check" : "checks"), last seen \(issue.lastSeen, format: .relative(presentation: .named))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if issue.goneAfterReconnect {
                Notice(text: "The latest check didn't see this, but your Mac had just joined Wi-Fi, so that check doesn't count."
                       + (issue.finding.topic == .sticky ? " Reconnecting helped, so the cause is slow roaming, not coverage." : ""))
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(issue.finding.suggestions.enumerated()), id: \.offset) { index, suggestion in
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(suggestion.withMinusSigns)
                    }
                }
            }
            if issue.needsAnswer {
                Divider()
                Text(issue.goneAfterReconnect ? "An earlier check didn't see it either. What happened?" : "Not seen in the latest check. What happened?")
                    .fontWeight(.medium)
                HStack {
                    Button("I Fixed It…", action: fix)
                    Button("Keep Tracking") { model.keepTracking(issue.id) }
                    if canBeTest {
                        Button("That Was a Test") { model.setTest(issue.latest.id, true) }.help(MeasureHelp.test)
                        InfoButton(help: MeasureHelp.test)
                    }
                    Button("Dismiss") { model.dismiss(issue.id) }
                }
            } else {
                HStack {
                    Button("I Fixed It…", action: fix)
                    Button("Dismiss") { model.dismiss(issue.id) }
                }
                .controlSize(.small)
            }
        }
    }
}

/// A problem you fixed, with every room before and after.
struct FixedIssueCard: View {
    @Environment(AppModel.self) private var model
    var issue: IssueState

    var body: some View {
        IssueCard(issue: issue) {
            if let fix = issue.fixes.last {
                VStack(alignment: .leading, spacing: 4) {
                    if !fix.note.isEmpty { Text(fix.note) }
                    Text("Marked fixed on \(fix.date.formatted(date: .abbreviated, time: .shortened))").font(.callout).foregroundStyle(.secondary)
                }
                comparison(around: fix.date)
            }
            Button("Not Fixed After All") { model.reopen(issue.id) }.controlSize(.small)
        }
    }

    @ViewBuilder private func comparison(around date: Date) -> some View {
        let rooms = model.saved.rooms
        let compared = RoomComparison.around(date, rooms: rooms, measurements: model.saved.measurements, tests: model.saved.tests)
        let real = model.saved.measurements.filter { !$0.samples.isEmpty && !model.isTest($0.id.uuidString) }
        // The same ones that `RoomComparison` leaves out.
        let usable = real.filter { $0.afterReconnect != true }
        let before = Set(usable.filter { $0.date < date }.map(\.roomID))
        if before.isEmpty {
            Notice(text: "There's nothing to compare with, because no room was measured before this fix.")
        } else {
            if !compared.isEmpty { ComparisonTable(rooms: compared) }
            let missing = rooms.filter { room in before.contains(room.id) && !compared.contains { $0.id == room.id } }
            if compared.isEmpty {
                Notice(text: "Measure your rooms again to see whether it helped.")
            } else if !missing.isEmpty {
                Notice(text: "Measure again to compare too: \(missing.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))).")
            }
            if missing.contains(where: { room in real.contains { $0.roomID == room.id && $0.date > date } }) {
                Notice(text: "Measurements made just after your Mac joined Wi-Fi aren't compared.")
            }
        }
    }
}

struct DismissedIssueCard: View {
    @Environment(AppModel.self) private var model
    var issue: IssueState

    var body: some View {
        IssueCard(issue: issue) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last seen \(issue.lastSeen, format: .relative(presentation: .named))").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Restore") { model.restore(issue.id) }
            }
        }
    }
}

private struct IssueCard<Content: View>: View {
    var issue: IssueState
    @ViewBuilder var content: Content

    var body: some View {
        Card {
            Text(issue.finding.title).font(.headline).accessibilityAddTraits(.isHeader)
            content
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        // Says which problem a button belongs to, since every card has the same ones.
        .accessibilityElement(children: .contain).accessibilityLabel(issue.finding.title)
    }
}

/// Each number before and after the change: one row per room, or a block per room if the
/// window is too narrow for that.
private struct ComparisonTable: View {
    var rooms: [RoomComparison]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            table
            VStack(alignment: .leading, spacing: 12) {
                ForEach(rooms) { room in
                    if room.id != rooms.first?.id { Divider() }
                    HStack(spacing: 12) {
                        Text(room.room.name).fontWeight(.medium)
                        verdict(room.verdict)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), alignment: .leading, spacing: 12) {
                        ForEach(Self.columns, id: \.title) { column in
                            Stat(title: column.title, value: column.value(room), help: column.help)
                        }
                    }
                }
            }
        }
    }

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text("Room")
                Text("Result")
                ForEach(Self.columns, id: \.title) { InfoTitle($0.title, help: $0.help) }
            }
            .font(.caption).foregroundStyle(.secondary)
            ForEach(rooms) { room in
                GridRow {
                    Text(room.room.name).fontWeight(.medium)
                    verdict(room.verdict)
                    ForEach(Self.columns, id: \.title) { column in
                        Text(column.value(room)).accessibilityLabel("\(column.title), \(column.value(room).replacingOccurrences(of: "→", with: "to"))")
                    }
                }
            }
        }
        .monospacedDigit().lineLimit(1)
    }

    private func verdict(_ verdict: RoomComparison.Verdict) -> some View {
        HStack(spacing: 4) {
            Image(systemName: verdict.symbol).foregroundStyle(verdict.color).accessibilityHidden(true)
            Text(verdict.label)
        }
    }

    private static let columns: [(title: String, help: String, value: (RoomComparison) -> String)] = [
        ("Score", MeasureHelp.comparedScore, { "\($0.before.score) → \($0.after.score)" }),
        ("Signal", MeasureHelp.signal, { "\($0.before.rssi.signed) → \($0.after.rssi.dBm)" }),
        ("Router delay", MeasureHelp.routerDelay, { change($0, "ms") { $0.gatewayPing?.medianMs } }),
        ("Lost", MeasureHelp.routerLoss, { change($0, "%") { $0.gatewayPing?.lossPercent } }),
        // Over Ethernet or a VPN the test doesn't describe Wi-Fi.
        ("Download", MeasureHelp.download, { change($0, "Mbps") { $0.otherRouteActive ? nil : $0.speed?.downMbps } }),
    ]

    private static func change(_ room: RoomComparison, _ unit: String, _ value: (RoomMeasurement) -> Double?) -> String {
        let before = format(value(room.before.measurement), unit), after = value(room.after.measurement)
        // The unit once is enough, if there's a number after the arrow to carry it.
        let short = after == nil ? before : before.replacingOccurrences(of: unit, with: "").trimmingCharacters(in: .whitespaces)
        return "\(short) → \(format(after, unit))"
    }
}

private extension RoomComparison.Verdict {
    var label: String {
        switch self { case .better: "Better"; case .same: "About the same"; case .worse: "Worse" }
    }
    var symbol: String {
        switch self { case .better: "arrow.up.circle.fill"; case .same: "equal.circle.fill"; case .worse: "arrow.down.circle.fill" }
    }
    var color: Color {
        switch self { case .better: .statusGood; case .same: .secondary; case .worse: .statusCritical }
    }
}

/// Asks what you changed. Keeps the text itself, so a new measurement can't wipe it.
struct FixSheet: View {
    @Environment(\.dismiss) private var dismiss
    var issue: IssueState
    var save: (String) -> Void
    @ViewState private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What did you change?").font(.headline)
                Text(issue.finding.title).foregroundStyle(.secondary)
            }
            TextField("What did you change?", text: $note, prompt: Text("Moved the access point, for example")).textFieldStyle(.roundedBorder)
            Text("You can leave this empty. Then measure the same rooms again to compare them with before.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(note); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20).frame(width: 420)
    }
}
