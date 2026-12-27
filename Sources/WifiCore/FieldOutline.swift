import Foundation

/// The names and types of the fields in a reply, without what they hold. Only switches and
/// the numbers that stand for a type of device are shown.
struct FieldOutline {
    private static let shownNumbers: Set<String> = ["dev_cat", "dev_family"]

    /// By path, then by type.
    private var fields: [String: [String: Set<String>]] = [:]

    mutating func add(_ value: JSONValue) { add(value, at: "", name: "") }

    var lines: [String] {
        fields.sorted { $0.key < $1.key }.map { path, types in
            path + ": " + types.sorted { $0.key < $1.key }.map { type, values in
                // By size, so that 9 comes before 44.
                values.isEmpty ? type : "\(type) (\(values.sorted { ($0.count, $0) < ($1.count, $1) }.joined(separator: ", ")))"
            }.joined(separator: ", ")
        }
    }

    private mutating func add(_ value: JSONValue, at path: String, name: String) {
        func note(_ type: String, _ shown: String? = nil) { fields[path, default: [:]][type, default: []].formUnion(shown.map { [$0] } ?? []) }
        switch value {
        case .null: note("nothing")
        case .bool(let isOn): note("on or off", isOn ? "on" : "off")
        case .number(let number): note("number", Self.shownNumbers.contains(name) ? Int(exactly: number).map(String.init) : nil)
        case .string(let text): note(Double(text) == nil ? "text" : "number written as text")
        case .array(let items):
            if items.isEmpty { note("empty list") }
            for item in items { add(item, at: path + "[]", name: name) }
        case .object(let object):
            if object.isEmpty { note("empty") }
            for (key, value) in object {
                let name = Self.isFieldName(key) ? key : "(hidden name)"
                add(value, at: path.isEmpty ? name : path + "." + name, name: name)
            }
        }
    }

    /// Some replies use an address, an ID or a person's words as the name of a field.
    private static func isFieldName(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, first.value < 128, first.properties.isAlphabetic || first == "_", key.count <= 60 else { return false }
        let isPlain = key.unicodeScalars.allSatisfy { $0.value < 128 && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "_") }
        return isPlain && !(key.count >= 8 && key.allSatisfy(\.isHexDigit))
    }
}
