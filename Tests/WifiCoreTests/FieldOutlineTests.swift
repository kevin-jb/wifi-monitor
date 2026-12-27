import XCTest
@testable import WifiCore

final class FieldOutlineTests: XCTestCase {
    private func outline(_ json: String) throws -> [String] {
        var outline = FieldOutline()
        outline.add(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
        return outline.lines
    }

    func testNamesAndTypesOnly() throws {
        XCTAssertEqual(try outline(#"{"data":[{"name":"Home","enabled":true,"x_passphrase":"secret","min_rssi":-77},{"enabled":false,"bands":[2.4,5],"empty":[],"port":"443","gone":null}]}"#), [
            "data[].bands[]: number",
            "data[].empty: empty list",
            "data[].enabled: on or off (on, off)",
            "data[].gone: nothing",
            "data[].min_rssi: number",
            "data[].name: text",
            "data[].port: number written as text",
            "data[].x_passphrase: text",
        ])
    }

    func testDeviceTypeNumbersAreShown() throws {
        XCTAssertEqual(try outline(#"[{"dev_cat":44,"dev_family":9,"rssi":-60},{"dev_cat":1},{"dev_cat":44},{"dev_cat":"5E:C2"}]"#), [
            "[].dev_cat: number (1, 44), text",
            "[].dev_family: number (9)",
            "[].rssi: number",
        ])
    }

    /// Some replies use an address, an ID or a name as the name of a field.
    func testFieldNamesThatAreData() throws {
        let lines = try outline(#"{"a":{"5e:c2:e7:00:10:02":{"up":true},"192.168.1.7":{"up":false},"64f0c1deadbeef0123456789":{"up":true},"Kim's phone":{"up":true},"5EC2E7001002":{"up":true},"deadbeefcafe":{"up":true}}}"#)
        XCTAssertEqual(lines, ["a.(hidden name).up: on or off (on, off)"])
    }
}
