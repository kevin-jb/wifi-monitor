import Foundation
import WifiCore

/// Latency and speed tests, all pinned to the Wi-Fi interface so that a connected
/// Ethernet cable doesn't hide a Wi-Fi problem.
enum NetworkTests {
    static let internetHost = "1.1.1.1"
    /// Run by someone else (Quad9), so that both rarely have trouble at once.
    static let secondInternetHost = "9.9.9.9"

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

    /// Whether a web server can be reached, for networks that block pings. Takes up to two seconds.
    static func web(interface: String) async -> Probe {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var result = Probe.notRun
                for host in [internetHost, secondInternetHost] where result.ms == nil { result = connect(host, port: 443, interface: interface) }
                continuation.resume(returning: result)
            }
        }
    }

    /// Opens and closes a TCP connection. A plain socket, because it can be tied to the
    /// interface and can't wait longer than it's told to.
    private static func connect(_ host: String, port: UInt16, interface: String) -> Probe {
        var index = if_nametoindex(interface)
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard socket >= 0 else { return .notRun }
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard index != 0, inet_pton(AF_INET, host, &address.sin_addr) == 1, fcntl(socket, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(socket, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout.size(ofValue: index))) == 0
        else { return .notRun }

        let began = ContinuousClock.now
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if status != 0 {
            var waiting = pollfd(fd: socket, events: Int16(POLLOUT), revents: 0)
            var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
            guard errno == EINPROGRESS, poll(&waiting, 1, 1000) == 1,
                  getsockopt(socket, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else { return .lost }
        }
        return .reply(ms: (ContinuousClock.now - began) / .milliseconds(1))
    }

    /// Looks up a name through the DNS servers of the Wi-Fi network. If the first one fails
    /// all are asked together, the first again because a lost packet is no failure, so that
    /// this never takes more than about two seconds.
    static func lookup(_ route: Route, interface: String) async -> Probe {
        // They come from the network, so make sure that they are addresses and not options.
        let servers = route.dnsServers.filter { isIPv4($0) || isIPv6($0, interface: interface) }
        guard let first = servers.first else { return .notRun }
        var results = [await ask(first, route)]
        if results[0].ms == nil {
            results += await withTaskGroup(of: Probe.self) { group in
                for server in servers { group.addTask { await ask(server, route) } }
                return await group.reduce(into: []) { $0.append($1) }
            }
        }
        return results.first { $0.ms != nil } ?? (results.contains(.lost) ? .lost : .notRun)
    }

    private static func ask(_ server: String, _ route: Route) async -> Probe {
        var source: [String] = []
        if isIPv4(server) {
            guard let localIP = route.localIP, isIPv4(localIP) else { return .notRun }
            source = ["-b", localIP]
        }
        guard let data = try? await CommandRunner.output(
            "/usr/bin/dig", source + ["@" + server, "+time=1", "+tries=1", "+noall", "+comments", "+stats", "apple.com"], timeout: 2) else { return .notRun }
        return DigParser.parse(String(decoding: data, as: UTF8.self))
    }

    private static func isIPv4(_ text: String) -> Bool {
        var address = in_addr()
        return inet_pton(AF_INET, text, &address) == 1
    }

    /// Addresses that are only valid on one network name their interface, as in "fe80::1%en0".
    private static func isIPv6(_ text: String, interface: String) -> Bool {
        var address = in6_addr()
        return inet_pton(AF_INET6, text.hasSuffix("%" + interface) ? String(text.dropLast(interface.count + 1)) : text, &address) == 1
    }

    /// Apple's own speed test. Moves real data, often several hundred megabytes on
    /// a fast connection.
    static func speed(interface: String) async throws -> SpeedResult? {
        let data = try await CommandRunner.output("/usr/bin/networkQuality", ["-c", "-I", interface], timeout: 60)
        return NetworkQualityParser.parse(data)
    }
}
