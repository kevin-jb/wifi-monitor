import XCTest
@testable import WifiCore

final class ConnectorHelpTests: XCTestCase {
    func testTextForBothApps() throws {
        for path in ["/Applications/WiFi Monitor.app/Contents/Helpers/WifiConnector", #"/Users/a "b" \c/WifiConnector"#] {
            let config = try JSONDecoder().decode(JSONValue.self, from: Data(ConnectorHelp.claude(helper: path).utf8))
            XCTAssertEqual(config["mcpServers"]["wifi-monitor"]["command"].string, path)
        }
        XCTAssertEqual(ConnectorHelp.chatGPT(helper: "/A B/C"), "[mcp_servers.wifi-monitor]\ncommand = \"/A B/C\"")
    }
}
