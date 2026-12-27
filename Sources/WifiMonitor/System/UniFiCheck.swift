import Foundation
import WifiCore

/// `--check-unifi`: prints which fields the saved key can read, then quits. It uses the app's
/// own connection, so the key stays in the keychain and the console's certificate is checked.
@MainActor enum UniFiCheck {
    static func run() async -> Int32 {
        let route = ConsoleRoute.saved, defaults = UserDefaults.standard
        guard let key = Keychain.read(route) else { return fail("Connect UniFi in the app first, then try again.") }
        let transport = route == .cloud ? .cloud() : ConsoleTransport(trustedFingerprint: defaults.string(forKey: "consoleFingerprint"))
        defer { transport.close() }
        do {
            let client: UniFiClient
            switch route {
            case .local: client = try UniFiClient(address: ConsoleRoute.savedAddress, apiKey: key, transport: transport)
            case .cloud:
                guard let console = defaults.string(forKey: "cloudConsoleID") else { return fail("Choose your console on the app's UniFi page first, then try again.") }
                client = UniFiClient(cloudConsole: console, apiKey: key, transport: transport)
            }
            print("""
            What your UniFi key can read, \(route == .cloud ? "through UniFi's cloud" : "directly from your console").
            Only names and types of fields, whether switches are on, and numbers for types of device.
            Read it before you share it.

            """)
            print(try await client.check())
            return 0
        } catch { return fail(error.localizedDescription) }
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 1
    }
}
