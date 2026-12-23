import SwiftUI

/// Colors of the interface. The values live in the asset catalog.
enum Theme {
    static let background = Color("background")
    static let field = Color("field")
    static let sidebar = Color("sidebar")
    static let control = Color("control")
    static let block = Color("block")
    static let popup = Color("popup")
    static let toggleOn = Color("toggleOn")
    static let signSelected = Color("signSelected")
    static let text = Color("text")
    static let textSecondary = Color("textSecondary")
    static let line = Color("line")
    static let selection = Color("selection")
    static let accent = Color("accent")
    static let onAccent = Color("onAccent")
    static let mark = Color("mark")
    static let warning = Color("warning")
    static let onWarning = Color("onWarning")
    static let danger = Color("danger")
    static let toast = Color("toast")

    static let pressed = accent.opacity(0.26)

    static let body = Font.system(size: 14)
    static let code = Font.system(size: 13, design: .monospaced)
    static let meta = Font.system(size: 12)
}

extension View {
    /// Text field, choice button, secondary button: `field` background with a thin outline.
    func fieldBox(radius: CGFloat, fill: Color = Theme.field) -> some View {
        background(fill, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.line) }
    }

    /// The calendar, the type picker, the editors and the questions.
    func popup(radius: CGFloat = 12) -> some View {
        // The shadow belongs to the background, otherwise every letter inside gets one too.
        background { RoundedRectangle(cornerRadius: radius).fill(Theme.popup).shadow(color: .black.opacity(0.22), radius: 14, y: 6) }
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.line).allowsHitTesting(false) }
    }

    /// The ring of the keyboard focus, outside the element.
    func focusRing(_ isFocused: Bool, radius: CGFloat, opacity: Double = 1) -> some View {
        overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: radius + 2).strokeBorder(Theme.accent.opacity(opacity), lineWidth: 2).padding(-2).allowsHitTesting(false)
            }
        }
    }
}

extension EnvironmentValues {
    /// An editor or a question is on top. The panel under it is disabled, but does not look so.
    @Entry var isCovered = false
}

/// A button that is only a symbol, a row or a name. It shows hovering and pressing by its background.
struct QuietButtonStyle: ButtonStyle {
    var fill = Color.clear
    var radius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration, fill: fill, radius: radius) }

    private struct Look: View {
        let configuration: Configuration
        let fill: Color
        let radius: CGFloat
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isCovered) private var isCovered

        var body: some View {
            configuration.label
                .contentShape(.rect)
                .background(configuration.isPressed ? Theme.pressed : isHovered && isEnabled ? Theme.line : .clear, in: .rect(cornerRadius: radius))
                .background(fill, in: .rect(cornerRadius: radius))
                .opacity(isEnabled || isCovered ? 1 : 0.45)
                .onHover { isHovered = $0 }
                .animation(.easeOut(duration: 0.1), value: isHovered)
        }
    }
}

struct PanelButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive, warning, deletion }
    let kind: Kind
    var height: CGFloat = 32
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isCovered) private var isCovered
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.system(size: 14, weight: [.primary, .warning, .deletion].contains(kind) ? .semibold : .regular))
            .lineLimit(1)
            .padding(.horizontal, isFilled ? 16 : 14)
            .frame(height: height)
            .contentShape(.rect)
        Group {
            switch kind {
            case .primary:
                label.foregroundStyle(Theme.onAccent).background(Theme.accent, in: .rect(cornerRadius: 8))
            case .secondary:
                label.foregroundStyle(Theme.text).fieldBox(radius: 8)
            case .destructive:
                label.foregroundStyle(Theme.danger).fieldBox(radius: 8)
            case .deletion:
                label.foregroundStyle(Theme.onAccent).background(Theme.danger, in: .rect(cornerRadius: 8))
            case .warning:
                label.foregroundStyle(Theme.warning).background(Theme.onWarning, in: .rect(cornerRadius: 8))
            }
        }
        .brightness(configuration.isPressed && isFilled ? (colorScheme == .dark ? 0.1 : -0.18) : 0)
        .opacity(!isEnabled && !isCovered ? 0.45 : configuration.isPressed && !isFilled ? 0.75 : 1)
    }

    private var isFilled: Bool { kind == .primary || kind == .deletion }
}
