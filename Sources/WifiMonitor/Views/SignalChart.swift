import Charts
import SwiftUI
import WifiCore

/// Signal over time, coloured by access point, with a readout under the pointer.
struct SignalChart: View {
    /// A stretch of time in one room, named along the top of the chart.
    struct Visit {
        var room: String
        var start: Date
        var end: Date
    }

    private struct Dot: Identifiable {
        var id: Int
        var date: Date
        var rssi: Int
        var name: String
        var run: Int
    }

    private let dots: [Dot]
    private let names: [String]
    /// Decides each access point's colour.
    private let colorOrder: [String]
    private let roams: [RecordingEvent]
    private let visits: [Visit]
    private let directory: APDirectory
    @ViewState private var hovered: Date?

    /// `knownBSSIDs` keeps colours the same when `points` drops its oldest readings.
    init(points: [RecordingPoint], knownBSSIDs: [String] = [], events: [RecordingEvent] = [], visits: [Visit] = [], directory: APDirectory) {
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
        colorOrder = (knownBSSIDs.map(directory.label) + names).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        roams = events.filter { if case .roam(let roam) = $0.kind { return roam.betweenAccessPoints } else { return false } }
        self.visits = visits
        self.directory = directory
    }

    private func color(_ name: String) -> Color {
        let index = colorOrder.firstIndex(of: name) ?? 0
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
            zone(.good, from: Grade.goodSignal, to: -20)
            zone(.fair, from: Grade.fairSignal, to: Grade.goodSignal)
            zone(.poor, from: -95, to: Grade.fairSignal)
            ForEach(Array(visits.enumerated()), id: \.offset) { index, visit in
                RectangleMark(xStart: .value("Time", visit.start), xEnd: .value("Time", visit.end), yStart: .value("Signal", -19), yEnd: .value("Signal", -10))
                    .foregroundStyle(Color.gray.opacity(index % 2 == 0 ? 0.3 : 0.18))
                    .annotation(position: .overlay) { context in
                        if context.targetSize.width > 24 {
                            Text(visit.room).font(.caption2).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 4)
                                .frame(maxWidth: context.targetSize.width)
                        }
                    }
            }
            ForEach(roams) { event in
                RuleMark(x: .value("Time", event.end), yStart: .value("Signal", -95), yEnd: .value("Signal", -20)).foregroundStyle(Color.primary.opacity(0.45)).lineStyle(.init(lineWidth: 1))
                    .annotation(position: .trailing, alignment: .bottom, overflowResolution: .init(x: .fit(to: .chart))) {
                        // More labels than this would cover the line.
                        if roams.count <= 8, case .roam(let roam) = event.kind {
                            Text("→ \(directory.label(roam.to))").font(.caption2).foregroundStyle(.secondary).padding(.bottom, 4)
                        }
                    }
            }
            ForEach(dots) { dot in
                LineMark(x: .value("Time", dot.date), y: .value("Signal", dot.rssi), series: .value("Run", dot.run))
                    .foregroundStyle(by: .value("Access point", dot.name))
                    .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let selected { marker(selected) }
        }
        .chartForegroundStyleScale(domain: names, range: names.map(color))
        .chartLegend(.visible)
        .chartYScale(domain: -95 ... (visits.isEmpty ? -20 : -10))
        .chartYAxis {
            // Few and faint, and clear of the zone names, so that the signal line stands out.
            AxisMarks(values: [-80, -60, -40, -20]) { mark in
                AxisGridLine(stroke: .init(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.1))
                AxisValueLabel { Text((mark.as(Int.self) ?? 0).signed) }
            }
        }
        .chartXAxis {
            AxisMarks {
                AxisTick()
                AxisValueLabel()
            }
        }
        .chartXSelection(value: $hovered)
        .accessibilityLabel("Signal strength over time, in dBm")
    }

    private func zone(_ grade: Grade, from low: Int, to high: Int) -> some ChartContent {
        RectangleMark(yStart: .value("Signal", low), yEnd: .value("Signal", high))
            .foregroundStyle(grade.color.opacity(0.08))
            .annotation(position: .overlay, alignment: .topLeading) {
                Text(grade.rawValue).font(.caption2).foregroundStyle(grade.textColor).padding(.horizontal, 4).padding(.top, 4)
            }
            .accessibilityHidden(true)
    }

    @ChartContentBuilder private func marker(_ dot: Dot) -> some ChartContent {
        RuleMark(x: .value("Time", dot.date)).foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1))
            .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { readout(dot) }
        PointMark(x: .value("Time", dot.date), y: .value("Signal", dot.rssi))
            .foregroundStyle(by: .value("Access point", dot.name)).symbolSize(64)
    }

    private func readout(_ dot: Dot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(dot.rssi.dBm).font(.callout.weight(.semibold)).monospacedDigit()
            if let visit = visits.last(where: { $0.start <= dot.date && dot.date <= $0.end }) { Text(visit.room).font(.caption) }
            Text(dot.name).font(.caption)
            Text(dot.date, format: .dateTime.hour().minute().second()).font(.caption).foregroundStyle(.secondary)
        }
        .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
    }
}
