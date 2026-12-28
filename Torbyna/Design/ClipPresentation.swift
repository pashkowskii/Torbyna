import SwiftUI
import TorbynaCore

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
    /// What the name of a copied file says, for example "Go" or "PDF".
    private let fileType: String?
    private let fileSet: FileSet

    init(_ item: ClipSummary) { self.init(item.type, fileNames: item.fileNames, fileSet: item.fileSet) }

    init(_ type: ClipType, fileNames: [String] = [], fileSet: FileSet = .single(isImage: false)) {
        self.type = type
        self.fileSet = fileSet
        // Several files have a sign of their own. What they are is in the label.
        let files: (Sign, String)? =
            switch fileSet {
            case .single(let isImage): isImage ? (.symbol("photo"), "typeImage") : nil
            case .images: (.symbol("photo.on.rectangle.angled"), "typeImage")
            case .files: (.symbol("doc.on.doc"), "typeFile")
            case .mixed: (.symbol("doc.richtext"), "typeFile")
            }
        if type.kind == .file, let files {
            (sign, colorName) = files
            fileType = fileSet == .mixed ? nil : Self.fileType(fileNames)?.name
            return
        }
        if type.kind == .file, let file = Self.fileType(fileNames) {
            fileType = file.name
            if let known = file.type {
                (sign, colorName) = (Self(known).sign, Self(known).colorName)
                return
            }
        } else {
            fileType = nil
        }
        (sign, colorName) =
            switch type.kind {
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
                case .tsx: (.monogram("TSX"), "typeTypeScript")
                case .javascript: (.monogram("JS"), "typeJavaScript")
                case .jsx: (.monogram("JSX"), "typeJavaScript")
                case .sql: (.symbol("cylinder.split.1x2"), "typeSQL")
                case .python: (.monogram("PY"), "typePython")
                case .swift: (.monogram("SW"), "typeSwift")
                case .bash: (.monogram("SH"), "typeBash")
                case .zsh: (.monogram("ZSH"), "typeZsh")
                case .java: (.monogram("JV"), "typeJSON")
                case .kotlin: (.monogram("KT"), "typeUUID")
                case .c: (.monogram("C"), "typeTypeScript")
                case .cpp: (.monogram("C++"), "typeURL")
                case .csharp: (.monogram("C#"), "typeCode")
                case .objectivec: (.monogram("OC"), "typeBash")
                case .rust: (.monogram("RS"), "typeJSON")
                case .php: (.monogram("PHP"), "typeSQL")
                case .dart: (.monogram("DA"), "typeGo")
                case .scala: (.monogram("SC"), "typeRuby")
                case .lua: (.monogram("LUA"), "typeTypeScript")
                case .perl: (.monogram("PL"), "typeEmail")
                case .r: (.monogram("R"), "typeURL")
                case .elixir: (.monogram("EX"), "typeCode")
                case .erlang: (.monogram("ERL"), "typeRuby")
                case .haskell: (.monogram("HS"), "typeZsh")
                case .clojure: (.monogram("CLJ"), "typePython")
                case .groovy: (.monogram("GV"), "typeImage")
                case .powershell: (.monogram("PS"), "typeEmail")
                case .batch: (.monogram("BAT"), "typeBash")
                case .julia: (.monogram("JL"), "typeUUID")
                case .zig: (.monogram("ZIG"), "typeJavaScript")
                case .html: (.monogram("HTML"), "typeSwift")
                case .css: (.monogram("CSS"), "typeURL")
                case .scss: (.monogram("SCSS"), "typeUUID")
                case .vue: (.monogram("VUE"), "typeCommand")
                case .svelte: (.monogram("SV"), "typeSwift")
                case .erb: (.monogram("ERB"), "typeRuby")
                case .graphql: (.monogram("GQL"), "typeUUID")
                case .yaml: (.monogram("YAML"), "typeRuby")
                case .dockercompose: (.symbol("square.stack.3d.up"), "typeTypeScript")
                case .kubernetes: (.monogram("K8S"), "typeTypeScript")
                case .githubactions: (.symbol("play.circle"), "typeText")
                case .dockerfile: (.symbol("shippingbox"), "typeURL")
                case .toml: (.monogram("TOML"), "typeJSON")
                case .ini: (.symbol("gearshape"), "typeBash")
                case .env: (.symbol("key"), "typeJavaScript")
                case .xml: (.monogram("XML"), "typeJSON")
                case .nginx: (.monogram("NGX"), "typeCommand")
                case .terraform: (.monogram("TF"), "typeCode")
                case .makefile: (.symbol("hammer"), "typeFile")
                case .cmake: (.monogram("CM"), "typeCommand")
                case .csv: (.symbol("tablecells"), "typeCommand")
                case .protobuf: (.monogram("PB"), "typeImage")
                case .gomod: (.monogram("MOD"), "typeGo")
                case .gemfile: (.monogram("GEM"), "typeRuby")
                case .ignorefile: (.symbol("eye.slash"), "typeFile")
                case .markdown: (.monogram("MD"), "typeText")
                case .latex: (.monogram("TEX"), "typeImage")
                case .diff: (.symbol("plus.forwardslash.minus"), "typePython")
                case .log: (.symbol("text.alignleft"), "typeFile")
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
        case .file:
            switch fileSet {
            case .single: named(l10n("File"))
            case .images: named(l10n("Images"))
            case .files: named(l10n("Files"))
            case .mixed: l10n("Files, images")
            }
        case .code:
            type.language.map { $0.isFormat ? Self.name(of: $0) : "\(l10n("Code")) · \(Self.name(of: $0))" } ?? l10n("Code")
        }
    }

    private func named(_ kind: String) -> String { fileType.map { "\(kind) · \($0)" } ?? kind }

    var isMonospaced: Bool { ![.text, .url, .email, .image, .file].contains(type.kind) }
    var color: Color { Color(colorName) }

    /// All languages, then all formats, by name.
    static let languages = ClipLanguage.allCases.sorted {
        $0.isFormat == $1.isFormat ? name(of: $0).localizedStandardCompare(name(of: $1)) == .orderedAscending : !$0.isFormat
    }

    /// Several files have a type only if it is the same for all of them.
    private static func fileType(_ names: [String]) -> (name: String, type: ClipType?)? {
        let types = Set(names.map { FileTypes.ofFile($0) })
        if types.count == 1, let type = types.first ?? nil { return (type.language.map(name(of:)) ?? "JSON", type) }
        let endings = Set(names.map { ($0 as NSString).pathExtension.uppercased() })
        guard endings.count == 1, let ending = endings.first, (1...5).contains(ending.count),
            ending.allSatisfy({ $0.isASCII && $0.isLetter || $0.isNumber })
        else { return nil }
        return (ending, nil)
    }

    static func name(of language: ClipLanguage) -> String {
        switch language {
        case .go: "Go"
        case .ruby: "Ruby"
        case .typescript: "TypeScript"
        case .tsx: "TSX"
        case .javascript: "JavaScript"
        case .jsx: "JSX"
        case .sql: "SQL"
        case .python: "Python"
        case .swift: "Swift"
        case .bash: "Bash"
        case .zsh: "Zsh"
        case .java: "Java"
        case .kotlin: "Kotlin"
        case .c: "C"
        case .cpp: "C++"
        case .csharp: "C#"
        case .objectivec: "Objective-C"
        case .rust: "Rust"
        case .php: "PHP"
        case .dart: "Dart"
        case .scala: "Scala"
        case .lua: "Lua"
        case .perl: "Perl"
        case .r: "R"
        case .elixir: "Elixir"
        case .erlang: "Erlang"
        case .haskell: "Haskell"
        case .clojure: "Clojure"
        case .groovy: "Groovy"
        case .powershell: "PowerShell"
        case .batch: "Batch"
        case .julia: "Julia"
        case .zig: "Zig"
        case .html: "HTML"
        case .css: "CSS"
        case .scss: "SCSS"
        case .vue: "Vue"
        case .svelte: "Svelte"
        case .erb: "ERB"
        case .graphql: "GraphQL"
        case .yaml: "YAML"
        case .dockercompose: "Docker Compose"
        case .kubernetes: "Kubernetes"
        case .githubactions: "GitHub Actions"
        case .dockerfile: "Dockerfile"
        case .toml: "TOML"
        case .ini: "INI"
        case .env: ".env"
        case .xml: "XML"
        case .nginx: "Nginx"
        case .terraform: "Terraform"
        case .makefile: "Makefile"
        case .cmake: "CMake"
        case .csv: "CSV"
        case .protobuf: "Protobuf"
        case .gomod: "go.mod"
        case .gemfile: "Gemfile"
        case .ignorefile: ".gitignore"
        case .markdown: "Markdown"
        case .latex: "LaTeX"
        case .diff: "Diff"
        case .log: "Log"
        }
    }
}

extension ClipPresentation {
    /// The sign for a menu. A menu takes its own theme, so the color is found when the image is drawn.
    @MainActor var menuImage: NSImage? {
        let color = NSColor(named: colorName) ?? .labelColor
        switch sign {
        case .symbol(let name):
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .medium).applying(.init(paletteColors: [color])))
        case .monogram(let text):
            return NSImage(size: NSSize(width: 24, height: 16), flipped: false) { frame in
                let font = NSFont.systemFont(ofSize: text.count > 3 ? 8 : text.count > 2 ? 9 : 11, weight: .bold)
                let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
                let size = string.size()
                string.draw(at: NSPoint(x: (frame.width - size.width) / 2, y: (frame.height - size.height) / 2))
                return true
            }
        case .swatch: return NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
        }
    }
}

struct ClipIcon: View {
    let type: ClipType
    /// The item text. Needed only for the color swatch.
    var content = ""
    var size: CGFloat = 32
    var fileNames: [String] = []
    var fileSet = FileSet.single(isImage: false)
    /// In the selected row the sign has its own background, otherwise its contrast is too low.
    var isSelected = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let presentation = ClipPresentation(type, fileNames: fileNames, fileSet: fileSet)
        sign(presentation)
            .foregroundStyle(presentation.color)
            .frame(width: size, height: size)
            .background(isSelected ? Theme.signSelected : presentation.color.opacity(colorScheme == .dark ? 0.20 : 0.11))
            .clipShape(.rect(cornerRadius: size < 26 ? 7 : size < 30 ? 8 : 10))
            .accessibilityHidden(true)
    }

    @ViewBuilder private func sign(_ presentation: ClipPresentation) -> some View {
        switch presentation.sign {
        case .monogram(let text):
            Text(verbatim: text).font(
                .system(size: (size < 30 ? [4: 8, 3: 9] : [4: 9, 3: 11])[text.count, default: size < 30 ? 11 : 13], weight: .bold)
            )
        case .symbol(let name):
            Image(systemName: name).font(.system(size: size < 30 ? 13 : 15, weight: .medium))
        case .swatch:
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(hexCode: content) ?? Color(hexCode: "#8B5CF6")!)
                .strokeBorder(Theme.text, lineWidth: 1.5)
                .frame(width: size * 20 / 32, height: size * 20 / 32)
        }
    }
}

/// The small picture on the right side of a row.
struct RowThumbnail: View {
    let model: PanelModel
    let id: UUID
    var isFile = false
    /// The parts of the image to blur.
    let hiddenAreas: [ImageArea]
    @State private var thumbnail: CGImage?

    var body: some View {
        Theme.line
            .overlay { if let thumbnail { Image(decorative: thumbnail, scale: 2).resizable().scaledToFill().onPaper(thumbnail) } }
            .frame(width: 44, height: 28)
            .clipShape(.rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line) }
            .accessibilityHidden(true)
            .task(id: HiddenImage(id: id, areas: hiddenAreas)) {
                let new = await model.images.thumbnail(id, isFile: isFile, hiding: hiddenAreas)
                // An earlier one may come later and would show what is hidden now.
                if !Task.isCancelled { thumbnail = new }
            }
    }
}

extension ClipSummary {
    /// The name of a file stays in the title. The found line is shown under it.
    var fileMatch: String? { type.kind == .file ? match : nil }

    func title(_ l10n: L10n) -> String {
        (fileMatch == nil ? match : nil) ?? (snippet.isEmpty ? l10n("Only spaces or line breaks") : snippet)
    }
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
