import AppKit
import SwiftUI
import WifiCore

// Hallmark · v2.0.0 · theme: console (by request), graphite when dark and paper when light
// shape: app screen · redesign: full · signature: a fix shown as a diff of every room
//
// Every colour and font in the app comes from this file. Colour has meaning: amber is a
// person, blue is an instrument, and green and red are status.

extension ShapeStyle where Self == Color {
    /// The ground.
    static var paper: Color { Color(light: 0xFAF8F4, dark: 0x0D1013) }
    /// A panel, one step up.
    static var panel: Color { Color(light: 0xFEFEFC, dark: 0x15191C) }
    /// The deepest step: the chart and the chosen one of several.
    static var deep: Color { Color(light: 0xF1EEE9, dark: 0x06080B) }
    /// Fields and empty checkboxes.
    static var field: Color { Color(light: 0xFFFFFF, dark: 0x06080B) }
    static var ink: Color { Color(light: 0x17130F, dark: 0xECEFF2) }
    static var ink2: Color { Color(light: 0x413C38, dark: 0xC3C8CC) }
    static var muted: Color { Color(light: 0x625C58, dark: 0x9DA2A8) }
    static var rule: Color { Color(light: 0xDDDAD5, dark: 0x2D3135) }
    static var rule2: Color { Color(light: 0xB7B4AD, dark: 0x484E54) }
    /// You: the primary action, where you are, and what needs you.
    static var person: Color { Color(light: 0xA15C00, dark: 0xF7B83D) }
    static var personInk: Color { Color(light: 0xFDFCF8, dark: 0x1C0E00) }
    static var personSoft: Color { Color(light: 0xFBE9CA, dark: 0x38280A) }
    /// The instrument: traces and times.
    static var instrument: Color { Color(light: 0x116BB5, dark: 0x6EBCFC) }
    /// Only for status, like `bad`.
    static var good: Color { Color(light: 0x137738, dark: 0x61CB7C) }
    static var goodSoft: Color { Color(light: 0xE3F6E6, dark: 0x162519) }
    static var bad: Color { Color(light: 0xC13234, dark: 0xF66D67) }
    static var badSoft: Color { Color(light: 0xFFEBE9, dark: 0x2F1A18) }
}

extension Color {
    fileprivate init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

extension Font {
    // For reading.
    static let label = grotesk(12, .medium)
    static let copy = grotesk(13.5)
    static let strong = grotesk(13.5, .medium)
    static let heading = grotesk(16, .medium)
    static let page = grotesk(24, .medium)

    // For what was measured. Never on a title or a control.
    static let measured = mono(13.5)
    static let score = mono(24)
    static let reading = mono(100)

    // The app bundle carries both typefaces. The bare executable doesn't, and gets the system's.
    private static func grotesk(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> Font {
        Font(NSFont(name: weight == .medium ? "HostGrotesk-Medium" : "HostGrotesk-Regular", size: size) ?? .systemFont(ofSize: size, weight: weight))
    }

    private static func mono(_ size: CGFloat) -> Font {
        Font(NSFont(name: "AtkinsonHyperlegibleMono-ExtraLight_Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular))
    }
}

extension Grade {
    /// Fair is plain: neither fine nor a problem.
    var color: Color {
        switch self { case .good: .good; case .fair: .ink; case .poor: .bad }
    }
    var symbol: String {
        switch self { case .good: "checkmark.circle.fill"; case .fair: "minus.circle.fill"; case .poor: "xmark.octagon.fill" }
    }
}

extension Finding.Severity {
    var color: Color {
        switch self { case .info: .muted; case .warning: .person; case .critical: .bad }
    }
    var symbol: String {
        switch self { case .info: "info.circle.fill"; case .warning: "exclamationmark.triangle.fill"; case .critical: "xmark.octagon.fill" }
    }
    var label: String {
        switch self { case .info: "Good to know"; case .warning: "Worth fixing"; case .critical: "Fix first" }
    }
}

// MARK: Controls

private let controlShape = RoundedRectangle(cornerRadius: 6)

struct ConsoleButtonStyle: ButtonStyle {
    var isPrimary = false
    /// Where you are now, in a row of places.
    var isCurrent = false

    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        @Environment(\.isEnabled) private var isEnabled
        @ViewState private var isHovered = false
        var style: ConsoleButtonStyle
        var configuration: Configuration

        var body: some View {
            let isLit = isEnabled && (isHovered || configuration.isPressed)
            configuration.label.font(.strong).lineLimit(1)
                .foregroundStyle(style.isPrimary ? .personInk : style.isCurrent ? .person : .ink)
                .padding(.horizontal, 12).frame(height: 30)
                .background(style.isPrimary ? .person : style.isCurrent ? .personSoft : isLit ? .deep : .panel, in: controlShape)
                .overlay { controlShape.strokeBorder(style.isPrimary ? .clear : style.isCurrent ? .person : isLit ? .muted : .rule2).allowsHitTesting(false) }
                .brightness(style.isPrimary && isLit ? 0.06 : 0)
                .opacity(isEnabled ? configuration.isPressed ? 0.8 : 1 : 0.5)
                .contentShape(controlShape)
                .onHover { isHovered = $0 }
        }
    }
}

struct ConsoleLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        @ViewState private var isHovered = false
        var configuration: Configuration

        var body: some View {
            configuration.label.font(.strong).lineLimit(1).underline(color: .rule2)
                .foregroundStyle(isHovered || configuration.isPressed ? .person : .ink2)
                .frame(minHeight: 28).contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
    }
}

extension ButtonStyle where Self == ConsoleButtonStyle {
    static var console: Self { .init() }
    static var consolePrimary: Self { .init(isPrimary: true) }
}

extension ButtonStyle where Self == ConsoleLinkStyle {
    static var consoleLink: Self { .init() }
}

struct ConsoleCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                let box = RoundedRectangle(cornerRadius: 4)
                box.fill(configuration.isOn ? .person : .field).frame(width: 16, height: 16)
                    .overlay { box.strokeBorder(configuration.isOn ? .person : .rule2) }
                    .overlay { if configuration.isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.personInk) } }
                configuration.label.foregroundStyle(.ink)
            }
            .frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox) }
    }
}

/// A row of views to choose from, cut from one surface.
struct Segments<Value: Hashable>: View {
    var options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title).font(.strong).foregroundStyle(isOn ? .instrument : .ink2).lineLimit(1)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(isOn ? .deep : .panel)
                        .overlay(alignment: .bottom) { if isOn { Rectangle().fill(.instrument).frame(height: 2) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .background(.rule).clipShape(controlShape)
        .overlay { controlShape.strokeBorder(.rule).allowsHitTesting(false) }
    }
}

extension View {
    /// The look of a text field.
    func fieldWell() -> some View { modifier(FieldWell()) }
    /// Tighter, for titles.
    func pageTitle() -> some View { font(.page).tracking(-0.6) }
}

private struct FieldWell: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).focused($isFocused)
            .padding(.horizontal, 10).frame(height: 30)
            .background(.field, in: controlShape)
            .overlay { controlShape.strokeBorder(isFocused ? .person : .rule2, lineWidth: isFocused ? 2 : 1).allowsHitTesting(false) }
    }
}

/// Turns off the highlight of the list it's in, which macOS draws in the system's accent
/// colour. The list still selects, so the arrow keys work.
struct NoSystemSelection: NSViewRepresentable {
    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            var view = superview
            while let current = view, !(current is NSTableView) { view = current.superview }
            (view as? NSTableView)?.selectionHighlightStyle = .none
        }
    }

    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}
}
