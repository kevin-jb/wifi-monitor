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
        let isOnly = spots.count == 1
        return spots.map { Place(id: $0.id, roomID: id, roomName: name, spotName: isOnly ? "" : $0.name, name: isOnly ? name : "\(name) (\($0.name))") }
    }

    /// A name has to tell the spot apart from the room's others.
    func hasFreeName(_ name: String, for spot: UUID? = nil) -> Bool {
        !name.isEmpty && !spots.contains { $0.id != spot && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}

/// A spot together with its room, which is what the rules work with.
public struct Place: Identifiable, Equatable, Hashable, Sendable {
    /// The spot's.
    public var id: UUID
    public var roomID: UUID
    public var roomName: String
    /// Empty if it's the room's only one.
    public var spotName: String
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

/// Changes of rooms and spots. Those that need a name return false if it's missing or taken.
extension SavedData {
    @discardableResult
    public mutating func renameRoom(_ id: UUID, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = rooms.firstIndex(where: { $0.id == id }) else { return false }
        changeRooms { $0[index].name = name }
        return true
    }

    /// `first` names the spot the room already has, where its measurements so far were made.
    /// It's only needed for the second spot.
    @discardableResult
    public mutating func addSpot(_ name: String, to room: UUID, first: String = "") -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), first = first.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = rooms.firstIndex(where: { $0.id == room }) else { return false }
        var changed = rooms[index]
        if changed.spots.count == 1 {
            guard !first.isEmpty else { return false }
            changed.spots[0].name = first
        }
        guard changed.hasFreeName(name) else { return false }
        changed.spots.append(Spot(name: name))
        changeRooms { $0[index] = changed }
        return true
    }

    @discardableResult
    public mutating func renameSpot(_ id: UUID, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let room = rooms.firstIndex(where: { $0.spots.contains { $0.id == id } }), rooms[room].hasFreeName(name, for: id),
              let spot = rooms[room].spots.firstIndex(where: { $0.id == id }) else { return false }
        changeRooms { $0[room].spots[spot].name = name }
        return true
    }

    /// Also deletes its measurements. A room's last spot stays.
    public mutating func deleteSpot(_ id: UUID) {
        guard let room = rooms.firstIndex(where: { $0.spots.contains { $0.id == id } }), rooms[room].spots.count > 1 else { return }
        changeRooms { $0[room].spots.removeAll { $0.id == id } }
        forget([id])
    }

    public mutating func deleteRoom(_ id: UUID) {
        guard let room = rooms.first(where: { $0.id == id }) else { return }
        rooms.removeAll { $0.id == id }
        forget(Set(room.spots.map(\.id)))
    }

    private mutating func changeRooms(_ change: (inout [Room]) -> Void) {
        let old = rooms
        change(&rooms)
        issues.follow(from: old, to: rooms)
    }

    private mutating func forget(_ spots: Set<UUID>) {
        measurements.removeAll { spots.contains($0.spotID) }
        // Those about other places too stay.
        let left = Set(places.map(\.id))
        issues.removeAll { !$0.spotIDs.isEmpty && $0.spotIDs.isDisjoint(with: left) }
    }
}
