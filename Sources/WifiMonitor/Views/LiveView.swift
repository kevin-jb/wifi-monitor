import SwiftUI
import WifiCore

struct LiveView: View {
    @Environment(AppModel.self) private var model
    @ViewState private var isWide = true

    var body: some View {
        PageBody {
            if let sample = model.live.last?.sample {
                reading(sample)
                Panel {
                    PanelHeader(title: "Signal, last 3 minutes", help: MeasureHelp.signalChart)
                    SignalChart(points: model.live, knownBSSIDs: model.liveBSSIDs, directory: model.directory).frame(height: 280).padding(16)
                }
                accessPoints
            } else {
                EmptyNote("Not connected to Wi-Fi", "Turn on Wi-Fi and join your network.")
            }
        }
    }

    private var accessPoints: some View {
        Panel {
            PanelHeader(title: "Your access points", help: MeasureHelp.accessPointScan) {
                if model.isScanning { ProgressView().controlSize(.small) }
                if let scan = model.accessPointScan {
                    Text("Scanned at \(Text(scan.date.formatted(date: .omitted, time: .standard)).font(.measured).foregroundStyle(.instrument))").font(.label).foregroundStyle(.muted)
                }
                Button(model.isScanning ? "Scanning…" : model.accessPointScan == nil ? "Scan" : "Scan Again") { Task { await model.scanAccessPoints() } }
                    .disabled(model.isBusy || !(model.location.granted || model.isDemo))
            }
            PanelRow {
                if let scan = model.accessPointScan {
                    AccessPointList(scan: scan)
                } else {
                    Text("Scan to see how strongly your Mac hears each access point from here.").foregroundStyle(.ink2)
                }
            }
        }
    }

    private func reading(_ sample: WifiSample) -> some View {
        let grade = Grade.signal(sample.rssi)
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 1)) : AnyLayout(VStackLayout(spacing: 1))
        return Panel {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(sample.rssi.signed).font(.reading).tracking(-5).contentTransition(.numericText()).lineLimit(1).fixedSize()
                        Text("dBm").font(.measured).foregroundStyle(.muted)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: grade.symbol).foregroundStyle(grade.color)
                        Text("\(grade.rawValue) signal")
                        InfoButton(help: MeasureHelp.signal)
                    }
                    .font(.heading)
                }
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: isWide ? nil : .infinity, maxHeight: .infinity, alignment: .leading).background(.panel)
                StatGrid(columns: 2, stats: [
                    Stat(title: "Network", value: sample.ssid ?? "Hidden by macOS", help: MeasureHelp.network),
                    Stat(title: "Access point", value: model.directory.label(sample.bssid), help: MeasureHelp.accessPoint),
                    Stat(title: "Band", value: [sample.band?.rawValue, sample.phyMode].compactMap { $0 }.joined(separator: ", "), help: MeasureHelp.band),
                    Stat(title: "Channel", value: sample.channel.map { "\($0)" + (sample.widthMHz.map { ", \($0) MHz wide" } ?? "") } ?? "–", help: MeasureHelp.channel),
                    Stat(title: "Link speed", value: format(sample.txRateMbps, "Mbps"), help: MeasureHelp.linkSpeed),
                    Stat(title: "Margin over noise", value: sample.snr.map { "\($0) dB" } ?? "–", help: MeasureHelp.noiseMargin),
                ])
            }
            .background(.rule)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 620 } action: { isWide = $0 }
    }
}
