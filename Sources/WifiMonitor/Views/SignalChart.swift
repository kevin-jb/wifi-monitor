import Charts
import SwiftUI
import WifiCore

/// Signal over time, coloured by access point, with a readout under the pointer.
struct SignalChart: View {
    private struct Dot: Identifiable {
        var id: Int
        var date: Date
        var rssi: Int
        var name: String
        var run: Int
    }

    private let dots: [Dot]
    private let names: [String]
    private let roams: [RecordingEvent]
    private let directory: APDirectory
    @State private var hovered: Date?

    init(points: [RecordingPoint], events: [RecordingEvent] = [], directory: APDirectory) {
        // Long recordings hold far more points than pixels. Keep the weakest reading
        // of each group so that dips stay visible.
        let step = max(1, points.count / 500)
        var dots: [Dot] = [], run = 0
        for start in stride(from: 0, to: points.count, by: step) {
            let group = points[start..<min(start + step, points.count)]
            guard let sample = group.compactMap(\.sample).min(by: { $0.rssi < $1.rssi }) else {
                run += 1 // Leave a gap where Wi-Fi was disconnected.
                continue
            }
            let name = directory.label(sample.bssid)
            if let last = dots.last, last.name != name { run += 1 }
            dots.append(Dot(id: start, date: sample.date, rssi: sample.rssi, name: name, run: run))
        }
        self.dots = dots
        names = dots.reduce(into: []) { if !$0.contains($1.name) { $0.append($1.name) } }
        roams = events.filter { if case .roam(let roam) = $0.kind { return roam.betweenAccessPoints } else { return false } }
        self.directory = directory
    }

    private func color(_ name: String) -> Color {
        let index = names.firstIndex(of: name) ?? 0
        return index < Color.series.count ? Color.series[index] : .secondary
    }

    private var selected: Dot? {
        hovered.flatMap { date in dots.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
    }

    var body: some View {
        if dots.isEmpty {
            ContentUnavailableView("No signal readings", systemImage: "wifi.slash")
        } else {
            chart
        }
    }

    private var chart: some View {
        Chart {
            ForEach(roams) { event in
                RuleMark(x: .value("Time", event.end)).foregroundStyle(.quaternary).lineStyle(.init(lineWidth: 1))
            }
            ForEach(dots) { dot in
                LineMark(x: .value("Time", dot.date), y: .value("Signal", dot.rssi), series: .value("Run", dot.run))
                    .foregroundStyle(by: .value("Access point", dot.name))
                    .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            RuleMark(y: .value("Weak", -70))
                .foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1.5, dash: [6, 4]))
                .annotation(position: .bottom, alignment: .leading) {
                    Text("Weak below -70 dBm").font(.caption2).foregroundStyle(.secondary)
                }
            if let selected {
                RuleMark(x: .value("Time", selected.date)).foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(selected.rssi) dBm").font(.callout.weight(.semibold)).monospacedDigit()
                            Text(selected.name).font(.caption)
                            Text(selected.date, format: .dateTime.hour().minute().second()).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
                PointMark(x: .value("Time", selected.date), y: .value("Signal", selected.rssi))
                    .foregroundStyle(by: .value("Access point", selected.name)).symbolSize(64)
            }
        }
        .chartForegroundStyleScale(domain: names, range: names.map(color))
        .chartLegend(names.count > 1 ? .visible : .hidden)
        .chartYScale(domain: -95 ... -20)
        .chartYAxis {
            AxisMarks(values: [-90, -80, -70, -60, -50, -40, -30, -20]) {
                AxisGridLine(stroke: .init(lineWidth: 0.5))
                AxisValueLabel()
            }
        }
        .chartXSelection(value: $hovered)
        .accessibilityLabel("Signal strength over time, in dBm")
    }
}
