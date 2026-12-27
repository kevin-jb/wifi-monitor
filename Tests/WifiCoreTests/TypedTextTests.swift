import XCTest
@testable import WifiCore

final class TypedTextTests: XCTestCase {
    private let names = ShareNames(directory: APDirectory(), addresses: ["02:00:00:00:10:02"])

    private func cleaner(own: Set<String> = ["Villa 12"], others: Set<String> = ["FritzBox Smith", "Office", "TV"], keep: Set<String> = ["Office"],
                         hidden: [String: String] = [:]) -> TypedText {
        TypedText(names: names, ownNetworks: own, otherNetworks: others, keep: keep, hidden: hidden)
    }

    func testAddresses() {
        for (text, clean) in [
            ("Set DNS to 1.1.1.1, then 192.168.1.20.", "Set DNS to an IP address, then an IP address."),
            ("AP 02:0A:0b:00:10:02 or 02-0a-0b-00-10-02", "AP a hardware address or a hardware address"),
            ("020a0b001002 and 020a.0b00.1002", "a hardware address and a hardware address"),
            ("fe80::1c2:3ff%en0, 2001:db8::1, 2001:db8:0:0:0:0:0:1", "an IP address, an IP address, an IP address"),
            // Times, versions and plain numbers are no addresses.
            ("At 10:41:07 or 12:30, version 7.1.68, 100000000000 bytes, call +49 30 1234567", "At 10:41:07 or 12:30, version 7.1.68, 100000000000 bytes, call +49 30 1234567"),
            ("Moved AP …00:10:02 away", "Moved Access point A away"),
        ] {
            XCTAssertEqual(cleaner().long(text).text, clean)
            XCTAssertEqual(cleaner().short(text).text, clean)
        }
    }

    func testNetworkNames() {
        let text = "Villa 12 is slow, FritzBox Smith is close, Villa 123 isn't. The Office TV stutters."
        // Office is a room too, and TV is too short to tell anyone anything.
        XCTAssertEqual(cleaner().long(text).text, "Home network is slow, a neighbour's network is close, Villa 123 isn't. The Office TV stutters.")
        XCTAssertEqual(cleaner().long(text).replaced, [.init(old: "Villa 12", new: "Home network"), .init(old: "FritzBox Smith", new: "a neighbour's network")])
        // A short field is a name itself.
        XCTAssertEqual(cleaner().short("Villa 12").text, "Villa 12")
    }

    func testWhatWasPutInIsNeverReplacedAgain() {
        XCTAssertEqual(cleaner(own: ["Home"], others: ["network", "a.*b"], keep: []).long("Home a.*b axxb").text, "Home network a neighbour's network axxb")
    }

    func testNamesYouWantHidden() {
        let hidden = cleaner(hidden: ["Emma's room": "Room 2", "Garage": "Room 5"])
        XCTAssertEqual(hidden.long("No Wi-Fi in the garage or Emma's room").text, "No Wi-Fi in the Room 5 or Room 2")
    }

    func testNotesInTheReport() throws {
        let data = DemoData.data()
        let rooms = RoomSummary.latest(rooms: data.rooms, measurements: data.measurements)
        var issues: [Issue] = []
        issues.record(Diagnosis(rooms: rooms))
        issues[0].fixes = [.init(date: Date(), note: "Demo Home now uses 192.168.1.2, Neighbour 1 is gone")]
        let text = Report.markdown(rooms: rooms, issues: issues.states(tests: []), recordings: [], directory: APDirectory())
        XCTAssertTrue(text.contains("What was changed: Home network now uses an IP address, a neighbour's network is gone"), text)
    }

    // MARK: Who is a neighbour

    func testYourOwnAccessPointsAreNoNeighbours() {
        let link = WifiSample(date: Date(), ssid: "Home", bssid: "02:00:00:00:10:02", rssi: -50, channel: 44, band: .ghz5)
        func heard(_ ssid: String?, _ bssid: String?) -> HeardNetwork { HeardNetwork(ssid: ssid, bssid: bssid, rssi: -60, channel: 44, band: .ghz5) }
        let all = [
            heard("Home", "02:00:00:00:20:02"), heard("Guests", "06:00:00:00:20:02"), heard("Guests", "06:00:00:00:10:02"),
            // Only its guest network was heard, but UniFi lists this one.
            heard("Guests", "06:00:00:00:30:02"),
            heard("Other", "0a:11:22:33:44:55"), heard(nil, "0a:11:22:33:44:66"), heard("Hidden from the app", nil),
        ]
        let known = APDirectory(snapshot: UniFiSnapshot(date: Date(), siteName: "", accessPoints: [AccessPoint(id: "3", name: "Attic", mac: "02:00:00:00:30:00")]))
        XCTAssertEqual(Diagnosis.neighbours(of: link, heard: all, directory: known).map(\.bssid), ["0a:11:22:33:44:55", "0a:11:22:33:44:66"])
    }

    func testEveryKindOfProblemHasItsRule() {
        let rules = Finding.Topic.allCases.map(\.rule)
        XCTAssertEqual(rules.count, 30)
        XCTAssertEqual(Set(rules).count, 30)
        for rule in rules { XCTAssertTrue(rule.hasSuffix(".") && rule.first!.isUppercase, rule) }
    }
}
