import Charts
import SwiftUI
import WifiCore

struct RoomsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("speedTest") private var speedTest = true
    @ViewState private var newRoom = ""
    @ViewState private var columns = 2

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
                    cards
                }
                // As many columns as fit cards at least 270 wide, 16 apart.
                .onGeometryChange(for: Int.self) { max(1, Int(($0.size.width + 16) / 286)) } action: { columns = $0 }
                .padding(20)
            }
            .navigationDestination(for: Room.self) { RoomDetail(roomID: $0.id) }
        }
    }

    /// A `Grid`, because a lazy one doesn't give cards in the same row the same height.
    private var cards: some View {
        let rooms = model.saved.rooms
        return Grid(horizontalSpacing: 16, verticalSpacing: 16) {
            ForEach(Array(stride(from: 0, to: rooms.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(rooms[start..<min(start + columns, rooms.count)]) { room in
                        RoomCard(room: room, summary: model.summaries.first { $0.id == room.id }, speedTest: speedTest)
                    }
                    // Keeps the cards of a short last row as narrow as the others.
                    ForEach(0..<max(0, start + columns - rooms.count), id: \.self) { _ in
                        Color.clear.gridCellUnsizedAxes(.vertical)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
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
        Card(fillsHeight: true) {
            HStack(alignment: .firstTextBaseline) {
                Text(room.name).font(.headline).lineLimit(1)
                Spacer()
                if let summary { ScoreLabel(summary: summary) }
            }
            if let summary {
                let m = summary.measurement
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    Stat(title: "Signal", value: summary.rssi.dBm, help: MeasureHelp.signal, grade: .signal(summary.rssi))
                    Stat(title: "Download", value: format(m.speed?.downMbps, "Mbps"), help: MeasureHelp.download)
                    Stat(title: "Router delay", value: format(m.gatewayPing?.medianMs, "ms"), help: MeasureHelp.routerDelay)
                    Stat(title: "Lost packets", value: format(m.gatewayPing?.lossPercent, "%"), help: MeasureHelp.routerLoss)
                }
                // The card only has room for problems. The details also say when it's fine.
                if let roaming = RoomRoaming(room: summary, directory: model.directory), roaming != .fine { RoamingNotice(roaming: roaming) }
            } else {
                Text(model.measurements(of: room).isEmpty ? "Not measured yet" : "Only measured as a test so far").foregroundStyle(.secondary)
            }
            Group {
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
            .frame(maxHeight: .infinity, alignment: .bottom) // Lines up the buttons of cards in the same row.
        }
    }
}

struct ScoreLabel: View {
    var summary: RoomSummary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(summary.score)").font(.system(size: 28, weight: .medium)).monospacedDigit()
            HStack(spacing: 4) {
                Image(systemName: summary.grade.symbol).foregroundStyle(summary.grade.color)
                Text(summary.grade.rawValue)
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
            let all = model.measurements(of: room)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(room.name).font(.title2.weight(.semibold))
                        if let summary { ScoreLabel(summary: summary).padding(.leading, 12) }
                        Spacer()
                        Button("Rename…") { name = room.name; renaming = true }
                        Button("Delete…", role: .destructive) { deleting = true }
                    }
                    if let summary {
                        latest(summary)
                        accessPoints(summary)
                    } else if all.contains(where: isTest) {
                        Notice(text: "Every measurement of this room is marked as a test, so there's no score. Measure again, or clear a mark below.")
                    } else {
                        ContentUnavailableView("Not measured yet", systemImage: "wifi", description: Text("Go back and press Measure while you're in this room."))
                    }
                    history(all)
                    if let summary { heard(summary) }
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
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), alignment: .leading, spacing: 16) {
                Stat(title: "Signal", value: summary.rssi.dBm, help: MeasureHelp.signal, grade: .signal(summary.rssi))
                Stat(title: "Margin over noise", value: summary.snr.map { "\($0) dB" } ?? "–", help: MeasureHelp.noiseMargin)
                Stat(title: "Access point", value: model.directory.label(summary.link.bssid), help: MeasureHelp.accessPoint)
                Stat(title: "Band and channel", value: (summary.link.band?.rawValue ?? "–") + (summary.link.channel.map { ", \($0)" } ?? ""),
                     help: MeasureHelp.band + "\n\n" + MeasureHelp.channel)
                Stat(title: "Link speed", value: format(summary.txRateMbps, "Mbps"), help: MeasureHelp.linkSpeed)
                Stat(title: "Router delay", value: format(m.gatewayPing?.medianMs, "ms"), help: MeasureHelp.routerDelay)
                Stat(title: "Router jitter", value: format(m.gatewayPing?.jitterMs, "ms"), help: MeasureHelp.routerJitter)
                Stat(title: "Lost to router", value: format(m.gatewayPing?.lossPercent, "%"), help: MeasureHelp.routerLoss)
                Stat(title: "Lost to internet", value: format(m.internetPing?.lossPercent, "%"), help: MeasureHelp.internetLoss)
                Stat(title: "Name lookup", value: m.dns.map { $0.sent > 0 && $0.received == 0 } == true ? "Failed" : format(m.dns?.medianMs, "ms"), help: MeasureHelp.nameLookup)
                Stat(title: "Download", value: format(m.speed?.downMbps, "Mbps"), help: MeasureHelp.download)
                Stat(title: "Upload", value: format(m.speed?.upMbps, "Mbps"), help: MeasureHelp.upload)
            }
            if m.otherRouteActive {
                Notice(text: "Ethernet or a VPN was active, so the speed result isn't used for suggestions.", symbol: "exclamationmark.triangle")
            }
            if m.afterReconnect == true {
                Notice(text: "Measured just after your Mac joined Wi-Fi, so it can't show whether a roaming problem is gone.", symbol: Self.reconnectSymbol)
            }
            ForEach(m.problems, id: \.self) { Notice(text: $0, symbol: "exclamationmark.triangle") }
        }
    }

    @ViewBuilder private func accessPoints(_ summary: RoomSummary) -> some View {
        if !summary.measurement.heard.isEmpty {
            Card {
                InfoTitle("Your access points here", help: MeasureHelp.accessPointScan).font(.headline)
                // Right after reconnecting, being on the right one says nothing about roaming.
                if let roaming = RoomRoaming(room: summary, directory: model.directory), roaming != .fine || summary.measurement.afterReconnect != true {
                    RoamingNotice(roaming: roaming)
                }
                AccessPointList(scan: AccessPointScan(date: summary.measurement.date, heard: summary.measurement.heard, link: summary.link))
            }
        }
    }

    private static let reconnectSymbol = "arrow.clockwise"

    private func isTest(_ measurement: RoomMeasurement) -> Bool { model.isTest(measurement.id.uuidString) }

    @ViewBuilder private func history(_ all: [RoomMeasurement]) -> some View {
        if !all.isEmpty {
            Card {
                InfoTitle("Every measurement", help: MeasureHelp.markTest).font(.headline)
                Table(all.reversed()) {
                    TableColumn("When") { m in
                        HStack(spacing: 4) {
                            Text(m.date, format: .dateTime.month().day().hour().minute())
                            if m.afterReconnect == true {
                                Image(systemName: Self.reconnectSymbol).font(.caption).foregroundStyle(.secondary)
                                    .help("Your Mac had just joined Wi-Fi").accessibilityLabel("Your Mac had just joined Wi-Fi")
                            }
                        }
                    }
                    .width(min: 130, ideal: 140)
                    // Second, because a narrow window hides the last columns.
                    TableColumn("Test") { m in
                        Toggle("Test", isOn: Binding(get: { isTest(m) }, set: { model.setTest(m.id.uuidString, $0) }))
                            .labelsHidden().toggleStyle(.checkbox).help(MeasureHelp.markTest)
                    }
                    .width(40)
                    TableColumn("Signal") { m in
                        let rssi = Stats.median(m.samples.map(\.rssi))
                        Text(rssi.map { $0.dBm } ?? "–").foregroundStyle(rssi.map { Grade.signal($0).textColor } ?? .primary).help(MeasureHelp.signal)
                    }
                    .width(min: 64, ideal: 80)
                    TableColumn("Router delay") { Text(format($0.gatewayPing?.medianMs, "ms")).help(MeasureHelp.routerDelay) }.width(min: 64, ideal: 80)
                    TableColumn("Lost") { Text(format($0.gatewayPing?.lossPercent, "%")).help(MeasureHelp.routerLoss) }.width(min: 40, ideal: 60)
                    TableColumn("Down") { Text(format($0.speed?.downMbps, "Mbps")).help(MeasureHelp.download) }.width(min: 64, ideal: 80)
                    TableColumn("Up") { Text(format($0.speed?.upMbps, "Mbps")).help(MeasureHelp.upload) }.width(min: 64, ideal: 80)
                }
                .monospacedDigit()
                .frame(height: min(CGFloat(all.count) * 28 + 40, 260))
                if all.contains(where: { $0.afterReconnect == true }) { Notice(text: "Your Mac had just joined Wi-Fi.", symbol: Self.reconnectSymbol) }
            }
        }
    }

    @ViewBuilder private func heard(_ summary: RoomSummary) -> some View {
        let networks = Array(summary.measurement.heard.prefix(15).enumerated())
        if !networks.isEmpty {
            Card {
                InfoTitle("Strongest networks heard here", help: MeasureHelp.heardNetworks).font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    ForEach(networks, id: \.offset) { _, network in
                        GridRow {
                            Text(network.ssid ?? "Hidden network").fontWeight(network.ssid == summary.link.ssid ? .semibold : .regular)
                            Text(model.directory.name(network.bssid) ?? "").foregroundStyle(.secondary)
                            Text(network.rssi.dBm).monospacedDigit().foregroundStyle(Grade.signal(network.rssi).textColor)
                            Text("\(network.band.rawValue), channel \(network.channel)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
