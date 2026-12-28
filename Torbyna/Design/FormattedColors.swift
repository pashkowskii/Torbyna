import AppKit
import TorbynaCore

/// Colors of a copied text in the panel. The hue stays, the brightness changes until the text is easy to read in both themes.
enum FormattedColors {
    /// The least bright light background and the brightest dark one, with a code block or a table heading on it and any window behind the glass.
    static let lightBack = FormattedText.RGB(0.89, 0.89, 0.89), darkBack = FormattedText.RGB(0.2, 0.2, 0.2)
    private static let contrast = 4.5
    /// A marked place has the usual color of text on it.
    private static let markContrast = 7.0

    static func text(_ color: FormattedText.RGB) -> NSColor {
        adaptive(light: ns(readable(color, isDark: false)), dark: ns(readable(color, isDark: true)))
    }
    static func back(_ color: FormattedText.RGB) -> NSColor {
        adaptive(light: ns(quiet(color, isDark: false)), dark: ns(quiet(color, isDark: true)))
    }

    /// A letter with a color of its own on a marked place
    static func text(_ color: FormattedText.RGB, on mark: FormattedText.RGB) -> NSColor {
        func make(_ isDark: Bool) -> NSColor {
            let back = mark == StylePalette.highlight ? isDark ? .init(0x534E2D) : mark : quiet(mark, isDark: isDark)
            return ns(mixed(color, with: isDark ? 1 : 0) { ratio($0, back) >= contrast })
        }
        return adaptive(light: make(false), dark: make(true))
    }
    /// The yellow of the button "Highlight" has its own colors.
    static func highlight(_ color: FormattedText.RGB) -> NSColor {
        color == StylePalette.highlight ? NSColor(named: "highlight") ?? back(color) : back(color)
    }

    // The pale backgrounds of a white page would be gray on dark. There the deep color shines through.
    static func panel(_ panel: FormattedText.Panel) -> (back: NSColor, sign: NSColor) {
        (
            adaptive(light: ns(panel.color), dark: ns(panel.signColor).withAlphaComponent(0.24)),
            adaptive(light: ns(panel.signColor), dark: ns(readable(panel.signColor, isDark: true)))
        )
    }
    static func status(_ status: FormattedText.Status) -> (back: NSColor, text: NSColor) {
        let (back, text) = status.colors
        return (adaptive(light: ns(back), dark: ns(text).withAlphaComponent(0.62)), adaptive(light: ns(text), dark: ns(back)))
    }

    /// Code and headings of tables
    static let fill = adaptive(
        light: NSColor(srgbRed: 0.08, green: 0.11, blue: 0.16, alpha: 0.07),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09)
    )

    private static func ns(_ color: FormattedText.RGB) -> NSColor {
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
    }

    /// A change of the theme applies at the next drawing.
    private static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    static func readable(_ color: FormattedText.RGB, isDark: Bool) -> FormattedText.RGB {
        let back = isDark ? darkBack : lightBack
        let end = isDark ? 1.0 : 0.0
        // On dark a deep color first becomes as bright as it can, so that it does not turn gray.
        let brightest = max(color.red, color.green, color.blue)
        let color =
            isDark && brightest > 0 && ratio(color, back) < contrast
            ? FormattedText.RGB(color.red / brightest, color.green / brightest, color.blue / brightest) : color
        return mixed(color, with: end) { ratio($0, back) >= contrast }
    }

    static func quiet(_ color: FormattedText.RGB, isDark: Bool) -> FormattedText.RGB {
        let text = isDark ? FormattedText.RGB(0.95, 0.957, 0.969) : FormattedText.RGB(0.106, 0.118, 0.137)
        return mixed(color, with: isDark ? 0 : 1) { ratio($0, text) >= markContrast }
    }

    private static func mixed(_ color: FormattedText.RGB, with end: Double, until isEnough: (FormattedText.RGB) -> Bool)
        -> FormattedText.RGB
    {
        var result = color
        var part = 0.0
        while !isEnough(result), part < 1 {
            part = min(part + 0.04, 1)
            func channel(_ value: Double) -> Double { value + (end - value) * part }
            result = .init(channel(color.red), channel(color.green), channel(color.blue))
        }
        return result
    }

    static func ratio(_ a: FormattedText.RGB, _ b: FormattedText.RGB) -> Double {
        func light(_ color: FormattedText.RGB) -> Double {
            let linear = [color.red, color.green, color.blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (first, second) = (light(a), light(b))
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}
