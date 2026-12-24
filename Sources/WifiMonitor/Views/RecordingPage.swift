import SwiftUI
import WifiCore

/// The walk test and the drop monitor. Both record the same readings at a different pace.
struct RecordingPage: View {
    @Environment(AppModel.self) private var model
    var kind: Recording.Kind
    @ViewState private var selection: UUID?
    @ViewState private var deleting = false

    private var active: Recording? { model.recording?.kind == kind ? model.recording : nil }
    private var past: [Recording] { model.recordings.filter { $0.kind == kind } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    Text(kind == .walk
                         ? "Press Start, then carry your open Mac from room to room. Click a room's name as you enter it and stay until the app says to move on, about 40 seconds."
                         : "Leave this running while you work, or overnight with the lid open. It notes every drop, every stretch when the connection was slow or patchy, and whether Wi-Fi or your internet service caused it.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if active != nil {
                        Button("Stop") { model.stopRecording(); selection = nil }.keyboardShortcut(.return)
                    } else {
                        Button("Start") { model.startRecording(kind) }.buttonStyle(.borderedProminent).disabled(model.isBusy || model.isDemo)
                    }
                }
                if kind == .walk { roomPicker }
                if let shown = active ?? past.first(where: { $0.id == selection }) ?? past.first {
                    if active == nil { chooser(shown) }
                    RecordingDetail(recording: shown)
                } else {
                    ContentUnavailableView(kind == .walk ? "No walks yet" : "Nothing recorded yet", systemImage: kind == .walk ? "figure.walk" : "waveform.path.ecg")
                        .frame(minHeight: 260)
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder private var roomPicker: some View {
        if model.saved.rooms.isEmpty {
            Notice(text: "Add your rooms on the Rooms page first, so that you can mark where you are.", symbol: "house")
        } else {
            Card {
                Text(active == nil ? "Where will you start?" : "Where are you now?").font(.headline)
                // Wraps, so that no room is hidden off to the side while you walk.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    ForEach(model.saved.rooms) { room in
                        Toggle(isOn: Binding(get: { model.walkRoom == room.id }, set: { model.walkRoom = $0 ? room.id : nil })) {
                            Text(room.name).lineLimit(1).frame(maxWidth: .infinity)
                        }
                        .toggleStyle(.button).controlSize(.large)
                    }
                }
                if let active { WalkStatus(recording: active) }
            }
            .disabled(model.isDemo)
        }
    }

    private func chooser(_ shown: Recording) -> some View {
        HStack {
            Picker("Recording", selection: Binding(get: { shown.id }, set: { selection = $0 })) {
                ForEach(past) { Text(($0.start ?? .now).formatted(date: .abbreviated, time: .shortened)).tag($0.id) }
            }
            .fixedSize()
            Button("Delete…", role: .destructive) { deleting = true }
                .confirmationDialog("Delete this recording?", isPresented: $deleting) {
                    Button("Delete", role: .destructive) { model.delete(shown) }
                }
            Toggle("Test", isOn: Binding(get: { model.isTest(shown.id.uuidString) }, set: { model.setTest(shown.id.uuidString, $0) }))
                .toggleStyle(.checkbox)
                .help("A test is ignored for suggestions, until you clear the mark.")
        }
    }
}

private struct RecordingDetail: View {
    @Environment(AppModel.self) private var model
    var recording: Recording

    var body: some View {
        let rooms = Dictionary(uniqueKeysWithValues: model.saved.rooms.map { ($0.id, $0.name) })
        let events = RecordingAnalysis.events(in: recording, directory: model.directory)
        let visits = RecordingAnalysis.visits(in: recording, events: events).filter { rooms[$0.roomID] != nil }
        let delays = recording.points.compactMap(\.gateway.ms)
        let weakest = recording.points.compactMap { $0.sample?.rssi }.min()
        let duration = Duration.seconds(recording.duration)
        Card {
            HStack {
                Stat(title: "Length", value: duration.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)), help: MeasureHelp.length)
                Stat(title: "Weakest signal", value: weakest.map { $0.dBm } ?? "–", help: MeasureHelp.weakestSignal, grade: weakest.map(Grade.signal))
                Stat(title: "Typical router delay", value: format(Stats.median(delays), "ms"), help: MeasureHelp.routerDelay)
                Stat(title: "Slowest 5% above", value: format(Stats.percentile(delays, 0.95), "ms"), help: MeasureHelp.slowestDelay)
            }
            InfoTitle("Signal", help: MeasureHelp.signalChart).font(.headline)
            SignalChart(points: recording.points, events: events, visits: visits.map { .init(room: rooms[$0.roomID] ?? "", start: $0.start, end: $0.end) }, directory: model.directory).frame(height: 260)
        }
        if !visits.isEmpty {
            Card {
                InfoTitle("Room by room", help: MeasureHelp.roomByRoom).font(.headline)
                ForEach(visits) { visit in
                    if visit.id != visits.first?.id { Divider() }
                    // The last visit of a running walk may still get its scan.
                    VisitRow(name: rooms[visit.roomID] ?? "", visit: visit, isOngoing: model.recording?.id == recording.id && visit.id == visits.last?.id)
                }
            }
        }
        Card {
            Text("What happened").font(.headline)
            if events.isEmpty { Text(recording.kind == .walk ? "No drops or switches." : "No drops or switches, and no slow or patchy stretches.").foregroundStyle(.secondary) }
            // The newest matter most, and a bad night can hold hundreds.
            ForEach(events.suffix(100).reversed()) { event in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: symbol(event)).foregroundStyle(isTrouble(event) ? Color.statusCritical : .secondary).frame(width: 20)
                    Text(event.start, format: .dateTime.hour().minute().second()).monospacedDigit().foregroundStyle(.secondary)
                    Text(describe(event)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if let room = model.saved.rooms.first(where: { $0.id == event.roomID }) { Text(room.name).foregroundStyle(.secondary) }
                }
            }
            if events.count > 100 { Notice(text: "Showing the latest 100 of \(events.count).") }
        }
    }

    private func isTrouble(_ event: RecordingEvent) -> Bool {
        if case .roam(let roam) = event.kind { return roam.wasLate || roam.lostProbes >= 2 }
        return true
    }

    private func symbol(_ event: RecordingEvent) -> String {
        switch event.kind {
        case .roam: "arrow.left.arrow.right"
        case .disconnected: "wifi.slash"
        case .routerUnreachable: "wifi.exclamationmark"
        case .internetDown: "globe"
        case .unexplainedOutage: "questionmark.circle"
        case .namesFailing: "text.magnifyingglass"
        case .degraded(let degraded): if case .slow = degraded.problem { "hourglass" } else { "waveform.path.ecg" }
        }
    }

    private func describe(_ event: RecordingEvent) -> String {
        let length = format(event.duration, "s")
        switch event.kind {
        case .disconnected: return "Wi-Fi disconnected for about \(length)"
        case .routerUnreachable: return "Router stopped answering for about \(length)" + (event.rssi.map { " at \($0.dBm)" } ?? "")
        case .internetDown: return "Internet down for about \(length) while Wi-Fi worked"
        case .unexplainedOutage: return "Connection lost for about \(length), cause unknown"
        case .namesFailing: return "Looking up website names failed for about \(length) while the internet worked"
        case .degraded(let degraded):
            let connection = degraded.side == .wifi ? "Wi-Fi" : degraded.side == .internet ? "internet" : "connection"
            let minutes = format((event.duration / 60).rounded(), "min"), cause = degraded.side == .unknown ? ", cause unknown" : ""
            switch degraded.problem {
            case .patchy(let loss): return "Patchy \(connection) for about \(minutes): \(format(loss, "%")) of replies lost\(cause)"
            case .slow(let delay): return "Slow \(connection) for about \(minutes): replies typically took \(format(delay, "ms"))" + (degraded.side == .internet ? " longer than from your router" : "") + cause
            }
        case .roam(let roam):
            guard roam.betweenAccessPoints else { return "Changed band on \(model.directory.label(roam.to)), \(roam.rssiBefore.signed) to \(roam.rssiAfter.dBm)" }
            return "Switched from \(model.directory.label(roam.from)) to \(model.directory.label(roam.to)), \(roam.rssiBefore.signed) to \(roam.rssiAfter.dBm)"
                + (roam.wasLate ? ", later than it should" : "") + (roam.lostProbes >= 2 ? ", with a short interruption" : "")
        }
    }
}

/// Tells you whether to stay in the room or move on.
private struct WalkStatus: View {
    @Environment(AppModel.self) private var model
    var recording: Recording

    var body: some View {
        let events = RecordingAnalysis.events(in: recording, directory: model.directory)
        VStack(alignment: .leading, spacing: 8) {
            switch model.walkScan {
            case nil: Label("Click the room you're in.", systemImage: "hand.point.up.left")
            case .waiting(let seconds): Label("Stay here. Scanning for access points in \(seconds) s.", systemImage: "timer")
            case .scanning: Label("Stay here. Scanning for access points…", systemImage: "dot.radiowaves.left.and.right")
            case .done: Label { Text("Scan done. Move on when you're ready.") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.statusGood) }
            case .failed: Label { Text("The scan didn't work. Move on, or come back later to try again.") } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.statusWarning) }
            }
            if model.walkScan != nil, let visit = RecordingAnalysis.visits(in: recording, events: events).last, visit.roomID == model.walkRoom {
                SwitchList(visit: visit)
            }
        }
        .monospacedDigit()
    }
}

private struct VisitRow: View {
    @Environment(AppModel.self) private var model
    var name: String
    var visit: RoomVisit
    var isOngoing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(name).font(.body.weight(.semibold))
                Text("\(format(visit.end.timeIntervalSince(visit.start).rounded(), "s"))").foregroundStyle(.secondary)
                Spacer()
                reading("Typical", visit.typical)
                reading("Weakest", visit.weakest)
            }
            SwitchList(visit: visit)
            if let scan = visit.scan {
                if let roaming = RoomRoaming(link: scan.link, heard: scan.heard, directory: model.directory) {
                    RoamingNotice(roaming: roaming)
                    DisclosureGroup("All your access points heard here") {
                        AccessPointList(scan: AccessPointScan(date: scan.date, heard: scan.heard, link: scan.link)).padding(.top, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.callout)
                } else {
                    Notice(text: "The scan couldn't tell whether this was the right access point.", symbol: "questionmark.circle")
                }
            } else if !isOngoing {
                Notice(text: "No scan. Stay about 40 seconds to check for a better access point.", symbol: "questionmark.circle")
            }
        }
        .monospacedDigit()
    }

    private func reading(_ title: String, _ rssi: Int?) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(rssi.map { $0.dBm } ?? "No Wi-Fi").foregroundStyle(rssi.map { Grade.signal($0).textColor } ?? .secondary)
        }
    }
}

/// When your Mac changed access point during a visit, if it did.
private struct SwitchList: View {
    @Environment(AppModel.self) private var model
    var visit: RoomVisit

    var body: some View {
        if visit.switches.isEmpty {
            if let bssid = visit.lastBSSID {
                Label("Stayed on \(model.directory.label(bssid))", systemImage: "wifi").font(.callout).foregroundStyle(.secondary)
            }
        } else {
            ForEach(Array(visit.switches.enumerated()), id: \.offset) { _, item in
                Label("Switched from \(model.directory.label(item.roam.from)) to \(model.directory.label(item.roam.to)) \(when(item.after)), \(item.roam.rssiBefore.signed) to \(item.roam.rssiAfter.dBm)",
                      systemImage: "arrow.left.arrow.right")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func when(_ seconds: TimeInterval) -> String {
        seconds < 1 ? "on entering" : "after \(Int(seconds.rounded())) s"
    }
}
