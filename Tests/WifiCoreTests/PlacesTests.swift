import XCTest
@testable import WifiCore

final class PlacesTests: XCTestCase {
    private var data = SavedData()
    private let kitchen = 1, bedroom = 3

    override func setUp() {
        data = DemoData.data()
        // Each test adds its own spots.
        let extra = Set(data.rooms.flatMap { $0.spots.dropFirst().map(\.id) })
        data.measurements.removeAll { extra.contains($0.spotID) }
        for index in data.rooms.indices {
            data.rooms[index].spots = [Spot(id: data.rooms[index].id)]
        }
    }

    private func diagnosis(_ rooms: [Room]) -> Diagnosis {
        Diagnosis(rooms: RoomSummary.latest(rooms: rooms, measurements: data.measurements), allRooms: rooms, unifi: DemoData.snapshot)
    }
    private func text(_ finding: Finding) -> String { finding.title + " | " + finding.evidence }
    private func fresh(_ rooms: [Room]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: diagnosis(rooms).findings().map { ($0.id, text($0)) })
    }
    private func saved(_ issues: [Issue]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: issues.states(tests: []).map { ($0.id, text($0.finding)) })
    }

    /// Repeats a room's measurements at a new spot, `weaker` by that many dB.
    private func addSpot(_ name: String, to room: Int, first: String, weaker: Int = 0) -> UUID {
        let spot = Spot(name: name)
        for var copy in data.measurements where copy.spotID == data.rooms[room].spots[0].id {
            copy.id = UUID()
            copy.spotID = spot.id
            for index in copy.samples.indices { copy.samples[index].rssi -= weaker }
            for index in copy.heard.indices where copy.heard[index].ssid == DemoData.ssid { copy.heard[index].rssi -= weaker }
            data.measurements.append(copy)
        }
        data.rooms[room].spots[0].name = first
        data.rooms[room].spots.append(spot)
        return spot.id
    }

    // MARK: Saved data

    /// As versions before 0.5 saved it.
    private func oldFile(_ data: SavedData) throws -> Data {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
        json["rooms"] = try XCTUnwrap(json["rooms"] as? [[String: Any]]).map { $0.filter { $0.key != "spots" } }
        return try JSONSerialization.data(withJSONObject: json)
    }

    func testRoomsSavedBeforeSpotsKeepTheirHistory() throws {
        let old = try oldFile(data)
        let read = try JSONDecoder().decode(SavedData.self, from: old)
        XCTAssertEqual(read, data)
        XCTAssertEqual(read.rooms.map { $0.spots.map(\.id) }, data.rooms.map { [$0.id] })
        XCTAssertEqual(read.rooms.flatMap(\.places).map(\.name), ["Living room", "Kitchen", "Office", "Bedroom", "Garage"])
    }

    /// Recordings are large, so they aren't rewritten and keep the key they always had.
    func testTheSavedKeysStay() throws {
        let walk = DemoData.walk(rooms: data.rooms)
        let json = String(decoding: try JSONEncoder().encode(walk), as: UTF8.self) + String(decoding: try JSONEncoder().encode(data.measurements), as: UTF8.self)
            + String(decoding: try JSONEncoder().encode(diagnosis(data.rooms).findings()), as: UTF8.self)
        XCTAssertTrue(json.contains("\"roomID\""))
        XCTAssertTrue(json.contains("\"roomIDs\""))
        XCTAssertFalse(json.contains("spotID"))
        XCTAssertEqual(try JSONDecoder().decode(Recording.self, from: JSONEncoder().encode(walk)), walk)
    }

    func testTheOldFileIsKeptOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("data.json"), copy = folder.appendingPathComponent("data-0.4.json")
        let old = try oldFile(data)
        try old.write(to: file)
        let store = Store(folder: folder)
        XCTAssertEqual(try store.load(), data)
        XCTAssertEqual(try Data(contentsOf: copy), old)

        // Data that already has spots makes no copy, and an earlier copy is never replaced.
        try store.save(data)
        _ = try store.load()
        try oldFile(SavedData(rooms: [Room(name: "Other")])).write(to: file)
        _ = try store.load()
        XCTAssertEqual(try Data(contentsOf: copy), old)
        try FileManager.default.removeItem(at: copy)
        try store.save(data)
        _ = try store.load()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    // MARK: Names

    func testNames() {
        var room = Room(name: "Kitchen")
        XCTAssertEqual(room.places.map(\.name), ["Kitchen"])
        room.spots[0].name = "Table"
        // A name only shows once there's something to tell apart.
        XCTAssertEqual(room.places.map(\.name), ["Kitchen"])
        room.spots.append(Spot(name: "Balcony door"))
        XCTAssertEqual(room.places.map(\.name), ["Kitchen (Table)", "Kitchen (Balcony door)"])
        XCTAssertEqual(room.places.map(\.roomID), [room.id, room.id])
    }

    // MARK: Rules

    func testOnlyTheWeakSpotIsFlagged() {
        let door = addSpot("Balcony door", to: kitchen, first: "Table", weaker: 14)
        let found = diagnosis(data.rooms).findings().filter { $0.spotIDs.contains(door) || $0.spotIDs.contains(data.rooms[kitchen].id) }
        XCTAssertEqual(found.map(\.title), ["Kitchen (Balcony door): weak signal"])
        XCTAssertEqual(found.first?.spotIDs, [door])
        let scores = RoomSummary.latest(rooms: data.rooms, measurements: data.measurements).filter { $0.place.roomID == data.rooms[kitchen].id }.map(\.score)
        XCTAssertEqual(scores, [96, 55])
    }

    func testAComparisonNeverMixesSpots() {
        let door = addSpot("Balcony door", to: kitchen, first: "Table")
        let change = Date().addingTimeInterval(-86_400)
        // The table was only measured before the change.
        let table = data.rooms[kitchen].id
        data.measurements.removeAll { $0.spotID == table && $0.date > change }
        let compared = RoomComparison.around(change, rooms: data.rooms, measurements: data.measurements, tests: [])
        XCTAssertTrue(compared.contains { $0.id == door && $0.place.name == "Kitchen (Balcony door)" })
        XCTAssertFalse(compared.contains { $0.id == table })
    }

    func testAListNamesEachRoomOnce() throws {
        let desk = addSpot("Desk", to: bedroom, first: "Bed")
        let crowded = try XCTUnwrap(diagnosis(data.rooms).findings().first { $0.topic == .crowded })
        XCTAssertTrue(crowded.evidence.hasSuffix("overlap it in Bedroom and Garage."), crowded.evidence)
        XCTAssertEqual(crowded.spotIDs, [data.rooms[bedroom].id, desk, data.rooms[4].id])
    }

    // MARK: Saved suggestions

    func testSuggestionsFollowEveryNewName() {
        _ = addSpot("Balcony door", to: kitchen, first: "Table", weaker: 14)
        _ = addSpot("Desk", to: bedroom, first: "Bed")
        var issues: [Issue] = [], rooms = data.rooms
        issues.record(diagnosis(rooms))
        XCTAssertEqual(saved(issues), fresh(rooms))
        let steps: [(String, (inout [Room]) -> Void)] = [
            ("spot", { $0[1].spots[1].name = "Window" }),
            ("room", { $0[1].name = "Diner" }),
            ("room in a list", { $0[3].name = "Guest room" }),
            // The access point in the office is called Office too, and keeps that name.
            ("room named like an access point", { $0[2].name = "Study" }),
            ("a second spot", { $0[2].spots[0].name = "Desk"; $0[2].spots.append(Spot(name: "Shelf")) }),
            ("one spot left", { $0[2].spots.removeLast() }),
        ]
        for (name, change) in steps {
            let old = rooms
            change(&rooms)
            issues.follow(from: old, to: rooms)
            XCTAssertEqual(saved(issues), fresh(rooms), name)
        }
    }

    // MARK: Changing rooms

    private func recorded() -> SavedData {
        var saved = data
        saved.issues.record(diagnosis(saved.rooms))
        return saved
    }

    func testAddingASpot() throws {
        var saved = recorded()
        let office = saved.rooms[2]
        XCTAssertFalse(saved.addSpot(" ", to: office.id, first: "Desk"), "a spot needs a name")
        XCTAssertFalse(saved.addSpot("desk ", to: office.id, first: "Desk"), "and one of its own")
        XCTAssertFalse(saved.addSpot("Shelf", to: office.id, first: ""), "the first one too, now that there are two")
        XCTAssertFalse(saved.addSpot("Shelf", to: UUID(), first: "Desk"))
        XCTAssertEqual(saved.rooms, data.rooms)

        XCTAssertTrue(saved.addSpot(" Shelf ", to: office.id, first: "Desk"))
        XCTAssertEqual(saved.rooms[2].places.map(\.name), ["Office (Desk)", "Office (Shelf)"])
        XCTAssertEqual(saved.rooms[2].places.map(\.spotName), ["Desk", "Shelf"])
        XCTAssertTrue(self.saved(saved.issues).values.contains { $0.hasPrefix("Office (Desk): your Mac is on the wrong access point") })
        // The first one keeps its name from now on.
        XCTAssertTrue(saved.addSpot("Window", to: office.id))
        XCTAssertEqual(saved.rooms[2].spots.map(\.name), ["Desk", "Shelf", "Window"])
    }

    func testRenaming() {
        var saved = recorded()
        let office = saved.rooms[2]
        XCTAssertTrue(saved.renameRoom(office.id, to: " Study "))
        XCTAssertFalse(saved.renameRoom(office.id, to: "\n"))
        XCTAssertEqual(saved.rooms[2].name, "Study")
        XCTAssertTrue(saved.addSpot("Shelf", to: office.id, first: "Desk"))
        XCTAssertFalse(saved.renameSpot(office.id, to: "shelf"))
        XCTAssertTrue(saved.renameSpot(office.id, to: "desk"), "only its own name may differ in case")
        XCTAssertEqual(self.saved(saved.issues), fresh(saved.rooms))
    }

    func testDeletingASpotKeepsTheRest() {
        let door = addSpot("Balcony door", to: kitchen, first: "Table", weaker: 14)
        var saved = recorded()
        let table = saved.rooms[kitchen].id, before = saved.measurements.count
        saved.deleteSpot(door)
        XCTAssertEqual(saved.places.map(\.name), ["Living room", "Kitchen", "Office", "Bedroom", "Garage"])
        XCTAssertEqual(saved.measurements.count, before - 2)
        XCTAssertFalse(saved.issues.contains { $0.spotIDs == [door] })
        XCTAssertEqual(self.saved(saved.issues), fresh(saved.rooms))
        // The last one goes only with its room.
        saved.deleteSpot(table)
        XCTAssertEqual(saved.rooms[kitchen].spots.map(\.id), [table])
        saved.deleteRoom(table)
        XCTAssertFalse(saved.rooms.contains { $0.id == table })
        XCTAssertFalse(saved.measurements.contains { $0.spotID == table })
    }

    func testARoomIsAsGoodAsItsLowestSpot() {
        let door = addSpot("Balcony door", to: kitchen, first: "Table", weaker: 14)
        let all = RoomSummary.latest(rooms: data.rooms, measurements: data.measurements)
        XCTAssertEqual(RoomSummary.lowest(of: data.rooms[kitchen], in: all)?.id, door)
        XCTAssertNil(RoomSummary.lowest(of: Room(name: "New"), in: all))
    }
}
