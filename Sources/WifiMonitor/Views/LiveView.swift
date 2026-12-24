import SwiftUI
import WifiCore

struct LiveView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let sample = model.live.last?.sample {
                    reading(sample)
                    Card {
                        InfoTitle("Signal, last 3 minutes", help: MeasureHelp.signalChart).font(.headline)
                        SignalChart(points: model.live, knownBSSIDs: model.liveBSSIDs, directory: model.directory).frame(height: 260)
                    }
                    accessPoints
                } else {
                    ContentUnavailableView("Not connected to Wi-Fi", systemImage: "wifi.slash",
                                           description: Text("Turn on Wi-Fi and join your network."))
                        .frame(minHeight: 300)
                }
            }
            .padding(20)
        }
    }

    private var accessPoints: some View {
        Card {
            HStack {
                InfoTitle("Your access points", help: MeasureHelp.accessPointScan).font(.headline)
                Spacer()
                if model.isScanning { ProgressView().controlSize(.small) }
                if let scan = model.accessPointScan {
                    Text("Scanned at \(scan.date.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary)
                }
                Button(model.isScanning ? "Scanning…" : model.accessPointScan == nil ? "Scan" : "Scan Again") { Task { await model.scanAccessPoints() } }
                    .disabled(model.isBusy || !(model.location.granted || model.isDemo))
            }
            if let scan = model.accessPointScan {
                AccessPointList(scan: scan)
            } else {
                Text("Scan to see how strongly your Mac hears each access point from here.").foregroundStyle(.secondary)
            }
        }
    }

    private func reading(_ sample: WifiSample) -> some View {
        let grade = Grade.signal(sample.rssi)
        return Card {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(sample.rssi.signed).font(.system(size: 56, weight: .medium)).monospacedDigit().contentTransition(.numericText())
                    .foregroundStyle(grade.textColor)
                Text("dBm").font(.title3).foregroundStyle(.secondary)
                Label { Text("\(grade.rawValue) signal") } icon: { Image(systemName: grade.symbol).foregroundStyle(grade.color) }
                    .font(.title3)
                InfoButton(help: MeasureHelp.signal)
                Spacer()
            }
            .accessibilityElement(children: .combine)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), alignment: .leading, spacing: 16) {
                Stat(title: "Network", value: sample.ssid ?? "Hidden by macOS", help: MeasureHelp.network)
                Stat(title: "Access point", value: model.directory.label(sample.bssid), help: MeasureHelp.accessPoint)
                Stat(title: "Band", value: [sample.band?.rawValue, sample.phyMode].compactMap { $0 }.joined(separator: ", "), help: MeasureHelp.band)
                Stat(title: "Channel", value: sample.channel.map { "\($0)" + (sample.widthMHz.map { ", \($0) MHz wide" } ?? "") } ?? "–", help: MeasureHelp.channel)
                Stat(title: "Link speed", value: format(sample.txRateMbps, "Mbps"), help: MeasureHelp.linkSpeed)
                Stat(title: "Margin over noise", value: sample.snr.map { "\($0) dB" } ?? "–", help: MeasureHelp.noiseMargin)
            }
        }
    }
}
