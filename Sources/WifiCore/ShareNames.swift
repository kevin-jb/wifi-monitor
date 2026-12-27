import Foundation

/// Names of access points for text that may leave this Mac. In the app, one without a name
/// shows the end of its address, and so do two with the same name, because names are what
/// tells them apart. Here a letter does that instead.
public struct ShareNames: Equatable, Sendable {
    private let directory: APDirectory
    /// By `APDirectory.identity`, so that all radios of one access point share a letter.
    private var names: [String: String] = [:]
    private var replacements: [Replacement] = []

    private struct Replacement: Equatable, Sendable {
        var old: String
        var new: String
    }

    private static let unnamed = "AP …(?:[0-9a-f]{2}:){2}[0-9a-f]{2}"
    private static let addressEnd = " \\([0-9a-f]{2}:[0-9a-f]{2}\\)"

    /// `addresses` are your own access points, wherever they were seen. `text` is what the
    /// app wrote earlier, which can name access points it no longer knows.
    public init(directory: APDirectory, addresses: some Sequence<String>, text: [String] = []) {
        self.directory = directory
        let known = directory.accessPoints.sorted { $0.name < $1.name }
        var free = Letters(used: Set(known.filter { !$0.name.hasSuffix($0.nameEnd) }.map(\.name)))
        for ap in known {
            let isMarked = ap.name.hasSuffix(ap.nameEnd)
            names[ap.name] = isMarked ? free.letter(after: String(ap.name.dropLast(ap.nameEnd.count))) : ap.name
            if isMarked { replacements.append(Replacement(old: ap.name, new: names[ap.name]!)) }
        }
        for address in Set(addresses).sorted() {
            let id = directory.identity(address)
            let name = names[id] ?? directory.name(address) ?? free.letter(after: "Access point")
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
        names[directory.identity(bssid)] ?? directory.name(bssid) ?? "an access point without a name"
    }

    /// For text the app wrote.
    public func clean(_ text: String) -> String {
        replacing(text).replacingOccurrences(of: Self.addressEnd, with: "", options: .regularExpression)
    }

    /// For text you typed, where "(10:30)" can be a time.
    public func cleanNote(_ text: String) -> String { replacing(text) }

    private func replacing(_ text: String) -> String {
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
