import SwiftUI
import WifiCore

/// The guided scan while it has the page to itself: first the choices, then one step at a time.
struct ScanView: View {
    @Environment(ScanModel.self) private var scan

    var body: some View {
        if let current = scan.current { RunningScan(scan: current) } else { ScanSetup() }
    }
}

// MARK: Before

private struct ScanSetup: View {
    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis
    @Environment(ScanModel.self) private var scan
    @ViewState private var kind = HomeScan.Kind.full
    /// Nil until you change it.
    @ViewState private var chosenTests: Set<UUID>?
    @ViewState private var warnings: [HomeScan.Warning] = []

    private var speedTests: Set<UUID> { chosenTests ?? HomeScan.firstSpots(model.saved.rooms) }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Guided scan").pageTitle()
                Text("Carry your Mac from spot to spot, and the app says where to go next. You can pause, skip or repeat a step, and continue within a day.")
                    .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 560, alignment: .leading)
            }
            Spacer(minLength: 0)
            Button("Cancel") { scan.isOpen = false }.keyboardShortcut(.cancelAction).disabled(scan.isReadingUniFi)
        }
        Panel {
            PanelHeader(title: "How thorough?") { Segments(options: [(.quick, "Quick"), (.full, "Full")], selection: $kind) }
            PanelRow {
                Text(description).foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 720, alignment: .leading)
                if kind == .full { Notice(text: "Each speed test can use several hundred megabytes, which counts if your internet plan has a limit.", symbol: "arrow.down.circle", tint: .person) }
                if model.console != .off {
                    Notice(text: "When it starts, the scan also reads from UniFi: the settings of your Wi-Fi networks, and type, band and signal of your other devices. It keeps no passwords and no device names.",
                           symbol: "lock", tint: .instrument)
                }
            }
        }
        if analysis.profile.routerRoom == nil, model.saved.rooms.count > 1 {
            Panel {
                PanelHeader(title: "Which room is the router in?")
                PanelRow {
                    Text("The scan starts there, because the other rooms are compared with it. Skip this if you don't know.").foregroundStyle(.ink2)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                        ForEach(model.saved.rooms) { room in
                            Button { analysis.profile.routerRoom = room.id } label: { Text(room.name).frame(maxWidth: .infinity) }
                        }
                    }
                }
            }
        }
        if kind == .full {
            Panel {
                PanelHeader(title: "Where to test the speed")
                PanelRow {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), alignment: .leading)], alignment: .leading, spacing: 4) {
                        ForEach(model.saved.places) { place in
                            Toggle(isOn: Binding(get: { speedTests.contains(place.id) }, set: { isOn in
                                var tests = speedTests
                                if isOn { tests.insert(place.id) } else { tests.remove(place.id) }
                                chosenTests = tests
                            })) { Text(place.name).lineLimit(1) }
                        }
                    }
                }
            }
        }
        if !warnings.isEmpty {
            Panel {
                PanelHeader(title: "Before you start")
                PanelRow {
                    ForEach(warnings, id: \.self) { Notice(text: describe($0), symbol: "exclamationmark.triangle", tint: .person) }
                    Text("You can start anyway. The package will say so.").foregroundStyle(.ink2)
                }
            }
        }
        HStack(spacing: 12) {
            Button("Start Scan") { Task { await scan.start(kind, speedTests: speedTests) } }
                .buttonStyle(.consolePrimary).keyboardShortcut(.defaultAction).disabled(model.isBusy || model.isDemo || scan.isReadingUniFi || analysis.problem != nil)
            if scan.isReadingUniFi { ReadingUniFi() } else if model.isBusy { Text("Another test is still running.").foregroundStyle(.muted) }
        }
        // Plugging in Ethernet or turning off a VPN shows up while you're reading this.
        .task {
            while !Task.isCancelled {
                let found = scan.warnings()
                warnings = HomeScan.Warning.allCases.filter(found.contains)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var description: String {
        let spots = model.saved.places.count, isFull = kind == .full, hasWalk = isFull && spots > 1
        let tests = isFull ? model.saved.places.filter { speedTests.contains($0.id) }.count : 0
        let minutes = HomeScan.minutes(spots: spots, speedTests: tests, hasWalk: hasWalk)
        return (isFull ? "Measures signal, delay and nearby access points at every spot, tests the speed where you choose\(hasWalk ? ", and ends with a Walk Test" : "")."
                : "Measures signal, delay and nearby access points at every spot, without speed tests or a Walk Test.")
            + " About \(Diagnosis.count(minutes, "minute", "minutes")) of measuring, plus the way from spot to spot."
    }

    private func describe(_ warning: HomeScan.Warning) -> String {
        switch warning {
        case .otherRoute: "This Mac's traffic goes over Ethernet or a VPN. Unplug the cable or turn off the VPN, or the internet results may not describe Wi-Fi."
        case .noLocation: "macOS hides access point names until you allow Location for this app. Without them, the scan can't check roaming or channels."
        case .justJoined: "This Mac joined Wi-Fi in the last 10 minutes, so it has only just picked an access point. Wait a little, or a roaming problem may not show."
        case .joinTimeUnknown: "The app has only just opened, so it can't tell whether this Mac joined Wi-Fi recently. That can hide a roaming problem."
        }
    }
}

struct ReadingUniFi: View {
    var body: some View { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading UniFi…").foregroundStyle(.instrument) } }
}

// MARK: During

private struct RunningScan: View {
    @Environment(AppModel.self) private var model
    @Environment(ScanModel.self) private var guide
    var scan: HomeScan
    @ViewState private var finishing = false
    @ViewState private var deleting = false

    private var left: Int { scan.steps.filter { $0.state == .pending }.count }
    private var canResume: Bool { scan.canResume() }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Scan \(scan.number)").pageTitle()
                if scan.fix != nil { Text("Measures the spots again that your fix is about.").foregroundStyle(.ink2) }
                Text("\(scan.steps.count - left) of \(Diagnosis.count(scan.steps.count, "step", "steps"))").font(.measured).foregroundStyle(.instrument)
            }
            Spacer(minLength: 0)
            if guide.isReadingUniFi { ReadingUniFi() }
            Group {
                Button("Pause") { guide.isOpen = false }
                Button("Finish…") { finishing = true }.disabled(model.isDemo)
            }
            .disabled(model.isBusy || guide.isReadingUniFi)
        }
        .confirmationDialog("Finish scan \(scan.number)?", isPresented: $finishing) {
            Button("Finish") { Task { await guide.finish() } }
        } message: {
            Text((left == 0 ? "You can't change it after that." : "\(Diagnosis.count(left, "step is", "steps are")) left and will count as skipped. You can't change the scan after that.")
                 + (scan.fix == nil ? " Next, you see the package for an AI." : " Next, you see your rooms before and after the fix."))
        }
        if canResume {
            if let step = guide.step {
                StepPanel(step: step)
            } else {
                Notice(text: "That was the last step. Finish the scan, or go back to one that was skipped or failed.", symbol: "checkmark.circle.fill", tint: .good)
            }
        } else {
            Notice(text: "This scan started more than a day ago, so it can't be continued. Finish it to use what it has, or delete it.", symbol: "clock.badge.exclamationmark", tint: .person)
        }
        Panel {
            PanelHeader(title: "Steps")
            ForEach(Array(scan.steps.enumerated()), id: \.offset) { index, step in
                if index > 0 { Rule() }
                StepRow(step: step, isNow: canResume && step.task == guide.step?.task, canChoose: canResume)
            }
        }
        if scan.kind != .recheck { AttachRow(scan: scan) }
        Button("Delete Scan…") { deleting = true }.buttonStyle(.consoleLink).disabled(model.isBusy || guide.isReadingUniFi)
            .confirmationDialog("Delete scan \(scan.number)?", isPresented: $deleting) {
                Button("Delete", role: .destructive) { guide.delete(scan) }
            } message: { Text("What you've measured stays.") }
    }
}

/// What to do now.
private struct StepPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(ScanModel.self) private var scan
    var step: HomeScan.Step

    var body: some View {
        switch step.task {
        case .spot(let id, let speedTest):
            if let place = model.saved.places.first(where: { $0.id == id }) {
                TimelineView(.periodic(from: .now, by: 1)) { spot(place, speedTest: speedTest, waitEnds: scan.waitEnds(at: $0.date), now: $0.date) }
            }
        case .walk: walk
        }
    }

    private func spot(_ place: Place, speedTest: Bool, waitEnds: Date?, now: Date) -> some View {
        let stage = model.measuring?.place.id == place.id ? model.measuring?.stage : nil
        return Panel {
            PanelHeader(title: "Go to \(place.name)")
            PanelRow {
                Text("Put your Mac where you'd normally use it, then press Measure and leave it there for \(speedTest ? "about a minute" : "about 20 seconds").").foregroundStyle(.ink2)
                failure
                if stage == nil, let waitEnds {
                    let seconds = Int(waitEnds.timeIntervalSince(now).rounded(.up))
                    Notice(text: "Your Mac has just joined Wi-Fi, so a measurement couldn't be compared with the one before your fix. You can measure in \(seconds / 60):\(String(format: "%02d", seconds % 60)).",
                           symbol: "timer", tint: .instrument)
                }
                HStack(spacing: 12) {
                    if let stage {
                        ProgressView().controlSize(.small)
                        Text(stage.rawValue + "…").foregroundStyle(.instrument)
                        Button("Cancel") { model.cancelMeasuring() }.keyboardShortcut(.cancelAction)
                    } else {
                        Button("Measure") { scan.measure(step) }.buttonStyle(.consolePrimary).keyboardShortcut(.defaultAction).disabled(isBlocked || waitEnds != nil)
                        skip
                        busy
                    }
                }
            }
        }
    }

    @ViewBuilder private var walk: some View {
        Panel {
            PanelHeader(title: "Walk Test")
            PanelRow {
                Text("Press Start, then carry your open Mac from room to room. Click a room's name as you enter it and stay until the app says to move on, about 40 seconds.")
                    .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 640, alignment: .leading)
                failure
                HStack(spacing: 12) {
                    if scan.isWalking {
                        Button("Stop") { model.stopRecording() }.buttonStyle(.consolePrimary).keyboardShortcut(.defaultAction)
                        Text("Stop after the last room.").foregroundStyle(.ink2)
                    } else {
                        Button("Start") { scan.startWalk() }.buttonStyle(.consolePrimary).keyboardShortcut(.defaultAction).disabled(isBlocked)
                        skip
                        busy
                    }
                }
            }
        }
        RoomPicker()
    }

    private var isBlocked: Bool { model.isBusy || model.isDemo || scan.isReadingUniFi }
    private var skip: some View { Button("Skip") { scan.skip(step) }.disabled(isBlocked) }

    @ViewBuilder private var failure: some View {
        if case .failed(let why) = step.state { Notice(text: why, symbol: "exclamationmark.triangle", tint: .bad) }
    }

    @ViewBuilder private var busy: some View {
        if model.isBusy { Text("Another test is still running.").foregroundStyle(.muted) }
    }
}

private struct StepRow: View {
    @Environment(AppModel.self) private var model
    @Environment(ScanModel.self) private var scan
    var step: HomeScan.Step
    var isNow: Bool
    var canChoose: Bool

    private var name: String {
        guard case .spot(let id, _) = step.task else { return "Walk Test" }
        return model.saved.places.first { $0.id == id }?.name ?? "Deleted spot"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol.name).foregroundStyle(symbol.color).frame(width: 20).accessibilityHidden(true)
            Text(name).font(isNow ? .strong : .copy).lineLimit(1)
            Spacer(minLength: 0)
            Text(result).font(.label).foregroundStyle(.muted).lineLimit(1)
            if !isNow, step.state != .pending, canChoose {
                Button(isDone ? "Repeat" : "Go Back") { scan.chosen = step.task }.buttonStyle(.consoleLink)
                    .disabled(model.isBusy || scan.isReadingUniFi).accessibilityLabel(isDone ? "Repeat \(name)" : "Go back to \(name)")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var isDone: Bool { if case .done = step.state { true } else { false } }

    private var symbol: (name: String, color: Color) {
        if isNow { return ("arrow.right.circle.fill", .person) }
        return switch step.state {
        case .pending: ("circle", .muted)
        case .done: ("checkmark.circle.fill", .good)
        case .skipped: ("minus.circle", .muted)
        case .failed: ("exclamationmark.triangle.fill", .bad)
        }
    }

    private var result: String {
        switch step.state {
        case .pending: return isNow ? "Now" : "Not yet"
        case .skipped: return "Skipped"
        case .failed: return "Didn't work"
        case .done(let id):
            guard let m = model.saved.measurements.first(where: { $0.id == id }), let rssi = Stats.median(m.samples.map(\.rssi)) else { return "Done" }
            return rssi.dBm + (m.speed.map { ", \(format($0.downMbps, "Mbps")) down" } ?? "")
        }
    }
}

// MARK: The analysis page

/// Starts or continues a scan, and lists the finished ones.
struct ScanPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis
    @Environment(ScanModel.self) private var scan
    @ViewState private var deleting: HomeScan?

    var body: some View {
        Panel {
            PanelHeader(title: "Guided scan") {
                if let current = scan.current {
                    Button(current.canResume() ? "Continue Scan \(current.number)" : "Open Scan \(current.number)") { scan.isOpen = true }.buttonStyle(.consolePrimary)
                } else {
                    Button("New Scan…") { scan.isOpen = true }.buttonStyle(.consolePrimary).disabled(model.saved.rooms.isEmpty || analysis.problem != nil)
                }
            }
            PanelRow {
                Text("Measures your whole home in one go, so that all results describe the same day. The package made from it tells an AI more than measurements from different weeks.")
                    .foregroundStyle(.ink2).lineSpacing(4).frame(maxWidth: 720, alignment: .leading)
                if model.saved.rooms.isEmpty { Notice(text: "Add your rooms on the Rooms page first.", symbol: "house") }
            }
            ForEach(scan.finished) { item in
                Rule()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 16) {
                        Text("Scan \(item.number)" + (item.kind != .recheck ? "" : item.fix == nil ? ", for an AI" : ", after a fix")).font(.strong)
                        Stamp(item.started.formatted(date: .abbreviated, time: .shortened))
                        Text(done(item)).font(.label).foregroundStyle(.muted)
                        Spacer()
                        if item.kind != .recheck { Button("Review Package") { analysis.startReview(of: item) }.disabled(analysis.problem != nil).accessibilityLabel("Review a package from scan \(item.number)") }
                        Button("Delete…") { deleting = item }.accessibilityLabel("Delete scan \(item.number)")
                    }
                    if item.kind != .recheck { AttachRow(scan: item) }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .confirmationDialog("Delete scan \(deleting?.number ?? 0)?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { item in
            Button("Delete", role: .destructive) { scan.delete(item) }
        } message: { _ in Text("Its measurements, recordings and packages stay.") }
    }

    private func done(_ scan: HomeScan) -> String {
        let done = scan.steps.filter { if case .done = $0.state { true } else { false } }.count
        return "\(done) of \(Diagnosis.count(scan.steps.count, "step", "steps")) done"
    }
}

/// Drops need hours to show up, so their recording is made apart from the scan.
private struct AttachRow: View {
    @Environment(AppModel.self) private var model
    @Environment(AnalysisModel.self) private var analysis
    @Environment(ScanModel.self) private var scan
    var item: HomeScan

    init(scan: HomeScan) { item = scan }

    var body: some View {
        let recordings = scan.attachable
        let attached = model.recordings.first { $0.id == item.watch }
        if attached != nil || !recordings.isEmpty {
            HStack(spacing: 12) {
                Text("Drop Monitor recording").foregroundStyle(.ink2)
                Menu {
                    Picker("Drop Monitor recording", selection: Binding(get: { attached?.id }, set: { id in
                        if let recording = recordings.first(where: { $0.id == id }) { scan.attach(recording, to: item) }
                    })) {
                        ForEach(recordings) { Text(title($0)).tag(UUID?.some($0.id)) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                } label: {
                    HStack(spacing: 8) { Text(attached.map(title) ?? "Attach…"); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.muted) }
                }
                .menuStyle(.button).buttonStyle(.console).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Drop Monitor recording, \(attached.map(title) ?? "none attached")")
            }
        } else if analysis.profile.problems.contains(where: \.connectionDrops) {
            Notice(text: "You said the connection drops. Let Drop Monitor record for at least 30 minutes, then attach the recording here.", symbol: "waveform.path.ecg", tint: .person)
        }
    }

    private func title(_ recording: Recording) -> String {
        let length = Duration.seconds(recording.duration).formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2))
        return "\((recording.start ?? .now).formatted(date: .abbreviated, time: .shortened)), \(length)"
    }
}
