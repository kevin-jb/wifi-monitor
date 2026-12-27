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
        PageBody {
            HStack(alignment: .top, spacing: 40) {
                Text(kind == .walk
                     ? "Press Start, then carry your open Mac from room to room. Click a room's name as you enter it and stay until the app says to move on, about 40 seconds."
                     : "Leave this running while you work, or overnight with the lid open. It notes every drop, every stretch when the connection was slow or patchy, and whether Wi-Fi or your internet service caused it.")
                    .lineSpacing(4).foregroundStyle(.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520, alignment: .leading)
                Spacer(minLength: 0)
                if active != nil {
                    Button("Stop") { model.stopRecording(); selection = nil }.keyboardShortcut(.return)
                } else {
                    Button("Start") { model.startRecording(kind) }.buttonStyle(.consolePrimary).disabled(model.isBusy || model.isDemo)
                }
            }
            if kind == .walk { roomPicker }
            if let shown = active ?? past.first(where: { $0.id == selection }) ?? past.first {
                if active == nil { chooser(shown) }
                RecordingDetail(recording: shown)
            } else {
                EmptyNote(kind == .walk ? "No walks yet" : "Nothing recorded yet")
            }
        }
    }

    @ViewBuilder private var roomPicker: some View {
        if model.saved.rooms.isEmpty {
            Notice(text: "Add your rooms on the Rooms page first, so that you can mark where you are.", symbol: "house")
        } else {
            Panel {
                PanelHeader(title: active == nil ? "Where will you start?" : "Where are you now?")
                PanelRow {
                    let single = model.saved.rooms.filter { $0.spots.count == 1 }
                    if !single.isEmpty { spotButtons(single.flatMap(\.places)) }
                    ForEach(model.saved.rooms.filter { $0.spots.count > 1 }) { room in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(room.name).font(.label).foregroundStyle(.muted)
                            spotButtons(room.places)
                        }
                    }
                    if let active { WalkStatus(recording: active) }
                }
            }
            .disabled(model.isDemo)
        }
    }

    /// Wraps, so that no room is hidden off to the side while you walk.
    private func spotButtons(_ places: [Place]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
            ForEach(places) { place in
                let isHere = model.walkSpot == place.id
                Button { model.walkSpot = isHere ? nil : place.id } label: { Text(place.spotName.isEmpty ? place.name : place.spotName).frame(maxWidth: .infinity) }
                    .buttonStyle(ConsoleButtonStyle(isCurrent: isHere))
                    .accessibilityLabel(place.name).accessibilityAddTraits(isHere ? .isSelected : [])
            }
        }
    }

    private func chooser(_ shown: Recording) -> some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Recording", selection: Binding(get: { shown.id }, set: { selection = $0 })) {
                    ForEach(past) { Text(when($0)).tag($0.id) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 8) { Text(when(shown)); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.muted) }
            }
            .menuStyle(.button).buttonStyle(.console).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Recording, \(when(shown))")
            Button("Delete…", role: .destructive) { deleting = true }
                .confirmationDialog("Delete this recording?", isPresented: $deleting) {
                    Button("Delete", role: .destructive) { model.delete(shown) }
                }
            Toggle("Test", isOn: Binding(get: { model.isTest(shown.id.uuidString) }, set: { model.setTest(shown.id.uuidString, $0) }))
                .padding(.leading, 8)
                .help("A test is ignored for suggestions, until you clear the mark.")
        }
    }

    private func when(_ recording: Recording) -> String {
        (recording.start ?? .now).formatted(date: .abbreviated, time: .shortened)
    }
}

private struct RecordingDetail: View {
    @Environment(AppModel.self) private var model
    var recording: Recording

    var body: some View {
        let rooms = Dictionary(uniqueKeysWithValues: model.saved.places.map { ($0.id, $0.name) })
        let events = RecordingAnalysis.events(in: recording, directory: model.directory)
        let visits = RecordingAnalysis.visits(in: recording, events: events).filter { rooms[$0.spotID] != nil }
        let delays = recording.points.compactMap(\.gateway.ms)
        let weakest = recording.points.compactMap { $0.sample?.rssi }.min()
        let duration = Duration.seconds(recording.duration)
        Panel {
            StatGrid(columns: 4, stats: [
                Stat(title: "Length", value: duration.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)), help: MeasureHelp.length),
                Stat(title: "Weakest signal", value: weakest.map { $0.dBm } ?? "–", help: MeasureHelp.weakestSignal, grade: weakest.map(Grade.signal)),
                Stat(title: "Typical router delay", value: format(Stats.median(delays), "ms"), help: MeasureHelp.routerDelay),
                Stat(title: "Slowest 5% above", value: format(Stats.percentile(delays, 0.95), "ms"), help: MeasureHelp.slowestDelay),
            ])
            Rule()
            PanelHeader(title: "Signal", help: MeasureHelp.signalChart)
            SignalChart(points: recording.points, events: events, visits: visits.map { .init(room: rooms[$0.spotID] ?? "", start: $0.start, end: $0.end) }, directory: model.directory).frame(height: 280).padding(16)
        }
        if !visits.isEmpty {
            Panel {
                PanelHeader(title: "Room by room", help: MeasureHelp.roomByRoom)
                ForEach(visits) { visit in
                    if visit.id != visits.first?.id { Rule() }
                    // The last visit of a running walk may still get its scan.
                    PanelRow { VisitRow(name: rooms[visit.spotID] ?? "", visit: visit, isOngoing: model.recording?.id == recording.id && visit.id == visits.last?.id) }
                }
            }
        }
        Panel {
            PanelHeader(title: "What happened")
            PanelRow {
                if events.isEmpty { Text(recording.kind == .walk ? "No drops or switches." : "No drops or switches, and no slow or patchy stretches.").foregroundStyle(.ink2) }
                // The newest matter most, and a bad night can hold hundreds.
                let shown = Array(events.suffix(100).reversed())
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Stamp(event.start.formatted(.dateTime.hour().minute().second()))
                            Image(systemName: symbol(event)).foregroundStyle(isTrouble(event) ? .bad : .muted).font(.system(size: 12))
                                .frame(width: 24, height: 22).background(.panel)
                                .anchorPreference(key: SpineKey.self, value: .bounds) { $0 }
                            Text(describe(event)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if let place = model.saved.places.first(where: { $0.id == event.spotID }) { Text(place.name).foregroundStyle(.muted) }
                        }
                        .padding(.vertical, 6)
                    }
                }
                // One spine behind the symbols ties the entries into a trail.
                .backgroundPreferenceValue(SpineKey.self) { anchor in
                    GeometryReader { geometry in
                        if let anchor, shown.count > 1 { Rectangle().fill(.rule2).frame(width: 1).offset(x: geometry[anchor].midX) }
                    }
                }
                if events.count > 100 { Notice(text: "Showing the latest 100 of \(events.count).") }
            }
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

/// Where the symbols of the trail stand.
private struct SpineKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// Tells you whether to stay in the room or move on.
private struct WalkStatus: View {
    @Environment(AppModel.self) private var model
    var recording: Recording

    var body: some View {
        let events = RecordingAnalysis.events(in: recording, directory: model.directory)
        VStack(alignment: .leading, spacing: 8) {
            switch model.walkScan {
            case nil: Notice(text: "Click the room you're in.", symbol: "hand.point.up.left", tint: .person)
            case .waiting(let seconds): Notice(text: "Stay here. Scanning for access points in \(seconds) s.", symbol: "timer", tint: .instrument)
            case .scanning: Notice(text: "Stay here. Scanning for access points…", symbol: "dot.radiowaves.left.and.right", tint: .instrument)
            case .done: Notice(text: "Scan done. Move on when you're ready.", symbol: "checkmark.circle.fill", tint: .good)
            case .failed: Notice(text: "The scan didn't work. Move on, or come back later to try again.", symbol: "exclamationmark.triangle.fill", tint: .person)
            }
            if model.walkScan != nil, let visit = RecordingAnalysis.visits(in: recording, events: events).last, visit.spotID == model.walkSpot {
                SwitchList(visit: visit)
            }
        }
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
                Text(name).font(.strong)
                Text("\(format(visit.end.timeIntervalSince(visit.start).rounded(), "s"))").font(.measured).foregroundStyle(.muted)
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
                } else {
                    Notice(text: "The scan couldn't tell whether this was the right access point.", symbol: "questionmark.circle")
                }
            } else if !isOngoing {
                Notice(text: "No scan. Stay about 40 seconds to check for a better access point.", symbol: "questionmark.circle")
            }
        }
    }

    private func reading(_ title: String, _ rssi: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.label).foregroundStyle(.muted)
            Text(rssi.map { $0.dBm } ?? "No Wi-Fi").font(.measured).foregroundStyle(rssi.map { Grade.signal($0).color } ?? .muted)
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
                Notice(text: "Stayed on \(model.directory.label(bssid))", symbol: "wifi")
            }
        } else {
            ForEach(Array(visit.switches.enumerated()), id: \.offset) { _, item in
                Notice(text: "Switched from \(model.directory.label(item.roam.from)) to \(model.directory.label(item.roam.to)) \(when(item.after)), \(item.roam.rssiBefore.signed) to \(item.roam.rssiAfter.dBm)",
                       symbol: "arrow.left.arrow.right")
            }
        }
    }

    private func when(_ seconds: TimeInterval) -> String {
        seconds < 1 ? "on entering" : "after \(Int(seconds.rounded())) s"
    }
}
