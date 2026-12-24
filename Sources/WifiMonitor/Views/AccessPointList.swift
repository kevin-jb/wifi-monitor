import SwiftUI
import WifiCore

/// Your own access points in one scan, strongest first.
struct AccessPointList: View {
    @Environment(AppModel.self) private var model
    var scan: AccessPointScan

    var body: some View {
        let radios = scan.radios(directory: model.directory)
        if radios.isEmpty {
            Text("None of your access points were heard. Try again in a minute.").foregroundStyle(.secondary)
        } else {
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 6) {
                GridRow {
                    Text("Access point")
                    Text("Signal")
                    Text("Band")
                    Text("Channel")
                    Text("")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(radios) { radio in
                    GridRow {
                        Text(radio.name).fontWeight(radio.isInUse ? .semibold : .regular)
                        Text("\(radio.rssi) dBm").foregroundStyle(Grade.signal(radio.rssi).textColor)
                        Text(radio.band.rawValue)
                        Text("\(radio.channel)")
                        if radio.isInUse { Label("Your Mac was using this", systemImage: "laptopcomputer").foregroundStyle(.secondary) } else { Text("") }
                    }
                }
                ForEach(scan.notHeard(snapshot: model.snapshot, directory: model.directory)) { ap in
                    GridRow {
                        Text(ap.name)
                        Text(ap.online ? "Not heard here" : "Offline").gridCellColumns(4)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
        }
    }
}

/// Whether this Mac used a sensible access point in a room.
struct RoamingNotice: View {
    var roaming: RoomRoaming

    var body: some View {
        switch roaming {
        case .stronger(let name, let difference):
            Label { Text("\(name) was \(difference) dB stronger here, but your Mac hadn't switched to it.") } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.statusWarning)
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
        case .fine:
            Label { Text("No other access point was clearly stronger here, so roaming looks fine.") } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.statusGood)
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
