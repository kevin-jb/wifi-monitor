import Foundation

public enum DigParser {
    /// Parses `dig +comments +stats`. A name that doesn't exist is an answer too, but a
    /// server that reports failure or stays silent isn't. Anything else means that the
    /// command did not run properly, which says nothing about the server.
    public static func parse(_ output: String) -> Probe {
        func text(after label: String) -> Substring? {
            output.range(of: label).map { output[$0.upperBound...].prefix { $0.isLetter || $0.isNumber } }
        }
        if let status = text(after: "status: ") {
            guard ["NOERROR", "NXDOMAIN"].contains(status) else { return .lost }
            return .reply(ms: text(after: "Query time: ").flatMap { Double($0) } ?? 0)
        }
        return output.contains("no servers could be reached") ? .lost : .notRun
    }
}
