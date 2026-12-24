import CoreWLAN
import Foundation
import WifiCore

/// Reads the Mac's Wi-Fi state. Uses only CoreWLAN's query calls: nothing here
/// joins, leaves or configures a network.
enum WifiReader {
    static var interfaceName: String? { CWWiFiClient.shared().interface()?.interfaceName }

    /// Nil when Wi-Fi is off or not connected.
    static func sample() async -> WifiSample? {
        await Task.detached(priority: .userInitiated) {
            guard let wifi = CWWiFiClient.shared().interface(), wifi.powerOn(), wifi.rssiValue() != 0,
                  let channel = wifi.wlanChannel() else { return nil }
            let noise = wifi.noiseMeasurement(), rate = wifi.transmitRate()
            return WifiSample(
                date: Date(), ssid: wifi.ssid(), bssid: wifi.bssid(), rssi: wifi.rssiValue(),
                noise: noise == 0 ? nil : noise, txRateMbps: rate > 0 ? rate : nil,
                channel: channel.channelNumber, band: band(channel), widthMHz: width(channel),
                phyMode: phyMode(wifi.activePHYMode()))
        }.value
    }

    /// Takes a few seconds, during which the radio leaves its channel, so never run
    /// this alongside a latency test.
    static func scan() async throws -> [HeardNetwork] {
        try await Task.detached(priority: .userInitiated) {
            guard let wifi = CWWiFiClient.shared().interface() else { return [] }
            return try wifi.scanForNetworks(withSSID: nil).compactMap { network in
                guard let channel = network.wlanChannel, let band = band(channel) else { return nil }
                return HeardNetwork(ssid: network.ssid, bssid: network.bssid, rssi: network.rssiValue,
                                    channel: channel.channelNumber, band: band, widthMHz: width(channel))
            }.sorted { $0.rssi > $1.rssi }
        }.value
    }

    private static func band(_ channel: CWChannel) -> Band? {
        switch channel.channelBand {
        case .band2GHz: return .ghz2
        case .band5GHz: return .ghz5
        case .band6GHz: return .ghz6
        default: return nil
        }
    }

    private static func width(_ channel: CWChannel) -> Int? {
        switch channel.channelWidth {
        case .width20MHz: return 20
        case .width40MHz: return 40
        case .width80MHz: return 80
        case .width160MHz: return 160
        default: return nil
        }
    }

    // Raw values, because older SDKs have no name for Wi-Fi 7.
    private static func phyMode(_ mode: CWPHYMode) -> String? {
        [4: "Wi-Fi 4", 5: "Wi-Fi 5", 6: "Wi-Fi 6", 7: "Wi-Fi 7"][mode.rawValue]
    }
}
