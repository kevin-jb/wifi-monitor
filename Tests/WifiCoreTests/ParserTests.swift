import XCTest
@testable import WifiCore

final class ParserTests: XCTestCase {
    func testPingWithLossAndDuplicates() throws {
        let output = """
        PING 192.168.1.1 (192.168.1.1): 56 data bytes
        64 bytes from 192.168.1.1: icmp_seq=0 ttl=64 time=3.500 ms
        Request timeout for icmp_seq 1
        64 bytes from 192.168.1.1: icmp_seq=2 ttl=64 time=10.5 ms
        64 bytes from 192.168.1.1: icmp_seq=2 ttl=64 time=99.0 ms (DUP!)
        64 bytes from 192.168.1.1: icmp_seq=3 ttl=64 time=4.500 ms

        --- 192.168.1.1 ping statistics ---
        4 packets transmitted, 3 packets received, 25.0% packet loss
        round-trip min/avg/max/stddev = 3.500/6.167/10.500/3.091 ms
        """
        let result = try XCTUnwrap(PingParser.parse(output, host: "192.168.1.1"))
        XCTAssertEqual(result.timesMs, [3.5, 10.5, 4.5])
        XCTAssertEqual(result.lossPercent, 25)
        XCTAssertEqual(result.medianMs, 4.5)
        XCTAssertEqual(try XCTUnwrap(result.jitterMs), 6.5, accuracy: 0.001)
    }

    func testPingTotalLossIsAResultButNoSummaryIsNot() throws {
        let lost = "PING 10.0.0.1 (10.0.0.1): 56 data bytes\n\n--- 10.0.0.1 ping statistics ---\n5 packets transmitted, 0 packets received, 100.0% packet loss\n"
        XCTAssertEqual(PingParser.parse(lost, host: "10.0.0.1")?.lossPercent, 100)
        XCTAssertNil(PingParser.parse("ping: cannot resolve nowhere: Unknown host", host: "nowhere"))
    }

    func testNetworkQuality() throws {
        let json = #"{"base_rtt":24.5,"dl_flows":16,"dl_throughput":216102304,"ul_throughput":12000000,"responsiveness":812.5}"#
        let speed = try XCTUnwrap(NetworkQualityParser.parse(Data(json.utf8)))
        XCTAssertEqual(speed.downMbps, 216.1, accuracy: 0.01)
        XCTAssertEqual(speed.upMbps, 12)
        XCTAssertEqual(speed.responsivenessRPM, 812.5)
        XCTAssertNil(NetworkQualityParser.parse(Data(#"{"error_code":-1009}"#.utf8)))
        XCTAssertNil(NetworkQualityParser.parse(Data("not json".utf8)))
    }

    func testMACNormalization() {
        XCTAssertEqual(MACAddress.normalize("0:A:b-C:1:ff"), "00:0a:0b:0c:01:ff")
        XCTAssertNil(MACAddress.normalize("0:1:2:3:4"))
        XCTAssertNil(MACAddress.normalize("zz:1:2:3:4:5"))
    }

    func testChannelSpans() {
        XCTAssertEqual(Channels.span(channel: 44, band: .ghz5, widthMHz: 80), 36...48)
        XCTAssertEqual(Channels.span(channel: 116, band: .ghz5, widthMHz: 80), 116...128)
        XCTAssertEqual(Channels.span(channel: 157, band: .ghz5, widthMHz: 80), 149...161)
        XCTAssertEqual(Channels.span(channel: 100, band: .ghz5, widthMHz: 160), 100...128)
        XCTAssertEqual(Channels.span(channel: 37, band: .ghz6, widthMHz: 160), 33...61)
        XCTAssertFalse(Channels.overlap((1, .ghz2, 20), (6, .ghz2, 20)))
        XCTAssertTrue(Channels.overlap((3, .ghz2, 20), (6, .ghz2, 20)))
        XCTAssertFalse(Channels.overlap((1, .ghz2, 20), (1, .ghz6, 20)))
    }
}
