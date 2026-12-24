import SwiftUI
import WifiCore

/// Your own access points in one scan, strongest first.
struct AccessPointList: View {
    @Environment(AppModel.self) private var model
    var scan: AccessPointScan

    var body: some View {
        let radios = scan.radios(directory: model.directory)
        if radios.isEmpty {
            Text("None of your access points were heard. Try again in a minute.").foregroundStyle(.ink2)
        } else {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                GridRow {
                    Text("Access point")
                    Text("Signal")
                    Text("Band")
                    Text("Channel")
                    Text("")
                }
                .font(.label).foregroundStyle(.muted)
                Rule()
                ForEach(radios) { radio in
                    GridRow {
                        Text(radio.name).font(radio.isInUse ? .strong : .copy)
                        Text(radio.rssi.dBm).font(.measured).foregroundStyle(Grade.signal(radio.rssi).color)
                        Text(radio.band.rawValue).font(.measured)
                        Text("\(radio.channel)").font(.measured)
                        if radio.isInUse { Label("Your Mac was using this", systemImage: "laptopcomputer").foregroundStyle(.ink2) } else { Text("") }
                    }
                }
                ForEach(scan.notHeard(snapshot: model.snapshot, directory: model.directory)) { ap in
                    GridRow {
                        Text(ap.name)
                        Text(ap.online ? "Not heard here" : "Offline").gridCellColumns(4)
                    }
                    .foregroundStyle(.muted)
                }
            }
        }
    }
}

/// Whether this Mac used a sensible access point in a room.
struct RoamingNotice: View {
    var roaming: RoomRoaming

    var body: some View {
        switch roaming {
        case .stronger(let name, let difference):
            Notice(text: "\(name) was \(difference) dB stronger here, but your Mac hadn't switched to it.", symbol: "exclamationmark.triangle.fill", tint: .person)
        case .fine:
            Notice(text: "No other access point was clearly stronger here, so roaming looks fine.", symbol: "checkmark.circle.fill", tint: .good)
        }
    }
}
