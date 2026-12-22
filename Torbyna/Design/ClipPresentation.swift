import TorbynaCore
import SwiftUI

/// Shared icons, colors and labels for the list, filters, preview and VoiceOver.
struct ClipPresentation: Equatable {
    enum Sign: Equatable {
        case monogram(String)
        case symbol(String)
        /// A square filled with the color stored in the item.
        case swatch
    }

    let type: ClipType
    let sign: Sign
    let colorName: String

    init(_ type: ClipType) {
        self.type = type
        (sign, colorName) = switch type.kind {
        case .text: (.monogram("Aa"), "typeText")
        case .json: (.symbol("curlybraces"), "typeJSON")
        case .url: (.symbol("link"), "typeURL")
        case .command: (.symbol("terminal"), "typeCommand")
        case .email: (.symbol("envelope"), "typeEmail")
        case .uuid: (.symbol("number"), "typeUUID")
        case .color: (.swatch, "typeText")
        case .image: (.symbol("photo"), "typeImage")
        case .file: (.symbol("doc"), "typeFile")
        case .code:
            switch type.language {
            case .go: (.monogram("GO"), "typeGo")
            case .ruby: (.monogram("RB"), "typeRuby")
            case .typescript: (.monogram("TS"), "typeTypeScript")
            case .javascript: (.monogram("JS"), "typeJavaScript")
            case .sql: (.symbol("cylinder.split.1x2"), "typeSQL")
            case .python: (.monogram("PY"), "typePython")
            case .swift: (.monogram("SW"), "typeSwift")
            case .bash: (.monogram("SH"), "typeBash")
            case .zsh: (.monogram("ZSH"), "typeZsh")
            case nil: (.symbol("chevron.left.forwardslash.chevron.right"), "typeCode")
            }
        }
    }

    func label(_ l10n: L10n) -> String {
        switch type.kind {
        case .text: l10n("Text")
        case .json: "JSON"
        case .url: l10n("Link")
        case .command: l10n("Command")
        case .email: l10n("Email")
        case .uuid: "UUID"
        case .color: l10n("Color")
        case .image: l10n("Image")
        case .file: l10n("File")
        case .code: type.language.map { "\(l10n("Code")) · \(Self.name(of: $0))" } ?? l10n("Code")
        }
    }

    var isMonospaced: Bool { ![.text, .url, .email, .image, .file].contains(type.kind) }
    var color: Color { Color(colorName) }

    static func name(of language: ClipLanguage) -> String {
        switch language {
        case .go: "Go"
        case .ruby: "Ruby"
        case .typescript: "TypeScript"
        case .javascript: "JavaScript"
        case .sql: "SQL"
        case .python: "Python"
        case .swift: "Swift"
        case .bash: "Bash"
        case .zsh: "Zsh"
        }
    }
}

struct ClipIcon: View {
    let type: ClipType
    /// The item text. Needed only for the color swatch.
    var content = ""
    var size: CGFloat = 32

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let presentation = ClipPresentation(type)
        sign(presentation)
            .foregroundStyle(presentation.color)
            .frame(width: size, height: size)
            .background(presentation.color.opacity(colorScheme == .dark ? 0.20 : 0.13))
            // The opaque backing keeps the sign contrast on the selected row too.
            .background(Theme.background)
            .clipShape(.rect(cornerRadius: size / 4))
            .accessibilityHidden(true)
    }

    @ViewBuilder private func sign(_ presentation: ClipPresentation) -> some View {
        switch presentation.sign {
        case .monogram(let text):
            Text(verbatim: text).font(.system(size: (text.count > 2 ? 11 : 13) * size / 32, weight: .bold))
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 15 * size / 32, weight: .medium))
        case .swatch:
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(hexCode: content) ?? Color(hexCode: "#8B5CF6")!)
                .strokeBorder(Theme.text, lineWidth: 1.5)
                .frame(width: size * 20 / 32, height: size * 20 / 32)
        }
    }
}

/// The icon of a saved item. An image shows its thumbnail.
struct ItemIcon: View {
    let model: PanelModel
    let id: UUID
    let type: ClipType
    let content: String
    @State private var thumbnail: CGImage?

    var body: some View {
        if type.kind == .image {
            ZStack {
                ClipIcon(type: type)
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 2).resizable().scaledToFill()
                        .frame(width: 32, height: 32)
                        .clipShape(.rect(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line) }
                }
            }
            .task(id: id) { thumbnail = await model.thumbnail(id) }
        } else {
            ClipIcon(type: type, content: content)
        }
    }
}

extension ClipSummary {
    func title(_ l10n: L10n) -> String { match ?? (snippet.isEmpty ? l10n("Only spaces or line breaks") : snippet) }
}

extension Color {
    /// #RGB or #RRGGBB.
    init?(hexCode: String) {
        let trimmed = hexCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        var digits = String(trimmed.dropFirst())
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        self.init(
            .sRGB,
            red: Double(value >> 16 & 0xFF) / 255,
            green: Double(value >> 8 & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
