import SwiftUI
import WifiCore

/// The walk test and the drop monitor. Both record the same readings at a different pace.
struct RecordingPage: View {
    @Environment(AppModel.self) private var model
    var kind: Recording.Kind
    @ViewState private var selection: UUID?

    private var active: Recording? { model.recording?.kind == kind ? model.recording : nil }
    private var past: [Recording] { model.recordings.filter { $0.kind == kind } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    Text(kind == .walk
                         ? "Press Start, then walk slowly through the house with your Mac open. Tap a room's name as you enter it."
                         : "Leave this running while you work, or overnight with the lid open. It notes every drop and whether Wi-Fi or your internet service caused it.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if active != nil {
                        Button("Stop") { model.stopRecording(); selection = nil }.keyboardShortcut(.return)
                    } else {
                        Button("Start") { model.startRecording(kind) }.buttonStyle(.borderedProminent).disabled(model.isBusy || model.isDemo)
                    }
                }
                if active != nil, kind == .walk, !model.saved.rooms.isEmpty { roomPicker }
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

    private var roomPicker: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(model.saved.rooms) { room in
                    Toggle(room.name, isOn: Binding(get: { model.walkRoom == room.id }, set: { model.walkRoom = $0 ? room.id : nil }))
                        .toggleStyle(.button).controlSize(.large)
                }
            }
        }
    }

    private func chooser(_ shown: Recording) -> some View {
        HStack {
            Picker("Recording", selection: Binding(get: { shown.id }, set: { selection = $0 })) {
                ForEach(past) { Text(($0.start ?? .now).formatted(date: .abbreviated, time: .shortened)).tag($0.id) }
            }
            .fixedSize()
            Button("Delete", role: .destructive) { model.delete(shown) }
        }
    }
}

private struct RecordingDetail: View {
    @Environment(AppModel.self) private var model
    var recording: Recording

    var body: some View {
        let events = RecordingAnalysis.events(in: recording, directory: model.directory)
        let delays = recording.points.compactMap(\.gateway.ms)
        let weakest = recording.points.compactMap { $0.sample?.rssi }.min()
        let duration = Duration.seconds(recording.duration)
        Card {
            HStack {
                Stat(title: "Length", value: duration.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)), help: MeasureHelp.length)
                Stat(title: "Weakest signal", value: weakest.map { "\($0) dBm" } ?? "–", help: MeasureHelp.weakestSignal, grade: weakest.map(Grade.signal))
                Stat(title: "Typical router delay", value: format(Stats.median(delays), "ms"), help: MeasureHelp.routerDelay)
                Stat(title: "Slowest 5% above", value: format(Stats.percentile(delays, 0.95), "ms"), help: MeasureHelp.slowestDelay)
            }
            InfoTitle("Signal", help: MeasureHelp.signalChart).font(.headline)
            SignalChart(points: recording.points, events: events, directory: model.directory).frame(height: 260)
        }
        Card {
            Text("What happened").font(.headline)
            if events.isEmpty { Text("No drops or switches.").foregroundStyle(.secondary) }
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
        }
    }

    private func describe(_ event: RecordingEvent) -> String {
        let length = format(event.duration, "s")
        switch event.kind {
        case .disconnected: return "Wi-Fi disconnected for about \(length)"
        case .routerUnreachable: return "Router stopped answering for about \(length)" + (event.rssi.map { " at \($0) dBm" } ?? "")
        case .internetDown: return "Internet down for about \(length) while Wi-Fi worked"
        case .unexplainedOutage: return "Connection lost for about \(length), cause unknown"
        case .roam(let roam):
            guard roam.betweenAccessPoints else { return "Changed band on \(model.directory.label(roam.to)), \(roam.rssiBefore) to \(roam.rssiAfter) dBm" }
            return "Switched from \(model.directory.label(roam.from)) to \(model.directory.label(roam.to)), \(roam.rssiBefore) to \(roam.rssiAfter) dBm"
                + (roam.wasLate ? ", later than it should" : "") + (roam.lostProbes >= 2 ? ", with a short interruption" : "")
        }
    }
}
