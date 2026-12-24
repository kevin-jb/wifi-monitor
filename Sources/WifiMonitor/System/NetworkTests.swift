import Foundation
import WifiCore

/// Latency and speed tests, all pinned to the Wi-Fi interface so that a connected
/// Ethernet cable doesn't hide a Wi-Fi problem.
enum NetworkTests {
    static let internetHost = "1.1.1.1"

    static func ping(_ host: String, interface: String, count: Int) async throws -> PingResult? {
        let data = try await CommandRunner.output(
            "/sbin/ping", ["-n", "-b", interface, "-c", "\(count)", "-i", "0.2", "-W", "1000", host],
            timeout: Double(count) * 0.2 + 10)
        return PingParser.parse(String(decoding: data, as: UTF8.self), host: host)
    }

    static func probe(_ host: String?, interface: String) async -> Probe {
        guard let host, let data = try? await CommandRunner.output(
            "/sbin/ping", ["-n", "-b", interface, "-c", "1", "-W", "900", host], timeout: 3),
            let result = PingParser.parse(String(decoding: data, as: UTF8.self), host: host)
        else { return .notRun }
        return result.timesMs.first.map { .reply(ms: $0) } ?? .lost
    }

    /// Apple's own speed test. Moves real data, often several hundred megabytes on
    /// a fast connection.
    static func speed(interface: String) async throws -> SpeedResult? {
        let data = try await CommandRunner.output("/usr/bin/networkQuality", ["-c", "-I", interface], timeout: 60)
        return NetworkQualityParser.parse(data)
    }
}
