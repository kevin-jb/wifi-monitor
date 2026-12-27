import Foundation

/// One name or address that something else stands for.
public struct Replacement: Equatable, Sendable {
    public var old: String
    public var new: String
}

/// Names of access points for text that may leave this Mac. In the app, one without a name
/// shows the end of its address, and so do two with the same name, because names are what
/// tells them apart. Here a letter does that instead.
public struct ShareNames: Equatable, Sendable {
    private let directory: APDirectory
    /// By `APDirectory.identity`, so that all radios of one access point share a letter.
    private var names: [String: String] = [:]
    fileprivate private(set) var replacements: [Replacement] = []
    private let hidesNames: Bool

    private static let unnamed = "AP …(?:[0-9a-f]{2}:){2}[0-9a-f]{2}"
    private static let addressEnd = " \\([0-9a-f]{2}:[0-9a-f]{2}\\)"

    /// `addresses` are your own access points, wherever they were seen. `text` is what the
    /// app wrote earlier, which can name access points it no longer knows.
    ///
    /// With `hidesNames`, every access point gets a letter.
    public init(directory: APDirectory, addresses: some Sequence<String>, text: [String] = [], hidesNames: Bool = false) {
        self.directory = directory
        self.hidesNames = hidesNames
        let known = directory.accessPoints.sorted { $0.name < $1.name }
        var free = Letters(used: Set(known.filter { !$0.name.hasSuffix($0.nameEnd) }.map(\.name)))
        for ap in known where hidesNames { names[ap.name] = free.letter(after: "Access point") }
        for ap in known where !hidesNames {
            let isMarked = ap.name.hasSuffix(ap.nameEnd)
            names[ap.name] = isMarked ? free.letter(after: String(ap.name.dropLast(ap.nameEnd.count))) : ap.name
            if isMarked { replacements.append(Replacement(old: ap.name, new: names[ap.name]!)) }
        }
        for address in Set(addresses).sorted() {
            let id = directory.identity(address)
            let name = names[id] ?? (hidesNames ? nil : directory.name(address)) ?? free.letter(after: "Access point")
            names[id] = name
            replacements.append(Replacement(old: APDirectory.unnamedLabel(address), new: name))
        }

        // Every other label gets a letter of its own, so that two never look like one.
        var letters: [String: String] = [:]
        for label in Self.matches(of: Self.unnamed, in: text) where !replacements.contains(where: { $0.old == label }) {
            let device = String(label.dropLast(3))
            let name = letters[device] ?? free.letter(after: "Access point")
            letters[device] = name
            replacements.append(Replacement(old: label, new: name))
        }
        for end in Self.matches(of: Self.addressEnd, in: text) where !replacements.contains(where: { $0.old.hasSuffix(end) }) {
            replacements.append(Replacement(old: end, new: " " + free.letter(after: nil)))
        }
        // The longest first, because a short one can be part of it.
        replacements.sort { ($0.old.count, $1.old) > ($1.old.count, $0.old) }
    }

    public func accessPoint(_ bssid: String) -> String {
        names[directory.identity(bssid)] ?? (hidesNames ? nil : directory.name(bssid)) ?? "an access point without a name"
    }

    /// For one that UniFi listed.
    func accessPoint(_ ap: AccessPoint) -> String { names[ap.name] ?? (hidesNames ? "an access point without a name" : ap.name) }

    /// For text the app wrote.
    public func clean(_ text: String) -> String {
        replacing(text).replacingOccurrences(of: Self.addressEnd, with: "", options: .regularExpression)
    }

    /// For text you typed, where "(10:30)" can be a time.
    fileprivate func replacing(_ text: String) -> String {
        replacements.reduce(text) { $0.replacingOccurrences(of: $1.old, with: $1.new) }
            .replacingOccurrences(of: Self.unnamed, with: "an access point without a name", options: .regularExpression)
    }

    private struct Letters {
        var used: Set<String>

        /// The next free one of A to Z, AA, AB and so on.
        mutating func letter(after name: String?) -> String {
            let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
            for letter in alphabet + alphabet.flatMap({ first in alphabet.map { first + $0 } }) {
                let full = name.map { "\($0) \(letter)" } ?? letter
                if used.insert(full).inserted { return full }
            }
            return name ?? "?"
        }
    }

    private static func matches(of pattern: String, in text: [String]) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        var found: [String] = []
        for text in text {
            for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range, in: text), !found.contains(String(text[range])) { found.append(String(text[range])) }
            }
        }
        return found
    }
}

/// Cleans what you typed before it leaves this Mac: addresses, and names of networks, which
/// can both reveal where someone lives.
public struct TypedText: Sendable {
    public struct Result: Equatable, Sendable {
        public var text: String
        /// Each once, for you to review.
        public var replaced: [Replacement]
    }

    private let names: ShareNames
    private let words: [String: String]
    private let pattern: NSRegularExpression?

    private static let hex = "[0-9A-Fa-f]"
    /// The hardware ones first, because their digits could pass for part of an IP address.
    private static let addresses: [(pattern: String, new: String)] = [
        ("(?<![\\w:.-])(?:(?:\(hex){1,2}[:-]){5}\(hex){1,2}|(?:\(hex){4}\\.){2}\(hex){4}|(?=\\d*[A-Fa-f])(?=[A-Fa-f]*\\d)\(hex){12})(?![\\w:-])", "a hardware address"),
        ("(?<![\\w:.])(?:(?:\(hex){1,4}:){7}\(hex){1,4}|(?:\(hex){1,4}(?::\(hex){1,4})*)?::\(hex){1,4}(?::\(hex){1,4})*|\(hex){1,4}(?::\(hex){1,4})*::)(?:%\\w+)?(?![\\w:])", "an IP address"),
        ("(?<![\\w.])(?:(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)\\.){3}(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)(?![\\w]|\\.\\d)", "an IP address"),
    ]
    /// A shorter network name says little, but could be an ordinary word.
    private static let shortestNetwork = 3

    /// `keep` are names that stay although a network has them too. `hidden` maps names of
    /// rooms and access points to what stands for them, whatever their case.
    public init(names: ShareNames, ownNetworks: Set<String>, otherNetworks: Set<String>, keep: Set<String>, hidden: [String: String] = [:]) {
        self.names = names
        let kept = Set(keep.map { $0.lowercased() })
        var words: [String: String] = [:]
        for (networks, new) in [(otherNetworks, "a neighbour's network"), (ownNetworks, "Home network")] {
            for name in networks where name.count >= Self.shortestNetwork && !kept.contains(name.lowercased()) { words[name] = new }
        }
        for (name, new) in hidden where !name.isEmpty { words[name.lowercased()] = new }
        self.words = words
        // The longest first, so that "Villa 12" isn't found inside "Villa 12 Guests".
        func choice(_ names: [String]) -> String {
            names.sorted { ($0.count, $1) > ($1.count, $0) }.map(NSRegularExpression.escapedPattern).joined(separator: "|")
        }
        let parts = [hidden.isEmpty ? nil : "(?i:" + choice(hidden.keys.filter { !$0.isEmpty }) + ")",
                     words.count > hidden.count ? choice(words.keys.filter { !hidden.keys.map { $0.lowercased() }.contains($0) }) : nil].compactMap { $0 }
        pattern = parts.isEmpty ? nil : try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(?:" + parts.joined(separator: "|") + ")(?![\\p{L}\\p{N}])")
    }

    /// For a name, a model or a few words, where a network's name would be a coincidence.
    public func short(_ text: String) -> Result {
        var result = Result(text: names.replacing(text), replaced: names.replacements.filter { text.contains($0.old) })
        for (pattern, new) in Self.addresses {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            Self.replace(expression, in: &result) { _ in new }
        }
        return result
    }

    /// For sentences.
    public func long(_ text: String) -> Result {
        var result = short(text)
        if let pattern { Self.replace(pattern, in: &result) { words[$0] ?? words[$0.lowercased()] ?? "a name" } }
        return result
    }

    private static func replace(_ expression: NSRegularExpression, in result: inout Result, with new: (String) -> String) {
        let text = result.text
        var clean = "", rest = text.startIndex
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let old = String(text[range]), new = new(old), replacement = Replacement(old: old, new: new)
            clean += text[rest..<range.lowerBound] + new
            rest = range.upperBound
            if old != new, !result.replaced.contains(replacement) { result.replaced.append(replacement) }
        }
        result.text = clean + text[rest...]
    }
}

/// The networks around you, as far as they were measured.
struct Surroundings {
    /// Of your own access points.
    private(set) var addresses: Set<String> = []
    private(set) var ownNetworks: Set<String> = []
    private(set) var otherNetworks: Set<String> = []

    init(measurements: [RoomMeasurement], recordings: [Recording]) {
        for m in measurements { add(m.samples, m.heard) }
        for recording in recordings {
            add(recording.points.compactMap(\.sample), [])
            for scan in recording.scans ?? [] { add([scan.link], scan.heard) }
        }
        otherNetworks.subtract(ownNetworks)
    }

    private mutating func add(_ links: [WifiSample], _ heard: [HeardNetwork]) {
        let own = Set(links.compactMap(\.ssid))
        addresses.formUnion(links.compactMap(\.bssid) + heard.filter { $0.ssid.map(own.contains) ?? false }.compactMap(\.bssid))
        ownNetworks.formUnion(own)
        otherNetworks.formUnion(heard.compactMap(\.ssid))
    }
}
