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
                        Text("Signal, last 3 minutes").font(.headline)
                        SignalChart(points: model.live, directory: model.directory).frame(height: 260)
                    }
                } else {
                    ContentUnavailableView("Not connected to Wi-Fi", systemImage: "wifi.slash",
                                           description: Text("Turn on Wi-Fi and join your network."))
                        .frame(minHeight: 300)
                }
            }
            .padding(20)
        }
    }

    private func reading(_ sample: WifiSample) -> some View {
        let grade = Grade.signal(sample.rssi)
        return Card {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(sample.rssi)").font(.system(size: 56, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                Text("dBm").font(.title3).foregroundStyle(.secondary)
                Label { Text("\(grade.rawValue) signal") } icon: { Image(systemName: grade.symbol).foregroundStyle(grade.color) }
                    .font(.title3)
                Spacer()
            }
            .accessibilityElement(children: .combine)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))], alignment: .leading, spacing: 14) {
                Stat(title: "Network", value: sample.ssid ?? "Hidden by macOS")
                Stat(title: "Access point", value: model.directory.label(sample.bssid))
                Stat(title: "Band", value: [sample.band?.rawValue, sample.phyMode].compactMap { $0 }.joined(separator: ", "))
                Stat(title: "Channel", value: sample.channel.map { "\($0)" + (sample.widthMHz.map { ", \($0) MHz wide" } ?? "") } ?? "–")
                Stat(title: "Link speed", value: format(sample.txRateMbps, "Mbps"), help: "The radio's current rate. Real transfers reach about half of it.")
                Stat(title: "Margin over noise", value: sample.snr.map { "\($0) dB" } ?? "–", help: "25 dB or more is comfortable.")
            }
        }
    }
}
