import SwiftUI
import WifiCore

/// Use this instead of `@State`. Since the macOS 27 SDK, `@State` is a macro whose
/// plugin ships only with Xcode, so it doesn't build with the Command Line Tools.
/// The alias names the property wrapper of the same name, which behaves the same.
typealias ViewState = SwiftUI.State

extension Color {
    fileprivate init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }

    /// Fixed order, chosen to stay distinguishable with colour blindness.
    static let series: [Color] = [
        Color(light: 0x257DE0, dark: 0x338CED), Color(light: 0xF47230, dark: 0xE76624), Color(light: 0x00B894, dark: 0x00A888),
        Color(light: 0xF2A600, dark: 0xD28E05), Color(light: 0xEE7FAC, dark: 0xE24D8B), Color(light: 0x008A17, dark: 0x0AAC23),
    ]
    static let statusGood = Color(light: 0x0AAC23, dark: 0x0AAC23)
    static let statusWarning = Color(light: 0xFBB315, dark: 0xFBB315)
    static let statusCritical = Color(light: 0xDC3C3D, dark: 0xDC3C3D)
}

extension Grade {
    var color: Color {
        switch self { case .good: .statusGood; case .fair: .statusWarning; case .poor: .statusCritical }
    }
    /// Dark enough on light backgrounds, and light enough on dark ones, to read as text.
    var textColor: Color {
        switch self {
        case .good: Color(light: 0x0A7D1C, dark: 0x3CCB53)
        case .fair: Color(light: 0x8F6000, dark: 0xFBB315)
        case .poor: Color(light: 0xC42B2C, dark: 0xFF6B6B)
        }
    }
    var symbol: String {
        switch self { case .good: "checkmark.circle.fill"; case .fair: "exclamationmark.circle.fill"; case .poor: "xmark.octagon.fill" }
    }
}

extension Finding.Severity {
    var color: Color {
        switch self { case .info: .secondary; case .warning: .statusWarning; case .critical: .statusCritical }
    }
    var symbol: String {
        switch self { case .info: "info.circle.fill"; case .warning: "exclamationmark.triangle.fill"; case .critical: "xmark.octagon.fill" }
    }
    var label: String {
        switch self { case .info: "Good to know"; case .warning: "Worth fixing"; case .critical: "Fix first" }
    }
}

func format(_ value: Double?, _ unit: String) -> String {
    guard let value else { return "–" }
    let digits = value < 10 && value != value.rounded() ? 1 : 0
    // The app is in English and writes "2.4 GHz", so its figures use a point everywhere.
    let number = value.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
    return number + (unit == "%" ? "%" : " " + unit)
}

extension Int {
    /// With a real minus sign, which is as wide as the digits. A hyphen isn't.
    var signed: String { self < 0 ? "\u{2212}\(magnitude)" : "\(self)" }
    var dBm: String { signed + " dBm" }
}

extension String {
    /// Gives negative numbers in running text a real minus sign.
    var withMinusSigns: String { replacingOccurrences(of: "(^|\\s)-(?=[0-9])", with: "$1\u{2212}", options: .regularExpression) }
}

struct Stat: View {
    var title: String
    var value: String
    var help: String
    /// Colours the value.
    var grade: Grade?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            InfoTitle(title, help: help).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(grade?.textColor ?? .primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A title with a button that explains it.
struct InfoTitle: View {
    var title: String
    var help: String

    init(_ title: String, help: String) { self.title = title; self.help = help }

    var body: some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1).minimumScaleFactor(0.7)
            InfoButton(help: help)
        }
    }
}

/// Opens an explanation on click, because tooltips are slow to appear.
struct InfoButton: View {
    var help: String
    @ViewState private var isOpen = false
    @ViewState private var isHovered = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            // Quiet, because there's one next to every measure, but as easy to hit as a larger icon.
            Image(systemName: "info.circle").font(.system(size: 11)).foregroundStyle(.secondary).opacity(isHovered || isOpen ? 1 : 0.7)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .padding(-6) // The larger click area shouldn't push the layout apart.
        .accessibilityLabel("Explain")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            Text(help.withMinusSigns).font(.body).foregroundStyle(.primary)
                .frame(width: 280, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(16)
        }
    }
}

struct Card<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    /// Grows to the height on offer, so that cards side by side match.
    var fillsHeight = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .background(colorScheme == .dark ? Color.white.opacity(0.05) : .white, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)).allowsHitTesting(false) }
    }
}

struct Notice: View {
    var text: String
    var symbol = "info.circle"

    var body: some View {
        Label(text, systemImage: symbol).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
