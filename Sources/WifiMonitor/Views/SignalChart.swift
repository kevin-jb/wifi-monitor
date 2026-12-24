import Charts
import SwiftUI
import WifiCore

/// Signal over time, one kind of line per access point, with a readout under the pointer.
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
    /// Decides each access point's line.
    private let lineOrder: [String]
    private let roams: [RecordingEvent]
    private let visits: [Visit]
    private let directory: APDirectory
    @ViewState private var hovered: Date?

    /// `knownBSSIDs` keeps lines the same when `points` drops its oldest readings.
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
        lineOrder = (knownBSSIDs.map(directory.label) + names).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        roams = events.filter { if case .roam(let roam) = $0.kind { return roam.betweenAccessPoints } else { return false } }
        self.visits = visits
        self.directory = directory
    }

    /// Told apart by lightness and dashes, because every trace belongs to the instrument.
    private func line(_ name: String) -> (color: Color, dash: [CGFloat]) {
        let lines: [(Color, [CGFloat])] = [(.instrument, []), (.ink, []), (.instrument, [6, 4]), (.ink, [6, 4]), (.muted, []), (.muted, [6, 4])]
        let index = lineOrder.firstIndex(of: name) ?? 0
        return index < lines.count ? lines[index] : (.muted, [2, 4])
    }

    private var selected: Dot? {
        hovered.flatMap { date in dots.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
    }

    var body: some View {
        if dots.isEmpty {
            EmptyNote("No signal readings")
        } else {
            VStack(alignment: .leading, spacing: 12) {
                chart
                legend
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 20) {
            ForEach(names, id: \.self) { name in
                HStack(spacing: 8) {
                    Path { $0.move(to: .init(x: 0, y: 1)); $0.addLine(to: .init(x: 24, y: 1)) }
                        .stroke(line(name).color, style: .init(lineWidth: 2, dash: line(name).dash)).frame(width: 24, height: 2)
                    Text(name).lineLimit(1)
                }
            }
        }
        .font(.label).foregroundStyle(.ink2)
        .accessibilityElement(children: .combine).accessibilityLabel("Access points: " + names.joined(separator: ", "))
    }

    private var chart: some View {
        Chart {
            RectangleMark(yStart: .value("Signal", -95), yEnd: .value("Signal", Grade.fairSignal)).foregroundStyle(Color.badSoft).accessibilityHidden(true)
            ForEach([Grade.goodSignal, Grade.fairSignal], id: \.self) { limit in
                RuleMark(y: .value("Signal", limit)).foregroundStyle(Color.rule2).lineStyle(.init(lineWidth: 1, dash: [3, 3])).accessibilityHidden(true)
            }
            ForEach(Array(visits.enumerated()), id: \.offset) { index, visit in
                RectangleMark(xStart: .value("Time", visit.start), xEnd: .value("Time", visit.end), yStart: .value("Signal", -19), yEnd: .value("Signal", -10))
                    .foregroundStyle(index % 2 == 0 ? Color.rule : Color.panel)
                    .annotation(position: .overlay) { context in
                        if context.targetSize.width > 24 {
                            Text(visit.room).font(.label).foregroundStyle(.ink).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 4)
                                .frame(maxWidth: context.targetSize.width)
                        }
                    }
            }
            ForEach(roams) { event in
                RuleMark(x: .value("Time", event.end), yStart: .value("Signal", -95), yEnd: .value("Signal", -20)).foregroundStyle(Color.muted).lineStyle(.init(lineWidth: 1))
                    .annotation(position: .trailing, alignment: .bottom, overflowResolution: .init(x: .fit(to: .chart))) {
                        // More labels than this would cover the line.
                        if roams.count <= 8, case .roam(let roam) = event.kind {
                            Text("→ \(directory.label(roam.to))").font(.label).foregroundStyle(.ink2).padding(.bottom, 4)
                        }
                    }
            }
            ForEach(dots) { dot in
                LineMark(x: .value("Time", dot.date), y: .value("Signal", dot.rssi), series: .value("Run", dot.run))
                    .foregroundStyle(line(dot.name).color)
                    .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: line(dot.name).dash))
            }
            if let selected { marker(selected) }
        }
        .chartPlotStyle { $0.background(.deep).overlay { Rectangle().strokeBorder(.rule).allowsHitTesting(false) } }
        .chartYScale(domain: -95 ... (visits.isEmpty ? -20 : -10))
        .chartYAxis {
            // Few and faint, so that the signal line stands out.
            AxisMarks(values: [-80, -60, -40, -20]) { mark in
                AxisGridLine(stroke: .init(lineWidth: 0.5)).foregroundStyle(Color.rule)
                AxisValueLabel { Text((mark.as(Int.self) ?? 0).signed).font(.measured).foregroundStyle(.muted) }
            }
            // Beside the plot, where the names can't cover the line.
            AxisMarks(position: .leading, values: [-42, -68, -84]) { mark in
                AxisValueLabel { Text(Grade.signal(mark.as(Int.self) ?? 0).rawValue).font(.label).foregroundStyle(.muted) }
            }
        }
        .chartXAxis {
            AxisMarks {
                AxisTick().foregroundStyle(Color.rule2)
                AxisValueLabel().font(.measured).foregroundStyle(Color.muted)
            }
        }
        .chartXSelection(value: $hovered)
        .accessibilityLabel("Signal strength over time, in dBm")
    }

    @ChartContentBuilder private func marker(_ dot: Dot) -> some ChartContent {
        RuleMark(x: .value("Time", dot.date)).foregroundStyle(Color.ink2).lineStyle(.init(lineWidth: 1))
            .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { readout(dot) }
        PointMark(x: .value("Time", dot.date), y: .value("Signal", dot.rssi))
            .foregroundStyle(Color.ink).symbolSize(56)
    }

    private func readout(_ dot: Dot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(dot.rssi.dBm).font(.measured).foregroundStyle(Grade.signal(dot.rssi).color)
            if let visit = visits.last(where: { $0.start <= dot.date && dot.date <= $0.end }) { Text(visit.room) }
            Text(dot.name)
            Text(dot.date, format: .dateTime.hour().minute().second()).font(.measured).foregroundStyle(.instrument)
        }
        .font(.label).foregroundStyle(.ink)
        .padding(10).background(.panel, in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.rule2) }
    }
}
