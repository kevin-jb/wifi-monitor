import XCTest
@testable import WifiCore

final class HomeFileTests: XCTestCase {
    private var folder: URL!
    private var store: Store { Store(folder: folder) }
    private var file: URL { folder.appendingPathComponent("home.json") }

    override func setUpWithError() throws { folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testTheFormSurvivesSaving() throws {
        XCTAssertEqual(try store.loadHome(), HomeFile())
        var home = HomeFile()
        home.profile = DemoData.home(DemoData.data().rooms)
        home.hidesNames = true
        home.lastPackage = 4
        home.lastScan = 2
        try store.save(home)
        XCTAssertEqual(try store.loadHome(), home)
    }

    func testAFileFromANewerVersionStaysAsItIs() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let newer = Data(#"{"version":99,"profile":"something else"}"#.utf8)
        try newer.write(to: file)
        XCTAssertThrowsError(try store.loadHome()) { XCTAssertEqual($0 as? HomeFile.Unreadable, .newerVersion) }
        XCTAssertThrowsError(try store.save(HomeFile()))
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }

    func testAFileFromTheFirstVersionOpens() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let profile = String(decoding: try JSONEncoder().encode(HomeProfile()), as: UTF8.self)
        try Data("{\"version\":1,\"profile\":\(profile)}".utf8).write(to: file)
        XCTAssertEqual(try store.loadHome(), HomeFile())
    }

    func testADamagedFileStaysAsItIs() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: file)
        XCTAssertThrowsError(try store.loadHome())
        XCTAssertThrowsError(try store.save(HomeFile()))
        XCTAssertEqual(try Data(contentsOf: file), Data("{".utf8))
    }

    func testFactsAboutADeletedRoomAreRemoved() {
        var data = DemoData.data()
        var home = DemoData.home(data.rooms)
        let before = home
        home.keepOnly(data.rooms)
        XCTAssertEqual(home, before)
        // The living room with the router, and the office with a problem.
        data.rooms.removeAll { [before.routerRoom, before.problems[0].rooms[0]].contains($0.id) }
        home.keepOnly(data.rooms)
        XCTAssertNil(home.routerRoom)
        XCTAssertEqual(Set(home.rooms.keys), Set(data.rooms.map(\.id)))
        XCTAssertEqual(home.problems.map(\.rooms.count), [0, 1])
        XCTAssertEqual(home.problems.map(\.text), before.problems.map(\.text))
    }

    func testAccessPointModelsFromUniFi() {
        var home = HomeProfile()
        let one = AccessPoint(id: "1", name: "A", model: "U6 Pro"), two = AccessPoint(id: "2", name: "B", model: "U6 Mesh"), three = AccessPoint(id: "3", name: "C", model: "U6 Pro")
        home.fillAccessPointModels(from: [AccessPoint(id: "0", name: "D")])
        XCTAssertEqual(home.accessPointModels, "")
        home.fillAccessPointModels(from: [one, two, three])
        XCTAssertEqual(home.accessPointModels, "U6 Mesh, 2 U6 Pro")
        // What you typed stays.
        home.accessPointModels = "Mine"
        home.fillAccessPointModels(from: [one])
        XCTAssertEqual(home.accessPointModels, "Mine")
    }

    func testTypedNumbers() {
        for (text, number) in [("140", 140), (" 1.5 ", 1.5), ("1,5", 1.5), ("1,200", 1200), ("1.200", 1200), ("1,200.5", 1200.5), ("1.200,5", 1200.5), ("0,125", 0.125)] {
            XCTAssertEqual(TypedNumber.value(text), number, text)
        }
        for text in ["", "a", "-3", "0", "1,2,3", "1e5", "12 m", "inf", "nan"] { XCTAssertNil(TypedNumber.value(text), text) }
        for (number, text) in [(140, "140"), (1.5, "1.5"), (139.35, "139.4"), (1200, "1200"), (1500.0000001, "1500")] { XCTAssertEqual(TypedNumber.text(number), text) }
        XCTAssertEqual(TypedNumber.text(nil), "")
    }

    func testSquareFeet() {
        XCTAssertEqual(AreaUnit.squareFeet.squareMetres(1500), 139.35, accuracy: 0.01)
        XCTAssertEqual(TypedNumber.text(AreaUnit.squareFeet.shown(squareMetres: AreaUnit.squareFeet.squareMetres(1500))), "1500")
        XCTAssertEqual(AreaUnit.squareMetres.squareMetres(140), 140)
    }
}
