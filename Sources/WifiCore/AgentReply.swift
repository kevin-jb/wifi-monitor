import Foundation

/// What an AI answered, read from the JSON block that the instructions ask for. Everything in
/// here is text to show. Nothing in the app acts on it by itself.
public struct AgentReply: Codable, Equatable, Sendable {
    public enum Confidence: String, Codable, Sendable { case high, medium, low }
    public enum Effort: String, Codable, Sendable { case minutes, hour, day }

    public enum Setting: String, Codable, CaseIterable, Sendable {
        case minimumRSSI = "minimum_rssi", fastRoaming = "fast_roaming", security, bandSteering = "band_steering", bandOff = "band_off"
        case power, channel, width, placement, hardware, provider, other
    }

    /// Each can be started in the app.
    public enum Test: String, Codable, CaseIterable, Sendable { case room, speed, walk, drops, unifi }

    public struct Cause: Codable, Equatable, Sendable {
        public var text: String
        public var evidence: [String]
        public var confidence: Confidence?
    }

    public struct Fix: Codable, Equatable, Sendable {
        public var title: String
        public var change: String
        public var setting: Setting
        public var accessPoint: String?
        /// Rooms or spots.
        public var places: [String]
        public var why: String
        public var evidence: [String]
        public var confidence: Confidence?
        public var effort: Effort?
        public var cost: String
        public var check: String
        public var risk: String
        public var undo: String

        /// Everything it cites, once each.
        public var ids: [String] { AgentReply.unique(evidence + [accessPoint].compactMap { $0 } + places) }
    }

    public struct TestRequest: Codable, Equatable, Sendable {
        /// Nil for one that the app doesn't have.
        public var test: Test?
        public var place: String?
        public var why: String
    }

    /// The number of the package it answers, if it says so.
    public var package: Int?
    public var summary: String
    public var causes: [Cause]
    public var fixes: [Fix]
    public var tests: [TestRequest]

    static func unique(_ ids: [String]) -> [String] {
        var seen: Set<String> = []
        return ids.filter { seen.insert($0).inserted }
    }
}

// MARK: Warnings

extension AgentReply {
    public struct Warning: Equatable, Sendable {
        public var risk: String
        public var undo: String
        /// The AI gave none, although it should have.
        public var isFromApp: Bool
    }
}

extension AgentReply.Fix {
    /// The AI's own, or ours for a change that can disconnect devices.
    public var warning: AgentReply.Warning? {
        let ours = riskySetting.map(Self.warning)
        guard risk.isEmpty else { return .init(risk: risk, undo: undo.isEmpty ? ours?.undo ?? "" : undo, isFromApp: false) }
        return ours.map { .init(risk: $0.risk, undo: undo.isEmpty ? $0.undo : undo, isFromApp: true) }
    }

    private var riskySetting: AgentReply.Setting? {
        if [.minimumRSSI, .fastRoaming, .security, .bandOff].contains(setting) { return setting }
        guard setting == .other else { return nil }
        let text = (title + " " + change).lowercased()
        if text.contains("minimum rssi") || text.contains("min rssi") { return .minimumRSSI }
        if text.contains("fast roaming") || text.contains("802.11r") { return .fastRoaming }
        return text.contains("wpa") ? .security : nil
    }

    private static func warning(_ setting: AgentReply.Setting) -> (risk: String, undo: String) {
        switch setting {
        case .minimumRSSI: ("Minimum RSSI disconnects devices with a weak signal, and some can't connect again. Phones and smart home devices often hear Wi-Fi less well than this Mac.", "Set Minimum RSSI back to what it was, or turn it off.")
        case .fastRoaming: ("Changing Fast Roaming disconnects every device for a moment. While it's on, some older or smart home devices can't connect.", "Set Fast Roaming back to what it was.")
        case .security: ("Changing the security type disconnects every device, and older ones may not be able to connect again.", "Set the security type back to what it was.")
        default: ("Devices that only use this band or network lose Wi-Fi. Many smart home devices only use 2.4 GHz.", "Turn the band or network on again.")
        }
    }
}

// MARK: Reading

extension AgentReply {
    /// Why there's no list of fixes. The text itself is still worth keeping.
    public enum Unreadable: String, Error, Codable, Sendable { case noList, cutOff, damaged, isPackage }

    /// Takes the last list in the text, because a chat can hold earlier ones.
    public static func read(_ text: String) -> Result<AgentReply, Unreadable> {
        let characters = Array(text.utf8)
        var found: AgentReply?, isDamaged = false, isCutOff = false, unclosed = 0, start = 0
        while unclosed < 50, let open = characters[start...].firstIndex(of: UInt8(ascii: "{")) {
            guard let end = closing(of: open, in: characters) else {
                // Prose can hold a lone brace, and the list may still follow.
                isCutOff = isCutOff || mentionsList(characters[open...])
                unclosed += 1
                start = open + 1
                continue
            }
            start = end + 1
            guard mentionsList(characters[open...end]) else { continue }
            let block = String(decoding: characters[open...end], as: UTF8.self)
            if let value = json(block) { found = AgentReply(value) ?? found } else { isDamaged = true }
        }
        if let found { return .success(found) }
        if text.contains(AgentInstructions.firstLine) { return .failure(.isPackage) }
        return .failure(isDamaged ? .damaged : isCutOff ? .cutOff : .noList)
    }

    /// The last byte of the object, or nil if the text ends before it.
    private static func closing(of open: Int, in text: [UInt8]) -> Int? {
        var depth = 0, isQuoted = false, isEscaped = false
        for index in open..<text.count {
            let byte = text[index]
            if isEscaped { isEscaped = false; continue }
            switch byte {
            case UInt8(ascii: "\\") where isQuoted: isEscaped = true
            case UInt8(ascii: "\""): isQuoted.toggle()
            case UInt8(ascii: "{") where !isQuoted: depth += 1
            case UInt8(ascii: "}") where !isQuoted:
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
        }
        return nil
    }

    private static func mentionsList(_ text: ArraySlice<UInt8>) -> Bool {
        let text = String(decoding: text, as: UTF8.self)
        return ["fixes", "causes"].contains { name in ["\"\(name)\"", "“\(name)”"].contains(where: text.contains) }
    }

    /// Forgives a comma too many, and quotes that a text editor made curly.
    private static func json(_ text: String) -> JSONValue? {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let straight = text.replacingOccurrences(of: "[“”]", with: "\"", options: .regularExpression)
        return (try? decoder.decode(JSONValue.self, from: Data(text.utf8))) ?? (try? decoder.decode(JSONValue.self, from: Data(straight.utf8)))
    }

    /// Nil if it holds no advice at all.
    public init?(_ value: JSONValue) {
        guard let fields = Fields(value) else { return nil }
        package = Self.number(fields.text("package"))
        summary = fields.text("summary")
        causes = fields.items("causes").compactMap { item in
            let cause = Cause(text: item.text("text"), evidence: item.ids("evidence"), confidence: item.confidence)
            return cause.text.isEmpty ? nil : cause
        }
        fixes = fields.items("fixes").compactMap { item in
            let title = item.text("title", limit: 200), change = item.text("change")
            guard !(title + change).isEmpty else { return nil }
            return Fix(title: title.isEmpty ? String(change.prefix(80)) : title, change: change, setting: item.setting, accessPoint: item.ids("accesspoint").first, places: item.ids("places"),
                       why: item.text("why"), evidence: item.ids("evidence"), confidence: item.confidence, effort: item.effort, cost: item.text("cost", limit: 200), check: item.text("check"),
                       risk: item.text("risk"), undo: item.text("undo"))
        }
        tests = fields.items("tests").compactMap { item in
            let test = item.test, name = item.text("test"), why = item.text("why")
            // One that the app doesn't know is still worth reading.
            let text = test == nil ? [name, why].filter { !$0.isEmpty }.joined(separator: ": ") : why
            return test == nil && text.isEmpty ? nil : TestRequest(test: test, place: item.ids("place").first, why: text)
        }
        guard !fixes.isEmpty || !causes.isEmpty || !tests.isEmpty || !summary.isEmpty else { return nil }
    }

    private static func number(_ text: String) -> Int? {
        text.range(of: "[0-9]+", options: .regularExpression).flatMap { Int(text[$0]) }
    }
}

/// The fields of one object, however their names and values are written.
private struct Fields {
    private var values: [String: JSONValue] = [:]

    init?(_ value: JSONValue) {
        switch value {
        case .object(let fields): for (name, field) in fields { values[Self.plain(name)] = field }
        // A list of plain texts instead of objects.
        case .string: values = ["title": value, "text": value, "test": value]
        default: return nil
        }
    }

    /// `access_point`, `accessPoint` and `Access point` are the same.
    private static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    func items(_ name: String) -> [Fields] {
        guard case .array(let items)? = values[name] else { return [] }
        return items.prefix(30).compactMap(Fields.init)
    }

    func text(_ name: String, limit: Int = 4_000) -> String {
        let text = Self.text(values[name]).trimmingCharacters(in: .whitespacesAndNewlines)
        let isNothing = ["none", "none.", "n/a", "na", "null", "unknown", "-", "–"].contains(text.lowercased())
        return isNothing ? "" : text.count > limit ? text.prefix(limit) + "…" : text
    }

    private static func text(_ value: JSONValue?) -> String {
        switch value {
        case .string(let text): text
        case .number(let number): number == number.rounded() && abs(number) < 1e15 ? String(Int(number)) : String(number)
        case .bool(let isTrue): isTrue ? "yes" : "no"
        case .array(let items): items.map(text).joined(separator: ", ")
        case nil, .null, .object: ""
        }
    }

    /// Finds the IDs in the text. Without any, the text itself is kept, so that it's flagged.
    func ids(_ name: String) -> [String] {
        let items: [JSONValue] = if case .array(let items)? = values[name] { items } else { [values[name] ?? .null] }
        return AgentReply.unique(items.prefix(50).flatMap { item -> [String] in
            let text = Self.text(item).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var ids: [String] = [], rest = text[...]
            while let range = rest.range(of: "(?<![a-z0-9-])[a-z]+(-[a-z]+)*-[0-9]+[a-z]*(?![a-z0-9-])", options: .regularExpression) {
                ids.append(String(rest[range]))
                rest = rest[range.upperBound...]
            }
            return !ids.isEmpty ? ids : text.isEmpty ? [] : [String(text.prefix(80))]
        })
    }

    private func plain(_ name: String) -> String { Self.plain(text(name)) }

    var confidence: AgentReply.Confidence? {
        let text = plain("confidence")
        return text.hasPrefix("high") ? .high : text.hasPrefix("med") || text.hasPrefix("mod") ? .medium : text.hasPrefix("low") ? .low : nil
    }

    var effort: AgentReply.Effort? {
        let text = plain("effort")
        return text.contains("min") ? .minutes : text.contains("hour") ? .hour : text.contains("day") ? .day : nil
    }

    var setting: AgentReply.Setting {
        let text = plain("setting")
        if text.hasPrefix("minrssi") { return .minimumRSSI }
        return AgentReply.Setting.allCases.first { text.hasPrefix(Self.plain($0.rawValue)) } ?? .other
    }

    var test: AgentReply.Test? {
        let text = plain("test")
        if text.hasPrefix("drop") { return .drops }
        return AgentReply.Test.allCases.first { text.hasPrefix($0.rawValue) }
    }
}
