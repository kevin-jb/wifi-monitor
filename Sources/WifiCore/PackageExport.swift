import Foundation

/// A package as one text to paste into a chat or attach as a file: the instructions, tables
/// for people, and the package itself.
public enum PackageExport {
    public static func markdown(_ draft: PackageDraft) -> String {
        [AgentInstructions.text, "", tables(draft.package),
         "## The package", "", "The same data and more, for a computer. Take numbers and IDs from here.", "",
         "```json", String(decoding: draft.json, as: UTF8.self), "```", ""].joined(separator: "\n")
    }

    /// Made from the package alone, so that they can't say more than it does.
    public static func tables(_ package: ScanPackage) -> String {
        var lines = ["# Wi-Fi \(package.package), \(package.madeAt.replacingOccurrences(of: "T", with: " "))", ""]
        func section(_ title: String, _ content: [String]) { if !content.isEmpty { lines += ["## " + title, ""] + content + [""] } }
        let names = Names(package)

        section("Home", home(package) + limits(package))
        section("Problems", package.problems.map { problem in
            let parts = [problem.text.value.map(plain), problem.rooms.isEmpty ? nil : problem.rooms.map(names.room).joined(separator: ", "), problem.when.value.map { "when: " + plain($0) },
                         problem.devices.value.map { "devices: " + plain($0) }, problem.connectionDrops ? "the connection drops" : nil]
            return "- \(problem.id): " + parts.compactMap { $0 }.joined(separator: "; ")
        })
        section("Rooms", table(["Room", "Floor", "Used for", "Router", "Access point", "Network socket", "Spots"], package.rooms.map { room in
            [names.room(room.id), room.floor.cell, room.use.cell, room.hasRouter.cell, room.hasAccessPoint.cell, room.hasNetworkSocket.cell,
             room.spots.map { [$0.id, $0.name.value.map(plain)].compactMap { $0 }.joined(separator: " ") }.joined(separator: ", ")]
        }))
        section("Measurements", table(["ID", "Where", "When", "Score", "Access point", "Band and channel", "Signal", "Router delay", "Lost to router", "Lost to internet", "Down", "Up"], package.measurements.map { m in
            [m.id, names.spot(m.spot), short(m.measuredAt), "\(m.score)", m.accessPoint.value.map(names.accessPoint) ?? "unknown",
             [m.band.value, m.channel.value.map { "channel \($0)" }].compactMap { $0 }.joined(separator: ", ").orUnknown, unit(m.signalDbm.value?.typical, "dBm"),
             unit(m.routerPing.value?.delayMs.value?.typical, "ms"), unit(m.routerPing.value?.lostPercent, "%"), unit(m.internetPing.value?.lostPercent, "%"),
             unit(m.speed.value?.downMbps, "Mbps"), unit(m.speed.value?.upMbps, "Mbps")]
        }))
        section("Access points heard", table(["Measurement", "Yours", "Neighbours"], package.measurements.compactMap { m in
            m.heard.value.map { heard in
                [m.id, heard.accessPoints.map { "\(names.accessPoint($0.accessPoint)) \($0.band) \(number(Double($0.signalDbm))) dBm" + ($0.inUse ? " (in use)" : "") }.joined(separator: ", ").orNone,
                 heard.neighbours.map { "\($0.count) on \($0.band) channel \($0.channel), up to \($0.strongestDbm) dBm" }.joined(separator: ", ").orNone]
            }
        }))
        section("Access points", table(["Access point", "Model", "Online", "Connected by", "Update available"], package.accessPoints.map {
            [names.accessPoint($0.id), $0.model.cell, $0.online.cell, $0.connectedBy.cell, $0.updateAvailable.cell]
        }))
        for reading in package.unifi.value ?? [] {
            section("UniFi reading \(reading.id), \(short(reading.readAt))", table(["Access point", "Band", "Channel", "Width", "Power", "Airtime used", "Repeated", "Devices"], reading.radios.map { radio in
                [names.accessPoint(radio.accessPoint), radio.band, radio.channel.cell, unit(radio.widthMhz.value.map(Double.init), "MHz"),
                 [unit(radio.powerDbm.value.map(Double.init), "dBm"), radio.powerSetting.value].compactMap { $0 }.joined(separator: ", "), unit(radio.airtimePercent.value, "%"), unit(radio.retriesPercent.value, "%"), radio.devices.cell]
            }) + (reading.thisMac.value.map { ["", "This Mac is on \($0.accessPoint.value.map(names.accessPoint) ?? "an unknown access point"), which hears it at \(unit($0.signalDbm.value.map(Double.init), "dBm"))."] } ?? []))
        }
        if let walk = package.walk.value {
            section("Walk Test \(walk.id), \(short(walk.startedAt)), \(number(walk.minutes)) min", table(["Where", "Typical", "Weakest", "Switches", "Stronger access point"], walk.visits.map { visit in
                [names.spot(visit.spot), unit(visit.typicalSignalDbm.value.map(Double.init), "dBm"), unit(visit.weakestSignalDbm.value.map(Double.init), "dBm"),
                 visit.switches.map { "after \($0.afterSeconds) s to \(names.accessPoint($0.to)), \($0.signalBeforeDbm) to \($0.signalAfterDbm) dBm" + ($0.late ? ", late" : "") }.joined(separator: "; ").orNone,
                 visit.strongerAccessPoint.value.map { $0.map { "\(names.accessPoint($0.accessPoint)), \($0.strongerByDb) dB stronger" }.joined(separator: ", ").orNone } ?? "unknown"]
            }) + (walk.problems.isEmpty ? [] : [""] + causes(walk.problems)))
        }
        if let drops = package.drops.value {
            section("Drop Monitor \(drops.id), \(short(drops.startedAt)), \(number(drops.minutes)) min", drops.problems.isEmpty ? ["No problems."] : causes(drops.problems))
        }
        if let findings = package.findings.value {
            section("What the app found", findings.isEmpty ? ["Nothing."] : table(["ID", "Kind", "How bad", "About", "Evidence", "Seen"], findings.map {
                [$0.id, $0.kind + ($0.band == "any" ? "" : ", \($0.band)"), $0.severity, $0.about.map(names.any).joined(separator: ", ").orNone, $0.evidence.joined(separator: ", ").orNone,
                 "\($0.seen) of \($0.checks) checks" + ($0.cameBack ? ", came back after a fix" : "")]
            }))
        }
        section("Earlier fixes", table(["ID", "When", "Kind", "What was changed", "Came back", "Score before and after"], package.history.map { fix in
            [fix.id, short(fix.fixedAt), fix.kind, fix.note.value.map(plain) ?? "unknown", fix.cameBack ? "yes" : "no", fix.spots.map { "\(names.spot($0.spot)) \($0.scoreBefore) to \($0.scoreAfter)" }.joined(separator: ", ").orUnknown]
        }))
        section("Missing", package.gaps.map { "- \($0.what), \(names.any($0.where)): \($0.why)" })
        return lines.joined(separator: "\n")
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

    private static func facts(_ facts: [(String, String?)]) -> [String] { facts.map { "- \($0.0): \($0.1.map(plain) ?? "unknown")" } }

    /// An overnight recording can hold a hundred, which the package lists one by one.
    private static func causes(_ problems: [ScanPackage.Trouble]) -> [String] {
        let groups = Dictionary(grouping: problems, by: \.cause).sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
        return table(["Cause", "Times", "Longest", "First", "Last"], groups.map { cause, all in
            [cause.replacingOccurrences(of: "_", with: " "), "\(all.count)", "\(number(all.map(\.seconds).max() ?? 0)) s", all.first.map { "\($0.id), \(short($0.startedAt))" } ?? "", all.last.map { "\($0.id), \(short($0.startedAt))" } ?? ""]
        })
    }

    private static func table(_ titles: [String], _ rows: [[String]]) -> [String] {
        rows.isEmpty ? [] : [Report.row(titles), "|" + String(repeating: "---|", count: titles.count)] + rows.map { "| " + $0.joined(separator: " | ") + " |" }
    }

    /// Names are free text. On one line and without Markdown they can't leave their place.
    fileprivate static func plain(_ text: String) -> String {
        Report.oneLine(text).reduce(into: "") { result, character in
            if "\\|`*[]<>#~".contains(character) { result.append("\\") }
            result.append(character)
        }
    }

    private static func short(_ time: String) -> String { time.replacingOccurrences(of: "T", with: " ") }
    private static func number(_ value: Double) -> String { Diagnosis.number(value) }
    private static func unit(_ value: Double?, _ unit: String) -> String { value.map { number($0) + (unit == "%" ? "%" : " " + unit) } ?? "unknown" }

    /// IDs together with the names they stand for.
    private struct Names {
        private var byID: [String: String] = [:]

        init(_ package: ScanPackage) {
            for room in package.rooms {
                byID[room.id] = plain(room.name)
                for spot in room.spots { byID[spot.id] = plain(room.name) + (spot.name.value.map { " (\(plain($0)))" } ?? "") }
            }
            for ap in package.accessPoints { byID[ap.id] = plain(ap.name) }
        }

        func any(_ id: String) -> String { byID[id].map { "\($0), \(id)" } ?? id }
        func room(_ id: String) -> String { any(id) }
        func spot(_ id: String) -> String { any(id) }
        func accessPoint(_ id: String) -> String { byID[id].map { "\($0) (\(id))" } ?? id }
    }
}

private extension Known where Value == String {
    var cell: String { value.map(PackageExport.plain) ?? "unknown" }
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
