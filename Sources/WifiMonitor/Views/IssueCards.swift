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
        IssuePanel(title: issue.finding.title) {
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(issue.finding.evidence.withMinusSigns)
                    Text("Seen in \(issue.seen) of \(issue.total) \(issue.total == 1 ? "check" : "checks"), last seen \(issue.lastSeen, format: .relative(presentation: .named))")
                        .font(.label).foregroundStyle(.muted)
                    if issue.cameBack, let last = issue.fixes.last {
                        Label {
                            Text("\(Text("Came back").font(.strong)) after you marked it fixed on \(last.date.formatted(date: .abbreviated, time: .omitted)).\(last.note.isEmpty ? "" : " You had noted: “\(last.note)”")")
                        } icon: {
                            Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.person)
                        }
                    }
                    if issue.goneAfterReconnect {
                        Notice(text: "The latest check didn't see this, but your Mac had just joined Wi-Fi, so that check doesn't count."
                               + (issue.finding.topic == .sticky ? " Reconnecting helped, so the cause is slow roaming, not coverage." : ""))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(issue.finding.suggestions.enumerated()), id: \.offset) { index, suggestion in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).").foregroundStyle(.muted)
                            Text(suggestion.withMinusSigns)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .lineSpacing(3)
            .padding(16)
            Rule()
            VStack(alignment: .leading, spacing: 10) {
                if issue.needsAnswer {
                    Text(issue.goneAfterReconnect ? "An earlier check didn't see it either. What happened?" : "Not seen in the latest check. What happened?")
                        .font(.strong).foregroundStyle(.person)
                }
                HStack(spacing: 8) {
                    Button("I Fixed It…", action: fix)
                    if issue.needsAnswer {
                        Button("Keep Tracking") { model.keepTracking(issue.id) }
                        if canBeTest {
                            Button("That Was a Test") { model.setTest(issue.latest.id, true) }.help(MeasureHelp.test)
                            InfoButton(help: MeasureHelp.test)
                        }
                    }
                    Button("Dismiss") { model.dismiss(issue.id) }.buttonStyle(.consoleLink).padding(.leading, 8)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}

/// A problem you fixed, with every room before and after.
struct FixedIssueCard: View {
    @Environment(AnalysisModel.self) private var analysis
    var issue: IssueState

    var body: some View {
        IssuePanel(title: issue.finding.title) {
            if let fix = issue.fixes.last {
                FixNote(note: fix.note, date: fix.date)
                Rule()
                FixOutcome(date: fix.date, about: Set(issue.finding.spotIDs))
            }
            Button("Not Fixed After All") { analysis.reopen(issue) }.padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}

/// What you changed, and when.
struct FixNote: View {
    var note: String
    var date: Date

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            if !note.isEmpty { fact("What you changed") { Text(note).foregroundStyle(.person) }.frame(maxWidth: .infinity, alignment: .leading) }
            fact("Marked fixed on") { Stamp(date.formatted(date: .abbreviated, time: .shortened)) }
            if note.isEmpty { Spacer(minLength: 0) }
        }
        .padding(16)
    }

    private func fact(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.label).foregroundStyle(.muted)
            content()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Every room before and after a fix, and a button to measure what's missing.
struct FixOutcome: View {
    @Environment(AppModel.self) private var model
    @Environment(ScanModel.self) private var scan
    var date: Date
    /// The spots it should help. Empty if that isn't known.
    var about: Set<UUID>

    @ViewBuilder var body: some View {
        let rooms = model.saved.rooms
        let compared = RoomComparison.around(date, rooms: rooms, measurements: model.saved.measurements, tests: model.saved.tests)
        let real = model.saved.measurements.filter { !$0.samples.isEmpty && !model.isTest($0.id.uuidString) }
        let before = RoomComparison.before(date, in: model.saved)
        let missing = model.saved.places.filter { room in before[room.id] != nil && !compared.contains { $0.id == room.id } }
        // First the ones it's about, then the rest.
        let affected = HomeScan.recheck(about, after: date, in: model.saved).spots
        let next = missing.contains { affected.contains($0.id) } ? missing.filter { affected.contains($0.id) } : missing
        let tooSoon = missing.contains { room in real.contains { $0.spotID == room.id && $0.date > date } }
        if !compared.isEmpty {
            ComparisonTable(rooms: compared)
            Rule()
        }
        if compared.isEmpty || !missing.isEmpty {
            PanelRow {
                if before.isEmpty {
                    Notice(text: "There's nothing to compare with, because no room was measured before this fix.")
                } else {
                    let names = next.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
                    Notice(text: compared.isEmpty ? "Measure \(names) again to see whether it helped." : "Measure again to compare too: \(names).")
                    HStack(spacing: 12) {
                        Button("Measure Again") { Task { await scan.recheck(Set(next.map(\.id)), after: date) } }
                            .disabled(model.isBusy || model.isDemo || scan.current != nil || scan.isReadingUniFi)
                        if scan.isReadingUniFi { ReadingUniFi() } else if let current = scan.current { Text("Finish scan \(current.number) first.").foregroundStyle(.muted) }
                    }
                }
                if tooSoon { Notice(text: "Measurements made within 10 minutes after your Mac joined Wi-Fi aren't compared. Measure Again tells you when you can start.") }
            }
            Rule()
        }
    }
}

struct DismissedIssueCard: View {
    @Environment(AppModel.self) private var model
    var issue: IssueState

    var body: some View {
        IssuePanel(title: issue.finding.title) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last seen \(issue.lastSeen, format: .relative(presentation: .named))").foregroundStyle(.ink2)
                Spacer()
                Button("Restore") { model.restore(issue.id) }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}

struct IssuePanel<Content: View>: View {
    var title: String
    /// Who it's from, if not from the app.
    var source: String?
    @ViewBuilder var content: Content

    var body: some View {
        Panel {
            PanelHeader(title: title) { if let source { Text(source).font(.label).foregroundStyle(.instrument) } }
            content
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        // Says which problem a button belongs to, since every card has the same ones.
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

/// A diff of every room: the old number struck out, the new one below, and the row tinted
/// by the result. The numbers go below the room's name if the window is narrow.
private struct ComparisonTable: View {
    var rooms: [RoomComparison]
    @ViewState private var isWide = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if isWide { Text("Room").frame(width: 130, alignment: .leading) }
                ForEach(Self.columns, id: \.title) { InfoTitle($0.title, help: $0.help).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .font(.label).foregroundStyle(.muted).padding(.horizontal, 16).padding(.vertical, 10)
            ForEach(rooms) { room in
                Rule()
                let layout = isWide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(room.place.roomName).font(.strong)
                        if !room.place.spotName.isEmpty { Text(room.place.spotName).foregroundStyle(.ink2) }
                        HStack(spacing: 5) {
                            Image(systemName: room.verdict.symbol).foregroundStyle(room.verdict.color).accessibilityHidden(true)
                            Text(room.verdict.label)
                        }
                        .font(.label).foregroundStyle(.ink2)
                    }
                    .frame(width: 130, alignment: .leading)
                    HStack(spacing: 12) {
                        ForEach(Self.columns, id: \.title) { column in
                            let value = column.value(room)
                            VStack(alignment: .leading, spacing: 4) {
                                if value.before != value.after {
                                    Text(value.before).strikethrough(value.before != "–").foregroundStyle(.muted)
                                    Text(value.after).foregroundStyle(room.verdict.valueColor)
                                } else {
                                    Text(value.after).foregroundStyle(.ink2)
                                }
                            }
                            .font(.measured).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement().accessibilityLabel("\(column.title), \(value.before) to \(value.after)")
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12).background(room.verdict.tint)
            }
        }
        .lineLimit(1)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 640 } action: { isWide = $0 }
    }

    private typealias Change = (before: String, after: String)

    private static let columns: [(title: String, help: String, value: (RoomComparison) -> Change)] = [
        ("Score", MeasureHelp.comparedScore, { ("\($0.before.score)", "\($0.after.score)") }),
        ("Signal", MeasureHelp.signal, { ($0.before.rssi.dBm, $0.after.rssi.dBm) }),
        ("Router delay", MeasureHelp.routerDelay, { change($0, "ms") { $0.gatewayPing?.medianMs } }),
        ("Lost", MeasureHelp.routerLoss, { change($0, "%") { $0.gatewayPing?.lossPercent } }),
        // Over Ethernet or a VPN the test doesn't describe Wi-Fi.
        ("Download", MeasureHelp.download, { change($0, "Mbps") { $0.otherRouteActive ? nil : $0.speed?.downMbps } }),
    ]

    private static func change(_ room: RoomComparison, _ unit: String, _ value: (RoomMeasurement) -> Double?) -> Change {
        (format(value(room.before.measurement), unit), format(value(room.after.measurement), unit))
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
        switch self { case .better: .good; case .same: .muted; case .worse: .bad }
    }
    var valueColor: Color { self == .same ? .ink : color }
    var tint: Color {
        switch self { case .better: .goodSoft; case .same: .panel; case .worse: .badSoft }
    }
}

/// Asks what you changed. Keeps the text itself, so a new measurement can't wipe it.
struct FixSheet: View {
    @Environment(\.dismiss) private var dismiss
    var title: String
    /// Suggestions that are marked at the same time.
    var together: [String] = []
    var save: (String) -> Void
    @ViewState private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What did you change?").font(.heading)
                Text(title).foregroundStyle(.ink2)
            }
            TextField("What did you change?", text: $note, prompt: Text("Moved the access point, for example").foregroundStyle(.muted)).fieldWell()
            Text("You can leave this empty. Then measure the same rooms again to compare them with before.")
                .lineSpacing(3).foregroundStyle(.ink2)
            if !together.isEmpty { Notice(text: "This also marks as fixed: \(together.map { "“\($0)”" }.joined(separator: ", ")).") }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(note); dismiss() }.buttonStyle(.consolePrimary).keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20).frame(width: 440)
        // A sheet doesn't inherit these from the page.
        .font(.copy).foregroundStyle(.ink).buttonStyle(.console).background(.panel)
    }
}
