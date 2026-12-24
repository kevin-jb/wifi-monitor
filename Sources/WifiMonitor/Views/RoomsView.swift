import Charts
import SwiftUI
import WifiCore

struct RoomsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("speedTest") private var speedTest = true
    @ViewState private var newRoom = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        TextField("Room name", text: $newRoom).textFieldStyle(.roundedBorder).frame(maxWidth: 240).onSubmit(add)
                        Button("Add Room", action: add).disabled(newRoom.trimmingCharacters(in: .whitespaces).isEmpty)
                        Spacer()
                        Toggle("Include speed test", isOn: $speedTest)
                            .help("Adds about 20 seconds and can use several hundred megabytes per room.")
                    }
                    if model.saved.rooms.isEmpty {
                        ContentUnavailableView("Add your first room", systemImage: "house",
                                               description: Text("Then take your Mac there, put it where you normally use it, and press Measure."))
                            .frame(minHeight: 300)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 16, alignment: .top)], spacing: 16) {
                        ForEach(model.saved.rooms) { room in
                            RoomCard(room: room, summary: model.summaries.first { $0.id == room.id }, speedTest: speedTest)
                        }
                    }
                }
                .padding(20)
            }
            .navigationDestination(for: Room.self) { RoomDetail(roomID: $0.id) }
        }
    }

    private func add() {
        model.addRoom(newRoom)
        newRoom = ""
    }
}

private struct RoomCard: View {
    @Environment(AppModel.self) private var model
    var room: Room
    var summary: RoomSummary?
    var speedTest: Bool

    var body: some View {
        Card {
            HStack {
                Text(room.name).font(.headline).lineLimit(1)
                Spacer()
                if let summary { ScoreLabel(summary: summary) }
            }
            if let summary {
                let m = summary.measurement
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    Stat(title: "Signal", value: "\(summary.rssi) dBm", help: MeasureHelp.signal, grade: .signal(summary.rssi))
                    Stat(title: "Download", value: format(m.speed?.downMbps, "Mbps"), help: MeasureHelp.download)
                    Stat(title: "Router delay", value: format(m.gatewayPing?.medianMs, "ms"), help: MeasureHelp.routerDelay)
                    Stat(title: "Lost packets", value: format(m.gatewayPing?.lossPercent, "%"), help: MeasureHelp.routerLoss)
                }
                // The card only has room for problems. The details also say when it's fine.
                if let roaming = RoomRoaming(room: summary, directory: model.directory), roaming != .fine { RoamingNotice(roaming: roaming) }
            } else {
                Text("Not measured yet").foregroundStyle(.secondary)
            }
            if let measuring = model.measuring, measuring.room.id == room.id {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(measuring.stage.rawValue + "…").font(.callout).lineLimit(1)
                    Spacer()
                    Button("Cancel") { model.cancelMeasuring() }
                }
            } else {
                HStack {
                    Button("Measure") { model.measure(room, speedTest: speedTest) }.disabled(model.isBusy || model.isDemo)
                    Spacer()
                    if let summary {
                        Text(summary.measurement.date, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                    }
                    NavigationLink("Details", value: room)
                }
            }
        }
    }
}

struct ScoreLabel: View {
    var summary: RoomSummary

    var body: some View {
        HStack(spacing: 4) {
            Label { Text("\(summary.score) \(summary.grade.rawValue)").monospacedDigit() } icon: {
                Image(systemName: summary.grade.symbol).foregroundStyle(summary.grade.color)
            }
            InfoButton(help: MeasureHelp.score)
        }
    }
}

private struct RoomDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var roomID: UUID
    @ViewState private var name = ""
    @ViewState private var renaming = false
    @ViewState private var deleting = false

    private var room: Room? { model.saved.rooms.first { $0.id == roomID } }

    var body: some View {
        if let room {
            let summary = model.summaries.first { $0.id == roomID }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(room.name).font(.title2.weight(.semibold))
                        if let summary { ScoreLabel(summary: summary) }
                        Spacer()
                        Button("Rename…") { name = room.name; renaming = true }
                        Button("Delete…", role: .destructive) { deleting = true }
                    }
                    if let summary {
                        latest(summary)
                        accessPoints(summary)
                        history(model.measurements(of: room))
                        heard(summary)
                    } else {
                        ContentUnavailableView("Not measured yet", systemImage: "wifi", description: Text("Go back and press Measure while you're in this room."))
                    }
                }
                .padding(20)
            }
            .alert("Rename room", isPresented: $renaming) {
                TextField("Room name", text: $name)
                Button("Rename") { model.rename(room, to: name) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete \(room.name) and all its measurements?", isPresented: $deleting) {
                Button("Delete", role: .destructive) { model.delete(room); dismiss() }
            }
        }
    }

    private func latest(_ summary: RoomSummary) -> some View {
        let m = summary.measurement
        return Card {
            Text("Latest, \(m.date.formatted(date: .abbreviated, time: .shortened))").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))], alignment: .leading, spacing: 14) {
                Stat(title: "Signal", value: "\(summary.rssi) dBm", help: MeasureHelp.signal, grade: .signal(summary.rssi))
                Stat(title: "Margin over noise", value: summary.snr.map { "\($0) dB" } ?? "–", help: MeasureHelp.noiseMargin)
                Stat(title: "Access point", value: model.directory.label(summary.link.bssid), help: MeasureHelp.accessPoint)
                Stat(title: "Band", value: summary.link.band?.rawValue ?? "–", help: MeasureHelp.band)
                Stat(title: "Channel", value: summary.link.channel.map(String.init) ?? "–", help: MeasureHelp.channel)
                Stat(title: "Link speed", value: format(summary.txRateMbps, "Mbps"), help: MeasureHelp.linkSpeed)
                Stat(title: "Router delay", value: format(m.gatewayPing?.medianMs, "ms"), help: MeasureHelp.routerDelay)
                Stat(title: "Router jitter", value: format(m.gatewayPing?.jitterMs, "ms"), help: MeasureHelp.routerJitter)
                Stat(title: "Lost to router", value: format(m.gatewayPing?.lossPercent, "%"), help: MeasureHelp.routerLoss)
                Stat(title: "Lost to internet", value: format(m.internetPing?.lossPercent, "%"), help: MeasureHelp.internetLoss)
                Stat(title: "Download", value: format(m.speed?.downMbps, "Mbps"), help: MeasureHelp.download)
                Stat(title: "Upload", value: format(m.speed?.upMbps, "Mbps"), help: MeasureHelp.upload)
            }
            if m.otherRouteActive {
                Notice(text: "Ethernet or a VPN was active, so the speed result isn't used for suggestions.", symbol: "exclamationmark.triangle")
            }
            ForEach(m.problems, id: \.self) { Notice(text: $0, symbol: "exclamationmark.triangle") }
        }
    }

    @ViewBuilder private func accessPoints(_ summary: RoomSummary) -> some View {
        if !summary.measurement.heard.isEmpty {
            Card {
                InfoTitle("Your access points here", help: MeasureHelp.accessPointScan).font(.headline)
                if let roaming = RoomRoaming(room: summary, directory: model.directory) { RoamingNotice(roaming: roaming) }
                AccessPointList(scan: AccessPointScan(date: summary.measurement.date, heard: summary.measurement.heard, link: summary.link))
            }
        }
    }

    @ViewBuilder private func history(_ all: [RoomMeasurement]) -> some View {
        if all.count > 1 {
            Card {
                Text("Every measurement").font(.headline)
                Table(all.reversed()) {
                    TableColumn("When") { Text($0.date, format: .dateTime.month().day().hour().minute()) }
                    TableColumn("Signal") { m in
                        let rssi = Stats.median(m.samples.map(\.rssi))
                        Text(rssi.map { "\($0) dBm" } ?? "–").foregroundStyle(rssi.map { Grade.signal($0).textColor } ?? .primary).help(MeasureHelp.signal)
                    }
                    TableColumn("Router delay") { Text(format($0.gatewayPing?.medianMs, "ms")).help(MeasureHelp.routerDelay) }
                    TableColumn("Lost") { Text(format($0.gatewayPing?.lossPercent, "%")).help(MeasureHelp.routerLoss) }
                    TableColumn("Down") { Text(format($0.speed?.downMbps, "Mbps")).help(MeasureHelp.download) }
                    TableColumn("Up") { Text(format($0.speed?.upMbps, "Mbps")).help(MeasureHelp.upload) }
                }
                .monospacedDigit()
                .frame(height: min(CGFloat(all.count) * 28 + 40, 260))
            }
        }
    }

    @ViewBuilder private func heard(_ summary: RoomSummary) -> some View {
        let networks = Array(summary.measurement.heard.prefix(15).enumerated())
        if !networks.isEmpty {
            Card {
                InfoTitle("Strongest networks heard here", help: MeasureHelp.heardNetworks).font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                    ForEach(networks, id: \.offset) { _, network in
                        GridRow {
                            Text(network.ssid ?? "Hidden network").fontWeight(network.ssid == summary.link.ssid ? .semibold : .regular)
                            Text(model.directory.name(network.bssid) ?? "").foregroundStyle(.secondary)
                            Text("\(network.rssi) dBm").monospacedDigit().foregroundStyle(Grade.signal(network.rssi).textColor)
                            Text("\(network.band.rawValue), channel \(network.channel)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
