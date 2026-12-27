import Foundation

/// Where the Mac stands to measure. Another corner of the same room can already differ, so
/// measurements, scores and comparisons all belong to a spot.
public struct Spot: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    /// Only shown if the room has other spots too. Empty for a room that never had any.
    public var name: String

    public init(id: UUID = UUID(), name: String = "") {
        self.id = id
        self.name = name
    }
}

public struct Room: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Never empty.
    public var spots: [Spot]

    /// The first spot has the room's own ID, as in data from before there were spots.
    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
        spots = [Spot(id: id)]
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        let saved = try c.decodeIfPresent([Spot].self, forKey: .spots) ?? []
        spots = saved.isEmpty ? [Spot(id: id)] : saved
    }

    public var places: [Place] {
        spots.map { Place(id: $0.id, roomID: id, roomName: name, name: spots.count == 1 ? name : "\(name) (\($0.name))") }
    }
}

/// A spot together with its room, which is what the rules work with.
public struct Place: Identifiable, Equatable, Hashable, Sendable {
    /// The spot's.
    public var id: UUID
    public var roomID: UUID
    public var roomName: String
    /// "Kitchen", or "Kitchen (Table)" if the kitchen has several spots.
    public var name: String

    /// The rooms of these places, each once.
    static func roomNames(_ places: [Place]) -> [String] {
        var seen = Set<UUID>()
        return places.filter { seen.insert($0.roomID).inserted }.map(\.roomName)
    }
}

extension Array where Element == Issue {
    /// Suggestions are saved as text, so new names have to be written into them.
    public mutating func follow(from old: [Room], to new: [Room]) {
        let now = Dictionary(new.flatMap(\.places).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for before in old.flatMap(\.places) {
            guard let after = now[before.id], after != before else { continue }
            for index in indices {
                self[index].renamePlace(before.id, from: before.name, to: after.name)
                // Lists name the room without the spot.
                if before.roomName != before.name { self[index].renamePlace(before.id, from: before.roomName, to: after.roomName) }
            }
        }
    }
}
