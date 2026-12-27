import Foundation

public enum PingParser {
    /// Parses the output of macOS `ping`. Returns nil if there is no summary line,
    /// which means the command did not run properly.
    public static func parse(_ output: String, host: String) -> PingResult? {
        var times: [Double] = []
        var sent: Int?
        var received = 0
        for line in output.split(whereSeparator: \.isNewline) {
            if line.contains("packets transmitted") {
                let fields = line.split(separator: ",")
                sent = fields.first.flatMap(leadingInt)
                received = fields.dropFirst().first.flatMap(leadingInt) ?? 0
            } else if !line.contains("DUP!"), let range = line.range(of: "time=") {
                let number = line[range.upperBound...].prefix { $0.isNumber || $0 == "." }
                if let ms = Double(number) { times.append(ms) }
            }
        }
        guard let sent else { return nil }
        return PingResult(host: host, sent: sent, received: min(received, sent), timesMs: times)
    }

    private static func leadingInt(_ text: Substring) -> Int? {
        text.split(separator: " ").first.flatMap { Int($0) }
    }
}

public enum NetworkQualityParser {
    /// Parses `networkQuality -c`. Throughput is reported in bits per second.
    public static func parse(_ data: Data) -> SpeedResult? {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let down = json["dl_throughput"].double, let up = json["ul_throughput"].double,
              down > 0 || up > 0
        else { return nil }
        return SpeedResult(
            downMbps: down / 1_000_000,
            upMbps: up / 1_000_000,
            responsivenessRPM: json["responsiveness"].double.flatMap { $0 > 0 ? $0 : nil },
            idleLatencyMs: json["base_rtt"].double.flatMap { $0 > 0 ? $0 : nil }
        )
    }
}

/// Untyped JSON. UniFi versions differ in whether a field is a number or a string,
/// or a list or an object, so fixed Codable types would fail on some consoles.
public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public subscript(key: String) -> JSONValue {
        if case .object(let o) = self { return o[key] ?? .null } else { return .null }
    }
    public var array: [JSONValue] { if case .array(let a) = self { return a } else { return [] } }
    public var string: String? { if case .string(let s) = self, !s.isEmpty { return s } else { return nil } }
    public var bool: Bool? { if case .bool(let b) = self { return b } else { return nil } }
    public var double: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }
    public var int: Int? { double.flatMap { Int(exactly: $0.rounded()) } }
    /// Names in a list of strings, or the keys of an object.
    var names: Set<String> {
        switch self {
        case .array(let a): return Set(a.compactMap(\.string))
        case .object(let o): return Set(o.keys)
        default: return []
        }
    }
}
