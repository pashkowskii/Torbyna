import AppKit
import Testing
import TorbynaCore

@testable import Torbyna

/// Text has a contrast of at least 4.5:1 and icons of 3:1, whatever is behind the panel.
@MainActor
struct ContrastTests {
    nonisolated struct Surface: Sendable, CustomTestStringConvertible {
        let isDark, isGlass: Bool
        /// "Increase Contrast" of macOS. The panel has no glass then.
        var hasHighContrast = false
        /// What the glass of a popover makes of a white and of a black window behind it, measured on macOS 26.6.
        var glass: ClosedRange<Double> { isDark ? 0.130...0.847 : 0.349...0.966 }
        var backs: [RGB] { isGlass ? [glass.lowerBound, glass.upperBound].map { RGB($0, $0, $0) } : [RGB(0, 0, 0)] }
        var testDescription: String {
            "\(isDark ? "dark" : "light"), \(isGlass ? "glass" : "solid")\(hasHighContrast ? ", high contrast" : "")"
        }
    }

    struct RGB {
        let red, green, blue: Double
        var alpha = 1.0

        init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

        @MainActor init(_ name: String, isDark: Bool, hasHighContrast: Bool = false) throws {
            var color: NSColor?
            let names: [NSAppearance.Name] =
                hasHighContrast ? [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] : [.aqua, .darkAqua]
            NSAppearance(named: names[isDark ? 1 : 0])!.performAsCurrentDrawingAppearance {
                color = NSColor(named: name)?.usingColorSpace(.sRGB)
            }
            let found = try #require(color)
            self.init(found.redComponent, found.greenComponent, found.blueComponent)
            alpha = found.alphaComponent
        }

        func over(_ back: RGB, alpha: Double? = nil) -> RGB {
            let alpha = alpha ?? self.alpha
            return RGB(
                red * alpha + back.red * (1 - alpha),
                green * alpha + back.green * (1 - alpha),
                blue * alpha + back.blue * (1 - alpha)
            )
        }

        private var luminance: Double {
            let linear = [red, green, blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }

        func contrast(to other: RGB) -> Double {
            let (a, b) = (luminance, other.luminance)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
    }

    /// The types, the languages and the parts of code.
    static let typeColors = Set(
        ClipKind.allCases.map { ClipPresentation(ClipType($0)).colorName }
            + ClipPresentation.languages.map { ClipPresentation(.code($0)).colorName }
            + SyntaxRun.Role.allCases.map(\.colorName)
    ).subtracting(["text"])

    nonisolated static let surfaces = [false, true].flatMap { dark in
        [false, true].map { Surface(isDark: dark, isGlass: $0) } + [Surface(isDark: dark, isGlass: false, hasHighContrast: true)]
    }

    @Test(arguments: surfaces) func everythingIsReadable(on surface: Surface) throws {
        func color(_ name: String) throws -> RGB { try RGB(name, isDark: surface.isDark, hasHighContrast: surface.hasHighContrast) }
        func fill(_ name: String) throws -> RGB { try color(surface.isGlass ? name + "Glass" : name) }
        func check(_ front: String, on back: RGB, _ place: String, atLeast wanted: Double = 4.5) throws {
            let contrast = try color(front).contrast(to: back)
            #expect(contrast >= wanted, "\(front) on \(place): \(contrast)")
        }
        for back in surface.backs {
            let panel = try fill("background").over(back)
            let sidebar = try fill("sidebar").over(panel)
            let control = try fill("control").over(panel)
            let block = try fill("block").over(panel)
            let selection = try fill("selection")
            for text in ["text", "textSecondary"] {
                try check(text, on: panel, "panel")
                try check(text, on: sidebar, "sidebar")
                try check(text, on: control, "control")
                try check(text, on: block, "block")
                try check(text, on: selection.over(panel), "selected row")
                try check(text, on: color("hover").over(panel), "row under the mouse")
            }
            try check("text", on: selection.over(sidebar), "selected section")
            try check("textSecondary", on: selection.over(sidebar), "selected section")
            for text in ["accent", "danger"] {
                try check(text, on: block, "block")
                try check(text, on: control, "control", atLeast: text == "danger" ? 4.5 : 3)
            }
            try check("accent", on: panel, "panel")
            try check("accent", on: sidebar, "sidebar", atLeast: 3)
            try check("accent", on: selection.over(sidebar), "selected section", atLeast: 3)
            for name in Self.typeColors {
                try check(name, on: block, "block")
                try check(name, on: color(name).over(panel, alpha: surface.isDark ? 0.20 : 0.11), "its sign", atLeast: 3)
                try check(name, on: color("signSelected"), "its sign in the selected row")
            }
        }
        try check("onAccent", on: color("accent"), "the main button")
        try check("onAccent", on: color("danger"), "the button that deletes")
        try check("onWarning", on: color("warning"), "a banner")
        try check("text", on: color("mark"), "a found word")
        for text in ["text", "textSecondary", "accent", "danger"] { try check(text, on: color("popup"), "a question") }
        // Its background is of this theme, the button of the other one.
        let toast = try color("toast")
        let button = try RGB("accent", isDark: !surface.isDark, hasHighContrast: surface.hasHighContrast)
        let words = surface.isDark ? try RGB("text", isDark: false, hasHighContrast: surface.hasHighContrast) : RGB(1, 1, 1)
        for front in [words, button] { #expect(front.contrast(to: toast) >= 4.5) }
    }

    /// Any color of a copied text becomes readable, also in a code block and in the heading of a table.
    @Test(arguments: surfaces) func colorsOfCopiedTextAreReadable(on surface: Surface) throws {
        let steps = stride(from: 0.0, through: 1, by: 0.25)
        let isDark = surface.isDark
        let colors = steps.flatMap { red in steps.flatMap { green in steps.map { FormattedText.RGB(red, green, $0) } } }
        for back in surface.backs {
            let block = try RGB(surface.isGlass ? "blockGlass" : "block", isDark: isDark).over(
                RGB(surface.isGlass ? "backgroundGlass" : "background", isDark: isDark).over(back)
            )
            let filled = isDark ? RGB(1, 1, 1).over(block, alpha: 0.09) : RGB(0.08, 0.11, 0.16).over(block, alpha: 0.07)
            for color in colors {
                let shown = FormattedColors.readable(color, isDark: isDark)
                let least = [block, filled].map { RGB(shown.red, shown.green, shown.blue).contrast(to: $0) }.min() ?? 0
                if least < 4.5 { Issue.record("\(color): \(least)") }
            }
            for name in ["text", "textSecondary", "accent"] {
                #expect(try RGB(name, isDark: isDark).contrast(to: filled) >= 4.5, "\(name)")
            }
        }
        for color in colors {
            let back = FormattedColors.quiet(color, isDark: isDark)
            #expect(try RGB("text", isDark: isDark).contrast(to: RGB(back.red, back.green, back.blue)) >= 6.9)
        }
    }

    @Test func glassNeedsTheSystemAndNoSettingAgainstIt() {
        #expect(PanelGlass.isUsed(isAvailable: true, reducesTransparency: false, increasesContrast: false))
        #expect(!PanelGlass.isUsed(isAvailable: false, reducesTransparency: false, increasesContrast: false))
        #expect(!PanelGlass.isUsed(isAvailable: true, reducesTransparency: true, increasesContrast: false))
        #expect(!PanelGlass.isUsed(isAvailable: true, reducesTransparency: false, increasesContrast: true))
    }
}
