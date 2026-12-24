import Foundation

public enum Stats {
    public static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let position = min(max(p, 0), 1) * Double(sorted.count - 1)
        let low = Int(position.rounded(.down)), high = Int(position.rounded(.up))
        return sorted[low] + (sorted[high] - sorted[low]) * (position - Double(low))
    }

    public static func median(_ values: [Double]) -> Double? { percentile(values, 0.5) }

    public static func median(_ values: [Int]) -> Int? {
        median(values.map(Double.init)).map { Int($0.rounded()) }
    }

    public static func jitter(_ values: [Double]) -> Double? {
        guard values.count > 1 else { return nil }
        let steps = zip(values.dropFirst(), values).map { abs($0 - $1) }
        return steps.reduce(0, +) / Double(steps.count)
    }

    public static func mostCommon<T: Hashable>(_ values: [T]) -> T? {
        var counts: [T: Int] = [:]
        var best: (value: T, count: Int)?
        for value in values {
            counts[value, default: 0] += 1
            if counts[value]! > (best?.count ?? 0) { best = (value, counts[value]!) }
        }
        return best?.value
    }

    /// Linear interpolation through (x, y) points sorted by ascending x.
    static func interpolate(_ x: Double, _ curve: [(x: Double, y: Double)]) -> Double {
        guard let first = curve.first, let last = curve.last else { return 0 }
        if x <= first.x { return first.y }
        for (a, b) in zip(curve, curve.dropFirst()) where x <= b.x {
            return a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
        }
        return last.y
    }
}

public enum MACAddress {
    /// Lowercase, zero-padded form. CoreWLAN and UniFi do not agree on padding.
    public static func normalize(_ raw: String) -> String? {
        let parts = raw.split(whereSeparator: { $0 == ":" || $0 == "-" })
        guard parts.count == 6 else { return nil }
        var octets: [String] = []
        for part in parts {
            guard part.count <= 2, let value = UInt8(part, radix: 16) else { return nil }
            octets.append((value < 16 ? "0" : "") + String(value, radix: 16))
        }
        return octets.joined(separator: ":")
    }

    /// Access points derive the BSSID of each radio and network from one base
    /// address by changing the first and last octets, so the middle four identify
    /// the hardware. A heuristic: use only when nothing better is known.
    public static func hardwareKey(_ mac: String) -> String? {
        normalize(mac).map { $0.split(separator: ":")[1...4].joined(separator: ":") }
    }
}

public enum Channels {
    /// Channel numbers covered by a transmission.
    public static func span(channel: Int, band: Band, widthMHz: Int?) -> ClosedRange<Int> {
        let width = widthMHz ?? 20
        switch band {
        case .ghz2:
            // The side a 40 MHz channel extends to is not reported, so cover both.
            return width > 20 ? (channel - 6)...(channel + 6) : (channel - 2)...(channel + 2)
        case .ghz5, .ghz6:
            let block = max(width / 20, 1) * 4
            let origin = band == .ghz6 ? 1 : (channel >= 149 ? 149 : 36)
            guard channel >= origin else { return channel...channel }
            let start = origin + (channel - origin) / block * block
            return start...(start + block - 4)
        }
    }

    public static func overlap(_ a: (channel: Int, band: Band, width: Int?), _ b: (channel: Int, band: Band, width: Int?)) -> Bool {
        a.band == b.band
            && span(channel: a.channel, band: a.band, widthMHz: a.width)
                .overlaps(span(channel: b.channel, band: b.band, widthMHz: b.width))
    }
}
