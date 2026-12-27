import Foundation

/// Shows what an AI cited, with the names you know. Rooms and spots have the names they have
/// now, or had then if they're gone.
public struct PackageLookup {
    public struct Detail: Equatable, Sendable {
        public var title: String
        /// Can have several lines.
        public var value: String
    }

    private let ids: [String: String]
    private let records: PackageRecords
    private let rooms: [Room]
    private let issues: [IssueState]
    private let rules: [String: String]

    /// Reading `records` takes a moment, so pass them if you have them.
    public init(_ package: SavedPackage, records: PackageRecords? = nil, rooms: [Room], issues: [IssueState]) {
        ids = package.draft.ids
        self.records = records ?? PackageRecords(json: package.draft.json)
        self.rooms = rooms
        self.issues = issues
        rules = package.draft.package.rules.value ?? [:]
    }

    /// Nil if the package has no such record, so the AI made the ID up or mistyped it.
    public func title(_ id: String) -> String? {
        guard let record = records[id] else { return nil }
        let saved = ids[id]
        switch id.prefix(while: { !$0.isNumber }) {
        case "room-": return rooms.first { $0.id.uuidString == saved }?.name ?? text(record["name"])
        case "spot-": return rooms.flatMap(\.places).first { $0.id.uuidString == saved }?.name ?? spotThen(id, record)
        case "m-", "visit-": return record["spot"]?.string.flatMap(title) ?? id
        case "ap-":
            let name = text(record["name"])
            // A neutral name stands in for the real one, unless that's only an address.
            return name?.hasPrefix("Access point ") == true && saved?.contains(":") == false ? saved : name
        case "network-": return saved?.isEmpty == false ? saved : "Wi-Fi network"
        case "device-": return text(record["type"]) ?? "Another device"
        case "walk-": return "Walk Test"
        case "drops-": return "Drop Monitor recording"
        case "unifi-": return "UniFi reading"
        case "finding-": return issues.first { $0.id == saved }?.finding.title ?? record["kind"]?.string.map(Self.sentence)
        case "fix-": return "Earlier fix"
        case "problem-": return text(record["text"]) ?? "Problem"
        default: return record["cause"]?.string.map(Self.sentence) ?? id
        }
    }

    private func spotThen(_ id: String, _ record: [String: JSONValue]) -> String? {
        let room = "room-" + id.dropFirst("spot-".count).prefix(while: \.isNumber)
        guard let name = records[room].flatMap({ text($0["name"]) }) else { return text(record["name"]) }
        return text(record["name"]).map { "\(name) (\($0))" } ?? name
    }

    private func text(_ value: JSONValue?) -> String? { value?.string.flatMap { $0 == "unknown" ? nil : $0 } }

    // MARK: Where it is

    /// The spots a fix is about, as far as they still exist. Without places, what it's based
    /// on says where.
    public func spots(_ fix: AgentReply.Fix) -> Set<UUID> {
        let named = Set(fix.places.flatMap(spots))
        return named.isEmpty ? Set(fix.evidence.flatMap(spots)) : named
    }

    /// Everything a room, spot, measurement or finding stands for. Empty for anything else.
    public func spots(_ id: String) -> [UUID] {
        guard let record = records[id] else { return [] }
        switch id.prefix(while: { !$0.isNumber }) {
        case "room-": return rooms.first { $0.id.uuidString == ids[id] }?.spots.map(\.id) ?? []
        case "spot-": return rooms.flatMap(\.spots).map(\.id).filter { $0.uuidString == ids[id] }
        case "m-", "visit-": return record["spot"]?.string.map(spots) ?? []
        case "finding-": return record["about"]?.array.compactMap(\.string).flatMap(spots) ?? []
        default: return []
        }
    }

    // MARK: Everything in one record

    public func details(_ id: String) -> [Detail] {
        guard let record = records[id] else { return [] }
        var details: [Detail] = [], unknown: [String] = []
        for (key, value) in sorted(record) where key != "id" {
            let (name, unit) = Self.label(key)
            if value == .string("unknown") { unknown.append(name) } else if let text = describe(value, unit: unit) { details.append(.init(title: Self.sentence(name), value: text)) }
        }
        if id.hasPrefix("finding-"), let rule = record["kind"]?.string.flatMap({ rules[$0] }) { details.append(.init(title: "Rule", value: rule)) }
        if !unknown.isEmpty { details.append(.init(title: "Not known", value: unknown.joined(separator: ", "))) }
        return details
    }

    /// Nil if there's nothing in it.
    private func describe(_ value: JSONValue, unit: String) -> String? {
        switch value {
        case .null: return nil
        case .bool(let isTrue): return isTrue ? "yes" : "no"
        case .number(let number):
            let text = number == number.rounded() ? String(format: "%.0f", number) : String(number)
            return text + (unit.isEmpty || unit == "%" ? unit : " " + unit)
        case .string(let text):
            if let title = title(text) { return title }
            return text.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}T", options: .regularExpression) == nil ? text : text.replacingOccurrences(of: "T", with: " ")
        case .array(let items):
            let texts = items.compactMap { describe($0, unit: unit) }
            let hasFields = items.contains { if case .object(let fields) = $0 { fields["id"] == nil } else { false } }
            return texts.isEmpty ? nil : texts.joined(separator: hasFields ? "\n" : ", ")
        case .object(let fields):
            // One with an ID of its own is only named here.
            if let id = fields["id"]?.string { return title(id) }
            let parts = parts(fields, prefix: "", unit: unit)
            return parts.isEmpty ? nil : parts.joined(separator: fields.values.contains { !$0.array.isEmpty } ? "\n" : ", ")
        }
    }

    private func parts(_ fields: [String: JSONValue], prefix: String, unit: String) -> [String] {
        sorted(fields).flatMap { key, value -> [String] in
            let (name, own) = Self.label(key)
            let inner = own.isEmpty ? unit : own
            if value == .string("unknown") { return [] }
            if case .object(let fields) = value { return parts(fields, prefix: prefix + name + " ", unit: inner) }
            guard let text = describe(value, unit: inner) else { return [] }
            // A list says what it holds by itself.
            return [value.array.isEmpty ? prefix + name + " " + text : text]
        }
    }

    // MARK: Names of fields

    /// What you look for first. The rest follows in alphabetical order.
    private static let order = ["room", "spot", "name", "text", "kind", "measured_at", "started_at", "read_at", "score", "access_point", "band", "channel", "signal_dbm", "typical", "worst", "spread"]

    private func sorted(_ fields: [String: JSONValue]) -> [(key: String, value: JSONValue)] {
        func rank(_ key: String) -> Int { Self.order.firstIndex(of: key) ?? Self.order.count }
        return fields.sorted { (rank($0.key), $0.key) < (rank($1.key), $1.key) }
    }

    private static let units = ["dbm": "dBm", "db": "dB", "mbps": "Mbps", "mhz": "MHz", "ms": "ms", "percent": "%", "rpm": "round trips per minute", "m2": "m²"]
    private static let words = ["ethernet": "Ethernet", "vpn": "VPN", "wifi": "Wi-Fi", "unifi": "UniFi", "mac": "Mac", "bss": "BSS", "rssi": "RSSI"]

    /// `signal_dbm` is "signal", in dBm.
    private static func label(_ key: String) -> (name: String, unit: String) {
        var parts = key.split(separator: "_").map(String.init)
        var unit = ""
        if parts.count > 1, let last = parts.last, let known = units[last] {
            unit = known
            parts.removeLast()
        }
        return (parts.map { words[$0] ?? $0 }.joined(separator: " "), unit)
    }

    private static func sentence(_ text: String) -> String {
        let text = text.replacingOccurrences(of: "[_-](?!Fi)", with: " ", options: .regularExpression)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
