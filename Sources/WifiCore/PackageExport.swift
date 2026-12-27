import Foundation

/// A package as one text to paste into a chat or attach as a file: the instructions, tables
/// for people, and the package itself.
public enum PackageExport {
    /// Some chats shorten a pasted text that's longer.
    public static let longText = 100_000

    /// One part of the readable version.
    public struct Section: Equatable, Identifiable, Sendable {
        public var title: String
        public var blocks: [Block]
        public var id: String { title }
    }

    public enum Block: Equatable, Sendable {
        case text(String)
        case list([String])
        case table(titles: [String], rows: [[String]])
    }

    public static func markdown(_ draft: PackageDraft) -> String {
        // An earlier package keeps the instructions it was made with.
        [draft.package.instructions, "", tables(draft.package),
         "## The package", "", "The same data and more, for a computer. Take numbers and IDs from here.", "",
         "```json", String(decoding: draft.json, as: UTF8.self), "```", ""].joined(separator: "\n")
    }

    static func tables(_ package: ScanPackage) -> String {
        var lines = ["# Wi-Fi \(package.package), \(short(package.madeAt))", ""]
        for section in sections(package) {
            lines += ["## " + escaped(section.title), ""]
            for block in section.blocks {
                switch block {
                case .text(let text): lines.append(escaped(text))
                case .list(let items): lines += items.map { "- " + escaped($0) }
                case .table(let titles, let rows):
                    lines += [Report.row(titles), "|" + String(repeating: "---|", count: titles.count)] + rows.map { Report.row($0.map(escaped)) }
                }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Names are free text. On one line and without Markdown they can't leave their place.
    private static func escaped(_ text: String) -> String {
        Report.oneLine(text).reduce(into: "") { result, character in
            if "\\|`*[]<>#~".contains(character) { result.append("\\") }
            result.append(character)
        }
    }

    // MARK: The readable version

    /// Made from the package alone, so that it can't say more than the package does.
    public static func sections(_ package: ScanPackage) -> [Section] {
        var sections: [Section] = []
        func section(_ title: String, _ blocks: Block?...) {
            let blocks = blocks.compactMap { $0 }
            if !blocks.isEmpty { sections.append(.init(title: title, blocks: blocks)) }
        }
        let names = Names(package)

        section("Home", .list(home(package) + limits(package)))
        section("Problems", list(package.problems.map { problem in
            let parts = [problem.text.value, problem.rooms.isEmpty ? nil : problem.rooms.map(names.room).joined(separator: ", "), problem.when.value.map { "when: " + $0 },
                         problem.devices.value.map { "devices: " + $0 }, problem.connectionDrops ? "the connection drops" : nil]
            return "\(problem.id): " + parts.compactMap { $0 }.joined(separator: "; ")
        }))
        section("Rooms", table(["Room", "Floor", "Used for", "Router", "Access point", "Network socket", "Spots"], package.rooms.map { room in
            [names.room(room.id), room.floor.cell, room.use.cell, room.hasRouter.cell, room.hasAccessPoint.cell, room.hasNetworkSocket.cell,
             room.spots.map { [$0.id, $0.name.value].compactMap { $0 }.joined(separator: " ") }.joined(separator: ", ")]
        }))
        section("Measurements", table(["ID", "Where", "When", "Score", "Access point", "Band and channel", "Signal", "Router delay", "Lost to router", "Lost to internet", "Down", "Up"], package.measurements.map { m in
            [m.id, names.spot(m.spot), short(m.measuredAt), "\(m.score)", m.accessPoint.value.map(names.accessPoint) ?? "unknown",
             [m.band.value, m.channel.value.map { "channel \($0)" }].compactMap { $0 }.joined(separator: ", ").orUnknown, unit(m.signalDbm.value?.typical, "dBm"),
             unit(m.routerPing.value?.delayMs.value?.typical, "ms"), unit(m.routerPing.value?.lostPercent, "%"), unit(m.internetPing.value?.lostPercent, "%"),
             unit(m.speed.value?.downMbps, "Mbps"), unit(m.speed.value?.upMbps, "Mbps")]
        }))
        section("Access points heard", table(["Measurement", "Yours", "Neighbours"], package.measurements.compactMap { m in
            m.heard.value.map { heard in
                [m.id, heard.accessPoints.map { "\(names.accessPoint($0.accessPoint)) \($0.band) \(number(Double($0.signalDbm))) dBm" + (.known($0.accessPoint) == m.accessPoint && .known($0.band) == m.band ? " (in use)" : "") }.joined(separator: ", ").orNone,
                 heard.neighbours.map { "\($0.count) on \($0.band) channel \($0.channel), up to \($0.strongestDbm) dBm" }.joined(separator: ", ").orNone]
            }
        }))
        section("Access points", table(["Access point", "Model", "Online", "Connected by", "Update available"], package.accessPoints.map {
            [names.accessPoint($0.id), $0.model.cell, $0.online.cell, $0.connectedBy.cell, $0.updateAvailable.cell]
        }))
        for reading in package.unifi.value ?? [] {
            section("UniFi reading \(reading.id), \(short(reading.readAt))", table(["Access point", "Band", "Channel", "Width", "Power", "Airtime used", "Repeated", "Devices", "Minimum RSSI"], reading.radios.map { radio in
                [names.accessPoint(radio.accessPoint), radio.band, radio.channel.cell, unit(radio.widthMhz.value.map(Double.init), "MHz"),
                 [unit(radio.powerDbm.value.map(Double.init), "dBm"), radio.powerSetting.value].compactMap { $0 }.joined(separator: ", "), unit(radio.airtimePercent.value, "%"), unit(radio.retriesPercent.value, "%"), radio.devices.cell, radio.minimumRssi.cell]
            }), reading.thisMac.value.map { .text("This Mac is on \($0.accessPoint.value.map(names.accessPoint) ?? "an unknown access point"), which hears it at \(unit($0.signalDbm.value.map(Double.init), "dBm")).") })
        }
        section("Wi-Fi networks", table(["ID", "On", "Used by this Mac", "For smart home", "Bands", "Security", "Fast Roaming", "BSS Transition", "Band Steering"], (package.networks.value ?? []).map {
            [$0.id, $0.isOn.cell, $0.usedByThisMac.cell, $0.forSmartHome.cell, $0.bands.value?.joined(separator: ", ") ?? "unknown", $0.security.cell, $0.fastRoaming.cell, $0.bssTransition.cell, $0.bandSteering.cell]
        }))
        section("Other devices, as access points hear them", table(["ID", "Type", "Access point", "Band", "Signal"], (package.otherDevices.value ?? []).map {
            [$0.id, $0.type.value ?? "unknown type", $0.accessPoint.value.map(names.accessPoint) ?? "unknown", $0.band.cell, unit($0.signalDbm.value.map(Double.init), "dBm")]
        }))
        if let walk = package.walk.value {
            section("Walk Test \(walk.id), \(short(walk.startedAt)), \(number(walk.minutes)) min", table(["Where", "Typical", "Weakest", "Switches", "Stronger access point"], walk.visits.map { visit in
                [names.spot(visit.spot), unit(visit.typicalSignalDbm.value.map(Double.init), "dBm"), unit(visit.weakestSignalDbm.value.map(Double.init), "dBm"),
                 visit.switches.map { "after \($0.afterSeconds) s to \(names.accessPoint($0.to)), \($0.signalBeforeDbm) to \($0.signalAfterDbm) dBm" + ($0.late ? ", late" : "") }.joined(separator: "; ").orNone,
                 visit.strongerAccessPoint.value.map { $0.map { "\(names.accessPoint($0.accessPoint)), \($0.strongerByDb) dB stronger" }.joined(separator: ", ").orNone } ?? "unknown"]
            }), causes(walk.problems))
        }
        if let drops = package.drops.value {
            section("Drop Monitor \(drops.id), \(short(drops.startedAt)), \(number(drops.minutes)) min", causes(drops.problems) ?? .text("No problems."))
        }
        if let findings = package.findings.value {
            section("What the app found", table(["ID", "Kind", "How bad", "About", "Evidence", "Seen"], findings.map {
                [$0.id, $0.kind + ($0.band == "any" ? "" : ", \($0.band)"), $0.severity, $0.about.map(names.any).joined(separator: ", ").orNone, $0.evidence.joined(separator: ", ").orNone,
                 "\($0.seen) of \($0.checks) checks" + ($0.cameBack ? ", came back after a fix" : "")]
            }) ?? .text("Nothing."))
        }
        section("Earlier fixes", table(["ID", "When", "Kind", "What was changed", "Came back", "Score before and after"], package.history.map { fix in
            [fix.id, short(fix.fixedAt), fix.kind, fix.note.value ?? "unknown", fix.cameBack ? "yes" : "no", fix.spots.map { "\(names.spot($0.spot)) \($0.scoreBefore) to \($0.scoreAfter)" }.joined(separator: ", ").orUnknown]
        }))
        section("Missing", list(package.gaps.map { "\($0.what), \(names.any($0.where)): \($0.why)" }))
        return sections
    }

    // MARK: Parts

    private static func home(_ package: ScanPackage) -> [String] {
        let home = package.home
        return facts([
            ("Type", home.type.value), ("Size", home.areaM2.value.map { "\(number($0)) m²" }), ("Floors", home.floors.value.map(String.init)), ("Walls", home.walls.value),
            ("Internet plan, down", home.internetPlanMbps.down.value.map { "\(number($0)) Mbps" }), ("Internet plan, up", home.internetPlanMbps.up.value.map { "\(number($0)) Mbps" }),
            ("Router", home.routerModel.value), ("Access points", home.accessPointModels.value),
        ])
    }

    private static func limits(_ package: ScanPackage) -> [String] {
        let limits = package.limits
        return facts([
            ("Owned or rented", limits.ownership.value.map { $0 == "own" ? "owned" : "rented" }), ("Drilling possible", limits.drillingPossible.value.map { $0 ? "yes" : "no" }),
            ("New cable possible", limits.newCablePossible.value.map { $0 ? "yes" : "no" }), ("Budget", limits.budget.value), ("Has to stay", limits.mustStay.value),
        ])
    }

    private static func facts(_ facts: [(String, String?)]) -> [String] { facts.map { "\($0.0): \($0.1 ?? "unknown")" } }

    /// An overnight recording can hold a hundred, which the package lists one by one.
    private static func causes(_ problems: [ScanPackage.Trouble]) -> Block? {
        let groups = Dictionary(grouping: problems, by: \.cause).sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
        return table(["Cause", "Times", "Longest", "First", "Last"], groups.map { cause, all in
            [cause.replacingOccurrences(of: "_", with: " "), "\(all.count)", "\(number(all.map(\.seconds).max() ?? 0)) s", all.first.map { "\($0.id), \(short($0.startedAt))" } ?? "", all.last.map { "\($0.id), \(short($0.startedAt))" } ?? ""]
        })
    }

    private static func table(_ titles: [String], _ rows: [[String]]) -> Block? { rows.isEmpty ? nil : .table(titles: titles, rows: rows) }
    private static func list(_ items: [String]) -> Block? { items.isEmpty ? nil : .list(items) }

    private static func short(_ time: String) -> String { time.replacingOccurrences(of: "T", with: " ") }
    private static func number(_ value: Double) -> String { Diagnosis.number(value) }
    private static func unit(_ value: Double?, _ unit: String) -> String { value.map { number($0) + (unit == "%" ? "%" : " " + unit) } ?? "unknown" }

    /// IDs together with the names they stand for.
    private struct Names {
        private var byID: [String: String] = [:]

        init(_ package: ScanPackage) {
            for room in package.rooms {
                byID[room.id] = room.name
                for spot in room.spots { byID[spot.id] = room.name + (spot.name.value.map { " (\($0))" } ?? "") }
            }
            for ap in package.accessPoints { byID[ap.id] = ap.name }
        }

        func any(_ id: String) -> String { byID[id].map { "\($0), \(id)" } ?? id }
        func room(_ id: String) -> String { any(id) }
        func spot(_ id: String) -> String { any(id) }
        func accessPoint(_ id: String) -> String { byID[id].map { "\($0) (\(id))" } ?? id }
    }
}

private extension Known where Value == String {
    var cell: String { value ?? "unknown" }
}

private extension Known where Value == Bool {
    var cell: String { value.map { $0 ? "yes" : "no" } ?? "unknown" }
}

private extension Known where Value == Int {
    var cell: String { value.map(String.init) ?? "unknown" }
}

private extension String {
    var orNone: String { isEmpty ? "none" : self }
    var orUnknown: String { isEmpty ? "unknown" : self }
}
