import SwiftUI
import WifiCore

/// Why devices stay on the wrong access point: your rooms, UniFi's settings and your other
/// devices side by side.
struct RoamingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let roaming = model.roaming
        PageBody {
            Text("Devices decide for themselves when to change access points. These settings make that easier. This app never changes one: you decide what to try.")
                .lineSpacing(4).foregroundStyle(.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520, alignment: .leading)
            if model.snapshot == nil {
                Notice(text: "Connect your console on the UniFi page to see your settings and other devices here.", symbol: "wifi.router", tint: .person)
            }
            changes(roaming)
            rooms(roaming.rooms)
            if model.snapshot != nil {
                settings(roaming.networks)
                devices(roaming)
            }
        }
    }

    private func changes(_ roaming: RoamingAnalysis) -> some View {
        Panel {
            PanelHeader(title: "What to change")
            if roaming.advice.isEmpty {
                PanelRow {
                    Text(roaming.rooms.isEmpty ? "Measure a few rooms first, so the app can see where your Mac holds on to the wrong access point."
                         : "Nothing stands out in what the app can see.").foregroundStyle(.ink2)
                }
            } else {
                PanelRow { Text("Start at the top and change one thing at a time. Then walk around and measure the same rooms again.").foregroundStyle(.ink2) }
                ForEach(Array(roaming.advice.enumerated()), id: \.element.id) { index, advice in
                    Rule()
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)").font(.measured).foregroundStyle(.muted).frame(width: 18, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: advice.severity.symbol).foregroundStyle(advice.severity.color).accessibilityLabel(advice.severity.label)
                                Text(advice.title).font(.strong)
                            }
                            Text(advice.reason.withMinusSigns).lineSpacing(3)
                            Text(advice.steps.withMinusSigns).lineSpacing(3).foregroundStyle(.ink2)
                        }
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 720, alignment: .leading)
                    }
                    .padding(16)
                }
            }
        }
    }

    private func rooms(_ rooms: [RoamingAnalysis.RoomRow]) -> some View {
        Panel {
            PanelHeader(title: "Your rooms", help: MeasureHelp.roamingRooms)
            PanelRow {
                if rooms.isEmpty {
                    Text("No room has been measured with a scan yet. Use Rooms or Walk Test.").foregroundStyle(.ink2)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow { Text("Room"); Text("Mac used"); Text("Signal"); Text("Much stronger"); Text("Wrong in").fixedSize(); Text("Last check").fixedSize() }.font(.label).foregroundStyle(.muted)
                        Rule()
                        ForEach(rooms) { row in
                            GridRow {
                                Text(row.room).font(.strong)
                                Text(row.accessPoint)
                                Text(row.signal.dBm).font(.measured).fixedSize().foregroundStyle(Grade.signal(row.signal).color)
                                if let better = row.better, let signal = row.betterSignal {
                                    Label { Text("\(better), \(signal.dBm)") } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.person) }
                                } else {
                                    Label { Text("No").foregroundStyle(.ink2) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.good) }
                                }
                                Text("\(row.wrongChecks) of \(row.checks)").font(.measured).fixedSize()
                                Stamp(row.date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_GB")))).fixedSize()
                            }
                        }
                    }
                }
            }
        }
    }

    private func settings(_ networks: [RoamingAnalysis.NetworkSettings]) -> some View {
        Panel {
            PanelHeader(title: "Your Wi-Fi settings")
            if networks.isEmpty {
                PanelRow { Text("UniFi didn't share your Wi-Fi settings. That may need a newer version of UniFi Network, or a key with more access.").foregroundStyle(.ink2) }
            }
            ForEach(networks) { network in
                if network.id != networks.first?.id { Rule() }
                PanelRow {
                    HStack(spacing: 8) {
                        Text(network.name).font(.strong)
                        if network.isForSmartHome { Text("For smart home devices").font(.label).foregroundStyle(.muted) }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                        ForEach(network.settings) { setting in
                            GridRow {
                                InfoTitle(setting.name, help: setting.meaning).foregroundStyle(.ink2)
                                Text(setting.value.withMinusSigns).font(.measured)
                                switch setting.verdict {
                                case .fine: Label { Text("OK").foregroundStyle(.ink2) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.good) }
                                case .consider: Label { Text("Worth considering") } icon: { Image(systemName: "lightbulb.fill").foregroundStyle(.person) }
                                case .unknown: Text("")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func devices(_ roaming: RoamingAnalysis) -> some View {
        Panel {
            PanelHeader(title: "Your devices", help: MeasureHelp.roamingDevices) {
                if let started = model.deviceHistory.started { Stamp("Watching since \(started.formatted(date: .omitted, time: .shortened))") }
            }
            PanelRow {
                if roaming.devices.isEmpty {
                    Text("UniFi reported no devices on Wi-Fi.").foregroundStyle(.ink2)
                } else {
                    if !roaming.knowsSignals {
                        Notice(text: "Your console doesn't share how strong each device's signal is, so the app can't tell which ones are stuck. A device that never moves, such as a TV, is fine.")
                    }
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Text("Device"); Text("Access point")
                            if roaming.knowsSignals { InfoTitle("Signal", help: MeasureHelp.deviceSignal) }
                            Text("There since").fixedSize(); Text("Switches").fixedSize()
                        }
                        .font(.label).foregroundStyle(.muted)
                        Rule()
                        ForEach(roaming.devices) { device in
                            GridRow {
                                HStack(spacing: 8) {
                                    if device.isStuck { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.person).accessibilityHidden(true) }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(device.name).font(.strong).lineLimit(1)
                                        if device.isStuck { Text("Stuck").font(.label).fixedSize().foregroundStyle(.person) }
                                    }
                                }
                                .frame(minWidth: 100, alignment: .leading)
                                Text(device.accessPoint).lineLimit(1)
                                if roaming.knowsSignals {
                                    Text(device.signal?.dBm ?? "–").font(.measured).fixedSize().foregroundStyle(device.signal.map { Grade.signal($0).color } ?? .muted)
                                }
                                Text(since(device.since)).font(.measured).fixedSize()
                                Text("\(device.switches)").font(.measured)
                            }
                        }
                    }
                }
            }
        }
    }

    /// A device that was there when watching began may have been there much longer.
    private func since(_ date: Date?) -> String {
        guard let date else { return "–" }
        return (date == model.deviceHistory.started ? "Before " : "") + date.formatted(date: .omitted, time: .shortened)
    }
}
