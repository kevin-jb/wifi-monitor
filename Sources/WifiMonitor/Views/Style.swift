import SwiftUI
import WifiCore

/// Use this instead of `@State`. Since the macOS 27 SDK, `@State` is a macro whose
/// plugin ships only with Xcode, so it doesn't build with the Command Line Tools.
/// The alias names the property wrapper of the same name, which behaves the same.
typealias ViewState = SwiftUI.State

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
    var withMinusSigns: String { replacingOccurrences(of: "(^|[\\s(])-(?=[0-9])", with: "$1\u{2212}", options: .regularExpression) }
}

/// The scrolling body of a page.
struct PageBody<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .padding(24)
                .frame(maxWidth: 1180, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .background(.paper)
    }
}

struct Rule: View {
    var color = Color.rule
    var body: some View { Rectangle().fill(color).frame(height: 1).accessibilityHidden(true) }
}

/// One surface with a hairline edge. Its parts are divided by rules, never by more panels.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.panel).clipShape(shape)
            .overlay { shape.strokeBorder(.rule).allowsHitTesting(false) }
    }
}

/// The titled first row of a panel.
struct PanelHeader<Trailing: View>: View {
    var title: String
    var help: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Group {
                    if let help { InfoTitle(title, help: help) } else { Text(title) }
                }
                .font(.heading).tracking(-0.2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                trailing
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 48)
            Rule()
        }
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(title: String, help: String? = nil) { self.init(title: title, help: help) { EmptyView() } }
}

struct Stat: View, Identifiable {
    var title: String
    var value: String
    var help: String
    /// Colours the value.
    var grade: Grade?
    var id: String { title }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            InfoTitle(title, help: help).font(.label).foregroundStyle(.muted)
            Text(value).font(.measured).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(grade?.color ?? .ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Stats cut from one surface, with hairline seams. Pass as many as fill every row.
struct StatGrid: View {
    var columns: Int
    var stats: [Stat]

    var body: some View {
        Grid(horizontalSpacing: 1, verticalSpacing: 1) {
            ForEach(Array(stride(from: 0, to: stats.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(stats[start..<min(start + columns, stats.count)]) { stat in
                        stat.padding(.horizontal, 16).padding(.vertical, 12).frame(maxHeight: .infinity).background(.panel)
                    }
                }
            }
        }
        .background(.rule)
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
            Image(systemName: "info.circle").font(.system(size: 11)).foregroundStyle(isHovered || isOpen ? .ink : .muted)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .padding(-6) // The larger click area shouldn't push the layout apart.
        .accessibilityLabel("Explain")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            Text(help.withMinusSigns).font(.copy).lineSpacing(4).foregroundStyle(.ink)
                .frame(width: 280, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(16)
        }
    }
}

/// What belongs here when there's nothing to show yet.
struct EmptyNote: View {
    var title: String
    var detail: String?

    init(_ title: String, _ detail: String? = nil) { self.title = title; self.detail = detail }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).pageTitle()
            if let detail { Text(detail).foregroundStyle(.ink2).lineSpacing(4) }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .padding(.vertical, 40)
        .accessibilityElement(children: .combine)
    }
}

struct Notice: View {
    var text: String
    var symbol = "info.circle"
    var tint = Color.muted

    var body: some View {
        Label { Text(text).lineSpacing(3).foregroundStyle(.ink2) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A panel's column of notices and text, with the panel's inset.
struct PanelRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Small print about when something was measured.
struct Stamp: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.measured).foregroundStyle(.instrument) }
}
