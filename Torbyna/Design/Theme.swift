import SwiftUI

/// Colors of the interface. The values live in the asset catalog, also the ones for "Increase Contrast".
enum Theme {
    static let background = PanelFill("background")
    static let sidebar = PanelFill("sidebar")
    static let control = PanelFill("control")
    static let block = PanelFill("block")
    static let selection = PanelFill("selection")
    static let popup = PanelFill(Color("popup"))
    static let toggleOn = Color("toggleOn")
    static let signSelected = Color("signSelected")
    static let text = Color("text")
    static let textSecondary = Color("textSecondary")
    static let line = Color("line")
    static let hover = Color("hover")
    static let accent = Color("accent")
    static let onAccent = Color("onAccent")
    static let mark = Color("mark")
    static let warning = Color("warning")
    static let onWarning = Color("onWarning")
    static let danger = Color("danger")
    static let toast = Color("toast")

    static let pressed = accent.opacity(0.26)

    static let body = Font.system(size: 14)
    static let meta = Font.system(size: 12)

    static let blockRadius = PanelRadius(solid: 10, glass: 14)
    static let rowRadius = PanelRadius(solid: 8, glass: 12)
}

// MARK: Glass

extension EnvironmentValues {
    /// The panel is the glass of macOS 26. Otherwise it has solid colors.
    @Entry var isGlass = false
    /// An editor or a question is on top. The panel under it is disabled, but does not look so.
    @Entry var isCovered = false
}

enum PanelGlass {
    /// The system gives a popover its glass only if the app was built with the SDK of macOS 26.
    static var isAvailable: Bool {
        #if compiler(>=6.2)
            if #available(macOS 26, *) { return true }
        #endif
        return false
    }

    static func isUsed(isAvailable: Bool, reducesTransparency: Bool, increasesContrast: Bool) -> Bool {
        isAvailable && !reducesTransparency && !increasesContrast
    }
}

/// Follows the accessibility settings of the system at once.
private struct GlassReader: ViewModifier {
    let isAvailable: Bool
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.environment(
            \.isGlass,
            PanelGlass.isUsed(isAvailable: isAvailable, reducesTransparency: reducesTransparency, increasesContrast: contrast == .increased)
        )
    }
}

/// Translucent on the glass, solid without it.
struct PanelFill: ShapeStyle {
    static let clear = PanelFill(Color.clear)
    let solid, glass: Color

    init(_ name: String) { (solid, glass) = (Color(name), Color(name + "Glass")) }
    init(_ color: Color) { (solid, glass) = (color, color) }

    func resolve(in environment: EnvironmentValues) -> Color { environment.isGlass ? glass : solid }
}

/// The corners are rounder on the glass. A plain number is the same in both.
struct PanelRadius: ExpressibleByIntegerLiteral {
    let solid, glass: CGFloat

    init(solid: CGFloat, glass: CGFloat) { (self.solid, self.glass) = (solid, glass) }
    init(integerLiteral value: Int) { self.init(solid: CGFloat(value), glass: CGFloat(value)) }

    /// A capsule on the glass.
    static func capsule(height: CGFloat, solid: CGFloat = 8) -> PanelRadius { PanelRadius(solid: solid, glass: height / 2) }

    /// With continuous corners a capsule gets small spikes at its ends.
    func shape(_ isGlass: Bool, outset: CGFloat = 0) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: (isGlass ? glass : solid) + outset, style: isGlass && glass > solid ? .circular : .continuous)
    }
}

private struct FieldBox: ViewModifier {
    let radius: PanelRadius
    let fill: PanelFill
    let isRaised: Bool
    @Environment(\.isGlass) private var isGlass

    func body(content: Content) -> some View {
        let shape = radius.shape(isGlass)
        content
            .background {
                if isGlass, isRaised {
                    shape.fill(fill.shadow(.drop(color: .black.opacity(0.12), radius: 1.5, y: 1)))
                } else {
                    shape.fill(fill)
                }
            }
            .overlay { shape.strokeBorder(Theme.line).allowsHitTesting(false) }
    }
}

private struct PanelClip: ViewModifier {
    let radius: PanelRadius
    @Environment(\.isGlass) private var isGlass

    func body(content: Content) -> some View { content.clipShape(radius.shape(isGlass)) }
}

private struct FocusRing: ViewModifier {
    let isFocused: Bool
    let radius: PanelRadius
    let opacity: Double
    @Environment(\.isGlass) private var isGlass
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay {
            if isFocused {
                radius.shape(isGlass, outset: 2).strokeBorder(Theme.accent.opacity(contrast == .increased ? 1 : opacity), lineWidth: 2)
                    .padding(-2).allowsHitTesting(false)
            }
        }
    }
}

extension View {
    /// The root of the panel and of the hint.
    func readingGlass(isAvailable: Bool = PanelGlass.isAvailable) -> some View { modifier(GlassReader(isAvailable: isAvailable)) }

    /// A field, a button or a block: a fill with a thin outline. Fields and buttons also have a small shadow on the glass.
    func fieldBox(radius: PanelRadius, fill: PanelFill = Theme.control, isRaised: Bool = true) -> some View {
        modifier(FieldBox(radius: radius, fill: fill, isRaised: isRaised))
    }

    func clipped(radius: PanelRadius) -> some View { modifier(PanelClip(radius: radius)) }

    /// The calendar, the type picker, the editors and the questions.
    func popup(radius: CGFloat = 12) -> some View {
        // The shadow belongs to the background, otherwise every letter inside gets one too.
        background { RoundedRectangle(cornerRadius: radius).fill(Theme.popup).shadow(color: .black.opacity(0.22), radius: 14, y: 6) }
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.line).allowsHitTesting(false) }
    }

    /// The ring of the keyboard focus, outside the element.
    func focusRing(_ isFocused: Bool, radius: PanelRadius, opacity: Double = 1) -> some View {
        modifier(FocusRing(isFocused: isFocused, radius: radius, opacity: opacity))
    }
}

// MARK: Buttons

/// A button that is only a symbol, a row or a name. It shows hovering and pressing by its background.
struct QuietButtonStyle: ButtonStyle {
    var fill = PanelFill.clear
    var radius: PanelRadius = 8

    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration, fill: fill, radius: radius) }

    private struct Look: View {
        let configuration: Configuration
        let fill: PanelFill
        let radius: PanelRadius
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isCovered) private var isCovered
        @Environment(\.isGlass) private var isGlass

        var body: some View {
            let shape = radius.shape(isGlass)
            configuration.label
                .contentShape(.rect)
                .background(configuration.isPressed ? Theme.pressed : isHovered && isEnabled ? Theme.hover : .clear, in: shape)
                .background(fill, in: shape)
                .opacity(isEnabled || isCovered ? 1 : 0.45)
                .onHover { isHovered = $0 }
                .animation(.easeOut(duration: 0.1), value: isHovered)
        }
    }
}

/// A word in the accent color inside a line of text. Its background is wider than the word, but takes no room.
struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }

    private struct Look: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(Theme.accent)
                .background {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(configuration.isPressed ? Theme.pressed : isHovered ? Theme.hover : .clear)
                        .padding(.horizontal, -6)
                        .padding(.vertical, -3)
                }
                .contentShape(.rect)
                .onHover { isHovered = $0 }
                .animation(.easeOut(duration: 0.1), value: isHovered)
        }
    }
}

struct PanelButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive, warning, deletion }
    let kind: Kind
    var height: CGFloat = 32

    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration, kind: kind, height: height) }

    private struct Look: View {
        let configuration: Configuration
        let kind: Kind
        let height: CGFloat
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isCovered) private var isCovered
        @Environment(\.isGlass) private var isGlass
        @Environment(\.colorScheme) private var colorScheme

        private var radius: PanelRadius { .capsule(height: height) }
        private var isPlain: Bool { kind == .secondary || kind == .destructive }

        var body: some View {
            let shape = radius.shape(isGlass)
            let label = configuration.label
                .font(.system(size: 14, weight: isPlain ? .regular : .semibold))
                .lineLimit(1)
                .padding(.horizontal, kind == .primary || kind == .deletion ? 16 : 14)
                .frame(height: height)
                .contentShape(.rect)
            Group {
                switch kind {
                case .primary: label.foregroundStyle(Theme.onAccent).background(Theme.accent, in: shape)
                case .deletion: label.foregroundStyle(Theme.onAccent).background(Theme.danger, in: shape)
                case .warning: label.foregroundStyle(Theme.warning).background(Theme.onWarning, in: shape)
                case .secondary, .destructive:
                    label.foregroundStyle(kind == .secondary ? Theme.text : Theme.danger)
                        .background(configuration.isPressed ? Theme.pressed : isHovered && isEnabled ? Theme.hover : .clear, in: shape)
                        .fieldBox(radius: radius)
                }
            }
            .brightness(isPlain ? 0 : brightness)
            .opacity(isEnabled || isCovered ? 1 : 0.45)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.1), value: isHovered)
        }

        /// Darker in the light theme, lighter in the dark one. Hovering is a third of pressing.
        private var brightness: Double {
            let pressed = colorScheme == .dark ? 0.1 : -0.18
            return configuration.isPressed ? pressed : isHovered && isEnabled ? pressed / 3 : 0
        }
    }
}

extension AppTheme {
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
