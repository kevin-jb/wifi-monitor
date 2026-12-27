import XCTest
@testable import WifiCore

final class SavedPackageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_782_000_000)
    private var folder: URL!
    private var store: Store { Store(folder: folder) }

    override func setUpWithError() throws { folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func make(_ number: Int, _ change: (inout PackageInput) -> Void = { _ in }) throws -> SavedPackage {
        var input = DemoData.input(now: now)
        input.number = number
        change(&input)
        return SavedPackage(number: number, draft: try PackageBuilder.build(input))
    }

    func testAPackageStaysAsItWas() throws {
        let first = try make(1)
        try store.save(first)
        // Another one with a renamed room, and an attempt to replace the first.
        let second = try make(2) { $0.data.rooms[0].name = "Lounge" }
        try store.save(second)
        XCTAssertThrowsError(try store.save(SavedPackage(number: 1, draft: second.draft)))
        let loaded = store.loadPackages()
        XCTAssertEqual(loaded.map(\.number), [2, 1])
        XCTAssertEqual(loaded[1].draft.json, first.draft.json)
        XCTAssertEqual(loaded[1].draft.package.rooms[0].name, "Living room")
        XCTAssertEqual(loaded[1].draft.ids, first.draft.ids)
        XCTAssertEqual(loaded[1].date(), now)
    }

    func testNumbersAreNeverUsedTwice() throws {
        XCTAssertEqual(store.nextPackage(after: 0), 1)
        try store.save(make(1))
        XCTAssertEqual(store.nextPackage(after: 0), 2)
        try store.save(make(2))
        try store.delete(package: 2)
        XCTAssertEqual(store.loadPackages().map(\.number), [1])
        XCTAssertEqual(store.nextPackage(after: 2), 3)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path + "/packages").sorted(), ["1.ids.json", "1.json"])
    }

    func testDamagedFilesAreSkippedAndKept() throws {
        try store.save(make(1))
        try store.save(make(2))
        let packages = folder.appendingPathComponent("packages")
        try Data("{".utf8).write(to: packages.appendingPathComponent("2.json"))
        try Data("{".utf8).write(to: packages.appendingPathComponent("1.ids.json"))
        XCTAssertEqual(store.loadPackages().map(\.number), [1])
        XCTAssertEqual(store.loadPackages()[0].draft.ids, [:])
        XCTAssertEqual(store.nextPackage(after: 0), 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: packages.appendingPathComponent("2.json").path))
    }

    func testKindsThatWereNotInTheLastOne() throws {
        let first = try make(1) { $0.unifi = []; $0.home = HomeProfile() }, second = try make(2)
        XCTAssertEqual(first.newKinds(in: second.draft.package), ["home", "limits", "problems", "UniFi readings", "Wi-Fi settings", "other devices"])
        XCTAssertEqual(second.newKinds(in: first.draft.package), [])
    }
}
