import SwiftUI

/// Colors of the interface. The values live in the asset catalog.
enum Theme {
    static let background = Color("background")
    static let field = Color("field")
    static let text = Color("text")
    static let textSecondary = Color("textSecondary")
    static let line = Color("line")
    static let selection = Color("selection")
    static let accent = Color("accent")
    static let onAccent = Color("onAccent")
    static let warning = Color("warning")
    static let onWarning = Color("onWarning")
    static let danger = Color("danger")

    static let body = Font.system(size: 14)
    static let code = Font.system(size: 13, design: .monospaced)
    static let meta = Font.system(size: 12)
}

extension View {
    /// Text field, choice button, secondary button: `field` background with a thin outline.
    func fieldBox(radius: CGFloat) -> some View {
        background(Theme.field, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.line) }
    }
}

struct PanelButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive, warning }
    let kind: Kind
    var height: CGFloat = 32

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.system(size: 14, weight: kind == .primary || kind == .warning ? .semibold : .regular))
            .lineLimit(1)
            .padding(.horizontal, kind == .primary ? 16 : 14)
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
            case .warning:
                label.foregroundStyle(Theme.warning).background(Theme.onWarning, in: .rect(cornerRadius: 8))
            }
        }
        .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
