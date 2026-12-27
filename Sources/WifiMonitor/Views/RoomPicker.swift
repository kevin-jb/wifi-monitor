import SwiftUI
import WifiCore

/// Marks where you are during a Walk Test, and says when to move on.
struct RoomPicker: View {
    @Environment(AppModel.self) private var model
    private var active: Recording? { model.recording?.kind == .walk ? model.recording : nil }

    var body: some View {
        if model.saved.rooms.isEmpty {
            Notice(text: "Add your rooms on the Rooms page first, so that you can mark where you are.", symbol: "house")
        } else {
            Panel {
                PanelHeader(title: active == nil ? "Where will you start?" : "Where are you now?")
                PanelRow {
                    let single = model.saved.rooms.filter { $0.spots.count == 1 }
                    if !single.isEmpty { spotButtons(single.flatMap(\.places)) }
                    ForEach(model.saved.rooms.filter { $0.spots.count > 1 }) { room in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(room.name).font(.label).foregroundStyle(.muted)
                            spotButtons(room.places)
                        }
                    }
                    if let active { WalkStatus(recording: active) }
                }
            }
            .disabled(model.isDemo)
        }
    }

    /// Wraps, so that no room is hidden off to the side while you walk.
    private func spotButtons(_ places: [Place]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
            ForEach(places) { place in
                let isHere = model.walkSpot == place.id
                Button { model.walkSpot = isHere ? nil : place.id } label: { Text(place.spotName.isEmpty ? place.name : place.spotName).frame(maxWidth: .infinity) }
                    .buttonStyle(ConsoleButtonStyle(isCurrent: isHere))
                    .accessibilityLabel(place.name).accessibilityAddTraits(isHere ? .isSelected : [])
            }
        }
    }
}

/// Tells you whether to stay in the room or move on.
private struct WalkStatus: View {
    @Environment(AppModel.self) private var model
    var recording: Recording

    var body: some View {
        let events = RecordingAnalysis.events(in: recording, directory: model.directory)
        VStack(alignment: .leading, spacing: 8) {
            switch model.walkScan {
            case nil: Notice(text: "Click the room you're in.", symbol: "hand.point.up.left", tint: .person)
            case .waiting(let seconds): Notice(text: "Stay here. Scanning for access points in \(seconds) s.", symbol: "timer", tint: .instrument)
            case .scanning: Notice(text: "Stay here. Scanning for access points…", symbol: "dot.radiowaves.left.and.right", tint: .instrument)
            case .done: Notice(text: "Scan done. Move on when you're ready.", symbol: "checkmark.circle.fill", tint: .good)
            case .failed: Notice(text: "The scan didn't work. Move on, or come back later to try again.", symbol: "exclamationmark.triangle.fill", tint: .person)
            }
            if model.walkScan != nil, let visit = RecordingAnalysis.visits(in: recording, events: events).last, visit.spotID == model.walkSpot {
                SwitchList(visit: visit)
            }
        }
    }
}
