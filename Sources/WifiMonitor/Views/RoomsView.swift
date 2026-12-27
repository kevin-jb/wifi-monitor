import SwiftUI
import WifiCore

struct RoomsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("speedTest") private var speedTest = true
    @ViewState private var newRoom = ""
    @ViewState private var isWide = true

    var body: some View {
        NavigationStack {
            PageBody {
                HStack(spacing: 8) {
                    TextField("Room name", text: $newRoom, prompt: Text("Room name").foregroundStyle(.muted)).fieldWell().frame(maxWidth: 220).onSubmit(add)
                    Button("Add Room", action: add).disabled(newRoom.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                    Toggle("Include speed test", isOn: $speedTest)
                        .help("Adds about 20 seconds and can use several hundred megabytes per room.")
                }
                if model.saved.rooms.isEmpty {
                    EmptyNote("Add your first room", "Then take your Mac there, put it where you normally use it, and press Measure.")
                } else {
                    Panel {
                        RoomColumns(isWide: isWide) {
                            if isWide { Text("Room") }
                        } score: {
                            InfoTitle("Score", help: MeasureHelp.score)
                        } figures: {
                            InfoTitle("Signal", help: MeasureHelp.signal)
                            InfoTitle("Download", help: MeasureHelp.download)
                            InfoTitle("Router delay", help: MeasureHelp.routerDelay)
                            InfoTitle("Lost packets", help: MeasureHelp.routerLoss)
                        } actions: {
                            Color.clear.frame(height: 1)
                        }
                        .font(.label).foregroundStyle(.muted).padding(.vertical, 12)
                        ForEach(model.saved.places) { place in
                            Rule()
                            RoomRow(place: place, summary: model.summaries.first { $0.id == place.id }, speedTest: speedTest, isWide: isWide)
                        }
                    }
                    .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { isWide = $0 }
                }
            }
            .navigationDestination(for: Place.self) { RoomDetail(spotID: $0.id) }
        }
    }

    private func add() {
        model.addRoom(newRoom)
        newRoom = ""
    }
}

/// Keeps the rows and their titles in the same columns. In a narrow window the figures
/// move below the name.
private struct RoomColumns<Name: View, Score: View, Figures: View, Actions: View>: View {
    var isWide: Bool
    @ViewBuilder var name: Name
    @ViewBuilder var score: Score
    @ViewBuilder var figures: Figures
    @ViewBuilder var actions: Actions

    var body: some View {
        Group {
            if isWide {
                HStack(spacing: 12) {
                    name.frame(maxWidth: .infinity, alignment: .leading)
                    score.frame(width: 96, alignment: .leading)
                    Group { figures }.frame(width: 92, alignment: .leading)
                    actions.frame(width: 84)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) { name; Spacer(minLength: 0); actions.fixedSize(horizontal: true, vertical: false) }
                    HStack(spacing: 12) { Group { score; figures }.frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
        }
        .padding(.horizontal, 16)
    }
}

private struct RoomRow: View {
    @Environment(AppModel.self) private var model
    var place: Place
    var summary: RoomSummary?
    var speedTest: Bool
    var isWide: Bool

    private var stage: AppModel.Stage? { model.measuring?.place.id == place.id ? model.measuring?.stage : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoomColumns(isWide: isWide) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.name).font(.heading).tracking(-0.2).lineLimit(2)
                    Group {
                        if let summary {
                            Text(summary.measurement.date, format: .relative(presentation: .named))
                        } else {
                            Text(model.measurements(of: place).isEmpty ? "Not measured yet" : "Only measured as a test so far")
                        }
                    }
                    .font(.label).foregroundStyle(.muted).lineLimit(2)
                }
            } score: {
                if let summary {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(summary.score)").font(.score)
                        Image(systemName: summary.grade.symbol).foregroundStyle(summary.grade.color).accessibilityLabel(summary.grade.rawValue).help(summary.grade.rawValue)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Text("–").font(.score).foregroundStyle(.muted).accessibilityHidden(true)
                }
            } figures: {
                let m = summary?.measurement
                figure("Signal", summary?.rssi.dBm ?? "–", summary.map { .signal($0.rssi) })
                figure("Download", format(m?.speed?.downMbps, "Mbps"))
                figure("Router delay", format(m?.gatewayPing?.medianMs, "ms"))
                figure("Lost packets", format(m?.gatewayPing?.lossPercent, "%"))
            } actions: {
                let layout = isWide ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    if stage != nil {
                        Button { model.cancelMeasuring() } label: { Text("Cancel").frame(maxWidth: .infinity) }
                    } else {
                        Button { model.measure(place, speedTest: speedTest) } label: { Text("Measure").frame(maxWidth: .infinity) }
                            .disabled(model.isBusy || model.isDemo)
                    }
                    NavigationLink("Details", value: place).buttonStyle(.consoleLink)
                }
            }
            Group {
                if let stage {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(stage.rawValue + "…").foregroundStyle(.instrument) }
                } else if let summary, let roaming = RoomRoaming(room: summary, directory: model.directory), roaming != .fine {
                    // The row only has space for problems. The details also say when it's fine.
                    RoamingNotice(roaming: roaming)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 12)
    }

    private func figure(_ title: String, _ value: String, _ grade: Grade? = nil) -> some View {
        Text(value).font(.measured).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(grade?.color ?? .ink).accessibilityLabel("\(title), \(value)")
    }
}

private struct RoomDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var spotID: UUID
    @ViewState private var name = ""
    @ViewState private var renaming = false
    @ViewState private var deleting = false

    private var place: Place? { model.saved.places.first { $0.id == spotID } }
    private var room: Room? { model.saved.rooms.first { $0.id == place?.roomID } }

    var body: some View {
        if let room, let place {
            let summary = model.summaries.first { $0.id == spotID }
            let all = model.measurements(of: place)
            PageBody {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(place.name).pageTitle()
                    if let summary {
                        Text("\(summary.score)").font(.score).padding(.leading, 8)
                        Label { Text(summary.grade.rawValue) } icon: { Image(systemName: summary.grade.symbol).foregroundStyle(summary.grade.color) }
                        InfoButton(help: MeasureHelp.score)
                    }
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
                    EmptyNote("Not measured yet", "Go back and press Measure while you're in this room.")
                }
                history(all)
                if let summary { heard(summary) }
            }
            .toolbarBackground(.paper, for: .windowToolbar)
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
        return Panel {
            PanelHeader(title: "Latest") { Stamp(m.date.formatted(date: .abbreviated, time: .shortened)) }
            StatGrid(columns: 4, stats: [
                Stat(title: "Signal", value: summary.rssi.dBm, help: MeasureHelp.signal, grade: .signal(summary.rssi)),
                Stat(title: "Margin over noise", value: summary.snr.map { "\($0) dB" } ?? "–", help: MeasureHelp.noiseMargin),
                Stat(title: "Access point", value: model.directory.label(summary.link.bssid), help: MeasureHelp.accessPoint),
                Stat(title: "Band and channel", value: (summary.link.band?.rawValue ?? "–") + (summary.link.channel.map { ", \($0)" } ?? ""),
                     help: MeasureHelp.band + "\n\n" + MeasureHelp.channel),
                Stat(title: "Link speed", value: format(summary.txRateMbps, "Mbps"), help: MeasureHelp.linkSpeed),
                Stat(title: "Router delay", value: format(m.gatewayPing?.medianMs, "ms"), help: MeasureHelp.routerDelay),
                Stat(title: "Router jitter", value: format(m.gatewayPing?.jitterMs, "ms"), help: MeasureHelp.routerJitter),
                Stat(title: "Lost to router", value: format(m.gatewayPing?.lossPercent, "%"), help: MeasureHelp.routerLoss),
                Stat(title: "Lost to internet", value: format(m.internetPing?.lossPercent, "%"), help: MeasureHelp.internetLoss),
                Stat(title: "Name lookup", value: m.dns.map { $0.sent > 0 && $0.received == 0 } == true ? "Failed" : format(m.dns?.medianMs, "ms"), help: MeasureHelp.nameLookup),
                Stat(title: "Download", value: format(m.speed?.downMbps, "Mbps"), help: MeasureHelp.download),
                Stat(title: "Upload", value: format(m.speed?.upMbps, "Mbps"), help: MeasureHelp.upload),
            ])
            if m.otherRouteActive || m.afterReconnect == true || !m.problems.isEmpty {
                Rule()
                PanelRow {
                    if m.otherRouteActive {
                        Notice(text: "Ethernet or a VPN was active, so the speed result isn't used for suggestions.", symbol: "exclamationmark.triangle", tint: .person)
                    }
                    if m.afterReconnect == true {
                        Notice(text: "Measured just after your Mac joined Wi-Fi, so it can't show whether a roaming problem is gone.", symbol: Self.reconnectSymbol)
                    }
                    ForEach(m.problems, id: \.self) { Notice(text: $0, symbol: "exclamationmark.triangle", tint: .person) }
                }
            }
        }
    }

    @ViewBuilder private func accessPoints(_ summary: RoomSummary) -> some View {
        if !summary.measurement.heard.isEmpty {
            Panel {
                PanelHeader(title: "Your access points here", help: MeasureHelp.accessPointScan)
                PanelRow {
                    // Right after reconnecting, being on the right one says nothing about roaming.
                    if let roaming = RoomRoaming(room: summary, directory: model.directory), roaming != .fine || summary.measurement.afterReconnect != true {
                        RoamingNotice(roaming: roaming)
                    }
                    AccessPointList(scan: AccessPointScan(date: summary.measurement.date, heard: summary.measurement.heard, link: summary.link))
                }
            }
        }
    }

    private static let reconnectSymbol = "arrow.clockwise"

    private func isTest(_ measurement: RoomMeasurement) -> Bool { model.isTest(measurement.id.uuidString) }

    @ViewBuilder private func history(_ all: [RoomMeasurement]) -> some View {
        if !all.isEmpty {
            Panel {
                PanelHeader(title: "Every measurement", help: MeasureHelp.markTest)
                HistoryColumns {
                    Text("When")
                } test: {
                    Text("Test")
                } values: {
                    InfoTitle("Signal", help: MeasureHelp.signal)
                    InfoTitle("Router delay", help: MeasureHelp.routerDelay)
                    InfoTitle("Lost", help: MeasureHelp.routerLoss)
                    InfoTitle("Down", help: MeasureHelp.download)
                    InfoTitle("Up", help: MeasureHelp.upload)
                }
                .font(.label).foregroundStyle(.muted)
                Rule()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(all.reversed()) { m in
                            if m.id != all.last?.id { Rule() }
                            measurement(m)
                        }
                    }
                }
                .frame(height: min(CGFloat(all.count) * 37 - 1, 260))
                if all.contains(where: { $0.afterReconnect == true }) {
                    Rule()
                    PanelRow { Notice(text: "Your Mac had just joined Wi-Fi.", symbol: Self.reconnectSymbol) }
                }
            }
        }
    }

    private func measurement(_ m: RoomMeasurement) -> some View {
        let rssi = Stats.median(m.samples.map(\.rssi))
        return HistoryColumns {
            HStack(spacing: 6) {
                Stamp(m.date.formatted(.dateTime.month().day().hour().minute()))
                if m.afterReconnect == true {
                    Image(systemName: Self.reconnectSymbol).foregroundStyle(.muted)
                        .help("Your Mac had just joined Wi-Fi").accessibilityLabel("Your Mac had just joined Wi-Fi")
                }
            }
        } test: {
            Toggle(isOn: Binding(get: { isTest(m) }, set: { model.setTest(m.id.uuidString, $0) })) { Text("") }
                .help(MeasureHelp.markTest).accessibilityLabel("Test, \(m.date.formatted(date: .abbreviated, time: .shortened))")
        } values: {
            Text(rssi.map { $0.dBm } ?? "–").foregroundStyle(rssi.map { Grade.signal($0).color } ?? .ink).accessibilityLabel("Signal, \(rssi.map { $0.dBm } ?? "–")")
            value("Router delay", format(m.gatewayPing?.medianMs, "ms"))
            value("Lost", format(m.gatewayPing?.lossPercent, "%"))
            value("Down", format(m.speed?.downMbps, "Mbps"))
            value("Up", format(m.speed?.upMbps, "Mbps"))
        }
        .font(.measured)
        // Tests don't count, so they step back.
        .foregroundStyle(isTest(m) ? .muted : .ink)
    }

    private func value(_ title: String, _ text: String) -> some View { Text(text).accessibilityLabel("\(title), \(text)") }

    @ViewBuilder private func heard(_ summary: RoomSummary) -> some View {
        let networks = Array(summary.measurement.heard.prefix(15).enumerated())
        if !networks.isEmpty {
            Panel {
                PanelHeader(title: "Strongest networks heard here", help: MeasureHelp.heardNetworks)
                PanelRow {
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                        ForEach(networks, id: \.offset) { _, network in
                            GridRow {
                                Text(network.ssid ?? "Hidden network").font(network.ssid == summary.link.ssid ? .strong : .copy)
                                Text(model.directory.name(network.bssid) ?? "").foregroundStyle(.ink2)
                                Text(network.rssi.dBm).font(.measured).foregroundStyle(Grade.signal(network.rssi).color)
                                Text("\(network.band.rawValue), channel \(network.channel)").font(.measured).foregroundStyle(.ink2)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct HistoryColumns<When: View, Test: View, Values: View>: View {
    @ViewBuilder var when: When
    @ViewBuilder var test: Test
    @ViewBuilder var values: Values

    var body: some View {
        HStack(spacing: 12) {
            when.frame(width: 150, alignment: .leading)
            test.frame(width: 32, alignment: .leading)
            Group { values }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(height: 36).padding(.horizontal, 16)
    }
}
