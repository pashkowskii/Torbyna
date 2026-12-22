/// Language of `code` items. The raw values are stored in the `language` column, so they must not change.
public enum ClipLanguage: String, CaseIterable, Sendable {
    case go, ruby, typescript, javascript, sql, python, swift, bash, zsh
}

/// Item type together with the language. Only code has a language.
public struct ClipType: Hashable, Sendable {
    public let kind: ClipKind
    public let language: ClipLanguage?

    private init(kind: ClipKind, language: ClipLanguage?) {
        self.kind = kind
        self.language = language
    }

    public init(_ kind: ClipKind) {
        self.init(kind: kind, language: nil)
    }

    public static func code(_ language: ClipLanguage?) -> ClipType {
        ClipType(kind: .code, language: language)
    }

    /// Images and files have a fixed type. Only text can be corrected manually.
    public var isChangeable: Bool { kind != .image && kind != .file }

    /// All options in the order of the "Type or Language" screen.
    public static let allOptions: [ClipType] =
        [ClipType(.text)]
        + ClipLanguage.allCases.map { .code($0) }
        + [.code(nil)]
        + [.json, .url, .command, .email, .uuid, .color].map { ClipType($0) }
}
