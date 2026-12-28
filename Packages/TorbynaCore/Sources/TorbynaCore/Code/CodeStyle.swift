import Foundation

/// How code of one type is usually written. The text itself says more, so this helps only where it says nothing.
public struct CodeStyle: Equatable, Sendable {
    let usesTabs: Bool
    /// The number of spaces in one level.
    public let step: Int
    /// The signs that begin and end a string.
    let quotes: Set<unichar>

    public init(_ type: ClipType) {
        let language = type.language
        usesTabs = language.map(Self.tabs.contains) ?? false
        step = language.map(Self.fourSpaces.contains) == true ? 4 : 2
        var quotes: Set<unichar> = [Self.double]
        if type.kind != .json {
            if language.map(Self.otherApostrophe.contains) != true { quotes.insert(Self.single) }
            if language.map(Self.backticks.contains) != false { quotes.insert(Self.backtick) }
        }
        self.quotes = quotes
    }

    static let double: unichar = 34, single: unichar = 39, backtick: unichar = 96

    private static let tabs: Set<ClipLanguage> = [.go, .gomod, .makefile]
    /// Their style guides and formatters take four spaces. The others and unknown code take two.
    private static let fourSpaces: Set<ClipLanguage> = [
        .python, .java, .kotlin, .csharp, .c, .cpp, .objectivec, .swift, .rust, .php, .perl, .groovy, .powershell, .batch, .julia, .zig,
        .erlang, .nginx, .dockerfile, .go, .gomod, .makefile
    ]
    /// Here an apostrophe is not a pair: a lifetime, a quoted symbol, a part of a name or of a sentence.
    private static let otherApostrophe: Set<ClipLanguage> = [
        .rust, .clojure, .haskell, .latex, .markdown, .batch, .csv, .diff, .log, .ignorefile
    ]
    private static let backticks: Set<ClipLanguage> = [
        .javascript, .jsx, .typescript, .tsx, .vue, .svelte, .go, .bash, .zsh, .sql, .ruby, .perl, .php, .kotlin, .scala, .markdown
    ]
}
