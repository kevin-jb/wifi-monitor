import Foundation

/// What to put into the settings of the Claude and ChatGPT apps.
public enum ConnectorHelp {
    static let name = "wifi-monitor"
    /// A first question that shows whether it works.
    public static let question = "Open my newest package in WiFi Monitor and tell me what to fix first."

    /// For `claude_desktop_config.json`.
    public static func claude(helper: String) -> String {
        """
        {
          "mcpServers": {
            "\(name)": {
              "command": \(quoted(helper))
            }
          }
        }
        """
    }

    /// For `config.toml`, whose quoted texts follow the same rules here.
    public static func chatGPT(helper: String) -> String {
        """
        [mcp_servers.\(name)]
        command = \(quoted(helper))
        """
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
