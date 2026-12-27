import Foundation

/// Every record of a package by its ID, whatever kind it is. This reads the saved bytes, so
/// it works for packages of any version.
public struct PackageRecords: Equatable, Sendable {
    private var records: [String: [String: JSONValue]] = [:]

    public init(json: Data) {
        guard let package = try? JSONDecoder().decode(JSONValue.self, from: json) else { return }
        collect(package)
    }

    public subscript(id: String) -> [String: JSONValue]? { records[id] }

    /// All of them, such as m-2 before m-10.
    var ids: [String] { records.keys.sorted { $0.compare($1, options: .numeric) == .orderedAscending } }

    /// The IDs that aren't in the package, in the same order. An AI may have made them up.
    public func unknown(in ids: [String]) -> [String] { ids.filter { records[$0] == nil && !$0.hasPrefix("package-") } }

    private mutating func collect(_ value: JSONValue) {
        switch value {
        case .object(let fields):
            if case .string(let id)? = fields["id"] { records[id] = fields }
            for field in fields.values { collect(field) }
        case .array(let items): for item in items { collect(item) }
        default: break
        }
    }
}
