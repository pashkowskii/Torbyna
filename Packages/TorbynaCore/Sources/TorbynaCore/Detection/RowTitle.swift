import Foundation

/// The first line of a row in the list. Only for display: the content does not change.
struct RowTitle: Equatable, Sendable {
    /// Increase it when the rules here or `SecretFinder` change: the titles of all saved items are made again.
    static let version = 2
    static let limit = 300
    /// The beginning of a text where a meaningful line is looked for.
    private static let searchedLength = 100_000

    let text: String
    /// The places of passwords in `text`, see `SecretFinder`.
    let secrets: [NSRange]
    /// The item has a password somewhere, maybe not in the title.
    let hasSecrets: Bool

    /// - Parameter imageText: the text recognized in the image.
    static func make(_ content: ClipContent, type: ClipType, imageText: String? = nil, isConcealed: Bool = false) -> RowTitle {
        switch content {
        case .text(let text): return make(text, type, isConcealed)
        case .image(let info): return make(imageText: imageText, width: info.width, height: info.height, isConcealed: isConcealed)
        case .files(let urls):
            return RowTitle(
                text: String(urls.map(\.lastPathComponent).joined(separator: ", ").prefix(limit)),
                secrets: [],
                hasSecrets: false
            )
        }
    }

    /// The first line that has at least three letters, otherwise the size.
    static func make(imageText: String?, width: Int, height: Int, isConcealed: Bool) -> RowTitle {
        guard let imageText else { return RowTitle(text: "\(width) × \(height)", secrets: [], hasSecrets: isConcealed) }
        let source = TitleSource(imageText)
        guard let line = source.lines(limit: .max).first(where: { source.string($0).count { $0.isLetter } >= 3 }) else {
            return RowTitle(
                text: "\(width) × \(height)",
                secrets: [],
                hasSecrets: isConcealed || !SecretFinder.ranges(in: imageText, isRecognized: true).isEmpty
            )
        }
        return make([.part(line)], source, isConcealed, isRecognized: true)
    }

    private static func make(_ text: String, _ type: ClipType, _ isConcealed: Bool) -> RowTitle {
        let source = TitleSource(text)
        let pieces: [TitlePiece] =
            switch type.kind {
            case .json: source.json()
            case .code: source.code(type.language, limit: searchedLength)
            default: []
            }
        return make(pieces.isEmpty ? source.firstLine().map { [.part($0)] } ?? [] : pieces, source, isConcealed)
    }

    /// Puts the parts of the text together and finds the passwords in them: the words that reveal one may be left out of the title.
    private static func make(_ pieces: [TitlePiece], _ source: TitleSource, _ isConcealed: Bool, isRecognized: Bool = false) -> RowTitle {
        var title = ""
        var places: [(shown: NSRange, original: NSRange)] = []
        var length = 0
        for piece in pieces where length < limit {
            switch piece {
            case .text(let text): title += text
            case .part(let range):
                let part = source.beginning(of: range, limit: limit - length)
                places.append((NSRange(location: title.utf16.count, length: part.length), part))
                title += source.string(part)
            }
            length = title.utf16.count
        }
        if isConcealed { return RowTitle(text: title, secrets: SecretFinder.ranges(in: title, isConcealed: true), hasSecrets: true) }
        let all = SecretFinder.ranges(in: source.text, isRecognized: isRecognized)
        var secrets = SecretFinder.ranges(in: title, isRecognized: isRecognized)
        for place in places {
            for secret in all {
                let part = NSIntersectionRange(secret, place.original)
                if part.length > 0 {
                    secrets.append(NSRange(location: part.location - place.original.location + place.shown.location, length: part.length))
                }
            }
        }
        return RowTitle(text: title, secrets: SecretFinder.merged(secrets), hasSecrets: !all.isEmpty || !secrets.isEmpty)
    }
}

enum TitlePiece {
    /// Copied from the item.
    case part(NSRange)
    case text(String)
}

/// Finds the parts of a text that make its title.
struct TitleSource {
    let text: String
    private let string: NSString

    init(_ text: String) {
        self.text = text
        string = text as NSString
    }

    func string(_ range: NSRange) -> String { string.substring(with: range) }

    /// Does not cut a letter or an emoji in two.
    func beginning(of range: NSRange, limit: Int) -> NSRange {
        guard range.length > limit else { return range }
        let end = string.rangeOfComposedCharacterSequence(at: range.location + limit).location
        return NSRange(location: range.location, length: max(0, end - range.location))
    }

    /// Non-empty lines without the spaces around them.
    func lines(limit: Int) -> some Sequence<NSRange> {
        var place = 0
        return AnyIterator {
            while place < min(string.length, limit) {
                let line = string.lineRange(for: NSRange(location: place, length: 0))
                place = NSMaxRange(line)
                if let line = trimmed(line) { return line }
            }
            return nil
        }
    }

    func firstLine() -> NSRange? { lines(limit: .max).first { _ in true } }

    private func isSpace(_ place: Int) -> Bool {
        Unicode.Scalar(string.character(at: place)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }

    private func trimmed(_ range: NSRange) -> NSRange? {
        var start = range.location
        var end = NSMaxRange(range)
        while start < end, isSpace(start) { start += 1 }
        while end > start, isSpace(end - 1) { end -= 1 }
        return start < end ? NSRange(location: start, length: end - start) : nil
    }

    private func indent(of line: NSRange) -> Int {
        line.location - string.lineRange(for: NSRange(location: line.location, length: 0)).location
    }

    private func match(_ pattern: NSRegularExpression, _ range: NSRange) -> NSTextCheckingResult? {
        pattern.firstMatch(in: text, range: range)
    }

    // MARK: JSON

    /// The beginning of the object in one line.
    func json() -> [TitlePiece] {
        guard let first = firstLine() else { return [] }
        // A code block may stand before it.
        let opening = string.rangeOfCharacter(
            from: CharacterSet(charactersIn: "{["),
            range: NSRange(location: first.location, length: string.length - first.location)
        )
        guard opening.location != NSNotFound else { return [] }
        let (quote, slash) = (UInt16(UInt8(ascii: "\"")), UInt16(UInt8(ascii: "\\")))
        let (open, close) = (Set("{[".utf16), Set("}],:".utf16))
        var pieces: [TitlePiece] = []
        var start = opening.location
        var place = start
        var length = 0
        var isInString = false
        var last: UInt16 = 0
        func add(_ end: Int) {
            guard end > start else { return }
            pieces.append(.part(NSRange(location: start, length: end - start)))
            length += end - start
        }
        while place < string.length, length + place - start < RowTitle.limit {
            let character = string.character(at: place)
            if isInString, character == slash {
                place += 2
                continue
            }
            if character == quote { isInString.toggle() }
            // Usual spaces inside of a string belong to it.
            guard isSpace(place), !isInString || character != 32 else {
                (last, place) = (character, place + 1)
                continue
            }
            add(place)
            while place < string.length, isSpace(place) { place += 1 }
            start = place
            if place < string.length, isInString || !open.contains(last) && !close.contains(string.character(at: place)) {
                pieces.append(.text(" "))
                length += 1
            }
        }
        add(place < string.length ? string.rangeOfComposedCharacterSequence(at: place).location : string.length)
        return pieces
    }

    // MARK: Code

    func code(_ language: ClipLanguage?, limit: Int) -> [TitlePiece] {
        let named: [TitlePiece] =
            switch language {
            case .env: variables(limit)
            case .dockercompose: services(limit)
            case .kubernetes: resources(limit)
            case .githubactions: topValue("name", in: Array(lines(limit: limit))).map { [.part($0)] } ?? []
            default: []
            }
        return named.isEmpty ? meaningfulLine(CodeSyntax(language), limit).map { [.part($0)] } ?? [] : named
    }

    private func joined(_ parts: [NSRange]) -> [TitlePiece] {
        // More names than this do not fit anyway.
        parts.prefix(100).enumerated().flatMap { $0 == 0 ? [.part($1)] : [.text(", "), .part($1)] }
    }

    /// The names of the variables of an .env file, never their values.
    private func variables(_ limit: Int) -> [TitlePiece] {
        var names: [NSRange] = []
        var end = 0
        for line in lines(limit: limit) where line.location >= end {
            guard let match = match(Self.variable, line) else { continue }
            names.append(match.range(at: 1))
            // A value in quotation marks may take several lines, for example a key.
            let value = NSMaxRange(match.range)
            guard value < NSMaxRange(line), ["\"", "'"].contains(string.substring(with: NSRange(location: value, length: 1))) else {
                continue
            }
            let mark = string.substring(with: NSRange(location: value, length: 1))
            let closing = string.range(of: mark, range: NSRange(location: value + 1, length: string.length - value - 1))
            if closing.location != NSNotFound { end = closing.location }
        }
        return joined(names)
    }

    private static let variable = try! NSRegularExpression(pattern: #"^(?:export\s+)?([A-Za-z_][\w.-]*)[ \t]*=[ \t]*"#)

    /// The names of the services of a Docker Compose file.
    private func services(_ limit: Int) -> [TitlePiece] {
        var names: [NSRange] = []
        var level: Int?
        var isInside = false
        for line in lines(limit: limit) where string.character(at: line.location) != UInt16(UInt8(ascii: "#")) {
            let indent = indent(of: line)
            if indent == 0 {
                isInside = match(Self.servicesKey, line) != nil
            } else if isInside, indent == level ?? indent, let match = match(Self.key, line) {
                level = indent
                names.append(unquoted(match.range(at: 1)))
            }
        }
        return joined(names)
    }

    private static let servicesKey = try! NSRegularExpression(pattern: #"^services:\s*(#.*)?$"#)
    private static let key = try! NSRegularExpression(pattern: #"^("[^"]+"|'[^']+'|[\w.-]+):(\s|$)"#)

    /// The kind and the name of every resource in a Kubernetes file.
    private func resources(_ limit: Int) -> [TitlePiece] {
        let documents = Array(lines(limit: limit)).split { string($0) == "---" }
        var pieces: [TitlePiece] = []
        for document in documents.prefix(100) {
            guard let kind = topValue("kind", in: document),
                let metadata = document.firstIndex(where: { indent(of: $0) == 0 && string($0).hasPrefix("metadata:") })
            else { continue }
            let children = document[(metadata + 1)...].prefix { indent(of: $0) > 0 }
            guard let level = children.map(indent).min(), let name = value("name", in: children.filter { indent(of: $0) == level }) else {
                continue
            }
            pieces += (pieces.isEmpty ? [] : [.text(", ")]) + [.part(kind), .text(" "), .part(name)]
        }
        return pieces
    }

    private func topValue(_ name: String, in lines: some Sequence<NSRange>) -> NSRange? {
        value(name, in: lines.filter { indent(of: $0) == 0 })
    }

    /// The value of a YAML key without quotation marks and a comment.
    private func value(_ name: String, in lines: [NSRange]) -> NSRange? {
        for line in lines where string(line).hasPrefix(name + ":") {
            guard let value = trimmed(NSRange(location: line.location + name.utf16.count + 1, length: line.length - name.utf16.count - 1)),
                let match = match(Self.yamlValue, value)
            else { continue }
            return unquoted(match.range(at: 1))
        }
        return nil
    }

    private static let yamlValue = try! NSRegularExpression(pattern: #"^("[^"]+"|'[^']+'|[^\s#"'|>&*{\[].*?)(\s+#.*)?$"#)

    private func unquoted(_ range: NSRange) -> NSRange {
        let first = string.substring(with: NSRange(location: range.location, length: 1))
        return range.length > 2 && ["\"", "'"].contains(first) ? NSRange(location: range.location + 1, length: range.length - 2) : range
    }

    /// The first line that says something: not a comment, an import or a lone bracket.
    private func meaningfulLine(_ syntax: CodeSyntax, _ limit: Int) -> NSRange? {
        var end = 0
        for line in lines(limit: limit) where NSMaxRange(line) > end {
            // Something may follow a comment or a header in the same line.
            var rest: NSRange? = line.location >= end ? line : trimmed(NSRange(location: end, length: NSMaxRange(line) - end))
            while let part = rest {
                guard let skipped = skipped(part, syntax) else { return part }
                guard skipped < NSMaxRange(part) else {
                    end = skipped
                    break
                }
                rest = trimmed(NSRange(location: skipped, length: NSMaxRange(part) - skipped))
            }
        }
        return nil
    }

    /// Where the part without a meaning ends, maybe several lines later. `nil` if the line says something.
    private func skipped(_ line: NSRange, _ syntax: CodeSyntax) -> Int? {
        let end = NSMaxRange(line)
        for (opening, closing) in syntax.blocks where string.range(of: opening, options: .anchored, range: line).location != NSNotFound {
            let start = line.location + opening.utf16.count
            let found = string.range(of: closing, range: NSRange(location: start, length: string.length - start))
            return found.location == NSNotFound ? string.length : NSMaxRange(found)
        }
        if let header = match(CodeSyntax.header, line) { return NSMaxRange(header.range) }
        if match(CodeSyntax.meaningless, line) != nil || syntax.comment.map({ match($0, line) != nil }) == true { return end }
        guard let imports = syntax.imports else { return nil }
        if match(imports, line) != nil { return self.end(ofStatement: line) }
        // const { a, b } = require("x") in several lines
        guard syntax.hasRequire, match(CodeSyntax.destructuring, line) != nil else { return nil }
        let statement = self.end(ofStatement: line)
        return match(imports, NSRange(location: line.location, length: statement - line.location)) == nil ? nil : statement
    }

    /// The end of the line where all brackets are closed again.
    private func end(ofStatement line: NSRange) -> Int {
        var line = line
        var depth = 0
        while true {
            for place in line.location..<NSMaxRange(line) {
                switch Unicode.Scalar(string.character(at: place)) {
                case "(", "{": depth += 1
                case ")", "}": depth -= 1
                default: break
                }
            }
            let isContinued = string.character(at: NSMaxRange(line) - 1) == UInt16(UInt8(ascii: "\\"))
            guard depth > 0 || isContinued else { return NSMaxRange(line) }
            var next: NSRange?
            var place = NSMaxRange(string.lineRange(for: NSRange(location: line.location, length: 0)))
            while next == nil, place < string.length {
                let range = string.lineRange(for: NSRange(location: place, length: 0))
                (next, place) = (trimmed(range), NSMaxRange(range))
            }
            guard let next else { return string.length }
            line = next
        }
    }
}

/// Comments and imports of a language.
private struct CodeSyntax {
    /// Comments with a beginning and an end.
    var blocks: [(String, String)] = []
    /// A comment that takes the rest of the line.
    var comment: NSRegularExpression?
    var imports: NSRegularExpression?
    var hasRequire = false

    /// Lines that say nothing in any language: brackets only, a separator, the frame of a code block, a script header.
    static let meaningless = pattern(#"^(?:[\[\](){}<>;,\s]+|---|(?:```|~~~).*|#!.*)$"#)
    /// Something may follow these in the same line.
    static let header = pattern(#"(?i)^(?:<\?xml\b[^>]*>|<!doctype\b[^>]*>|<\?php\b)"#)
    static let destructuring = pattern(#"^(?:const|let|var)\s*\{[^}]*$"#)

    private static func pattern(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

    // The second form continues a comment that began before the copied part.
    private static let slashes = pattern(#"^(?://|\*(?:\s|/|$))"#)
    private static let hash = pattern(#"^#"#)
    private static let dashes = pattern(#"^--"#)
    private static let percent = pattern(#"^%"#)
    private static let semicolon = pattern(#"^;"#)
    private static let anyComment = pattern(#"^(?://|\*(?:\s|/|$)|#\s|--\s)"#)
    private static let slashesOrHash = pattern(#"^(?://|\*(?:\s|/|$)|#(?!\[))"#)
    private static let iniComment = pattern(#"^[#;]"#)
    private static let batchComment = pattern(#"(?i)^(?:@?rem(?:\s|$)|::)"#)

    private static let imports = pattern(#"^(?:package|import)\s"#)
    private static let scriptImports = pattern(
        #"^(?:import\s*(?:["'{*]|type\s|[\w$]+\s*(?:,|from\s|=\s*require))|(?:const|let|var)\s[^=]*=\s*require\(\s*["'][^"']*["']\s*\)[\w.]*;?$|["']use (?:strict|client|server)["'];?$)"#
    )
    private static let swiftImports = pattern(#"^(?:@\w+\s+)*(?:(?:public|package|internal|private|fileprivate)\s+)?import\s"#)
    private static let pythonImports = pattern(#"^(?:import\s|from\s+[\w.]+\s+import\b)"#)
    private static let includes = pattern(#"^(?:#\s*(?:include|import)\b|#pragma once|@import\s|using\s[\w:\s]+;$|import\s[\w.:<>"]+;$)"#)
    private static let csharpImports = pattern(#"^(?:global\s+)?using\s+(?:static\s+)?[\w.]+(?:\s*=\s*[^;(]+)?;$|^namespace\s+[\w.]+;$"#)
    private static let rustImports = pattern(#"^(?:pub(?:\([\w\s:]+\))?\s+)?(?:use|extern\s+crate)\s"#)
    private static let phpImports = pattern(
        #"^(?:(?:use|namespace)\s[^;]*(?:;|$)|(?:require|include)(?:_once)?[\s(]|declare\s*\(strict_types)"#
    )
    private static let rubyImports = pattern(#"^require(?:_relative)?[\s(]"#)
    private static let perlImports = pattern(#"^(?:package|use|require)\s[^;{]*;"#)
    private static let luaImports = pattern(#"^(?:local\s+[\w\s,]+=\s*)?require\s*[("'\[]"#)
    private static let rImports = pattern(#"^(?:library|require)\s*\("#)
    private static let elixirImports = pattern(#"^(?:import|require|alias|use)\s"#)
    private static let juliaImports = pattern(#"^(?:using|import)\s"#)
    private static let powershellImports = pattern(#"(?i)^(?:using\s+(?:namespace|module)|import-module)\s"#)
    private static let zigImports = pattern(#"^(?:pub\s+)?const\s+\w+\s*=\s*@import\([^)]*\)[\w.]*;$"#)
    private static let protoImports = pattern(#"^(?:syntax|edition)\s*=|^(?:package|import)\s"#)
    private static let styleImports = pattern(#"^@(?:import|use|forward|charset)\s"#)
    private static let anyImports = pattern(
        #"^(?:(?:package|import|using|use|require(?:_relative)?)\s+["'<{(*\w.:\\/@-]+;?$|#include\b|from\s+[\w.]+\s+import\b|import\s.*\sfrom\s+["'])"#
    )

    init(_ language: ClipLanguage?) {
        let c = ("/*", "*/")
        let html = ("<!--", "-->")
        switch language {
        case nil: (blocks, comment, imports) = ([c, html], Self.anyComment, Self.anyImports)
        case .go, .java, .kotlin, .dart, .scala, .groovy: (blocks, comment, imports) = ([c], Self.slashes, Self.imports)
        case .typescript, .tsx, .javascript, .jsx: (blocks, comment, imports, hasRequire) = ([c], Self.slashes, Self.scriptImports, true)
        case .swift: (blocks, comment, imports) = ([c], Self.slashes, Self.swiftImports)
        case .c, .cpp, .objectivec: (blocks, comment, imports) = ([c], Self.slashes, Self.includes)
        case .csharp: (blocks, comment, imports) = ([c], Self.slashes, Self.csharpImports)
        case .rust: (blocks, comment, imports) = ([c], Self.slashes, Self.rustImports)
        case .php: (blocks, comment, imports) = ([c], Self.slashesOrHash, Self.phpImports)
        case .zig: (comment, imports) = (Self.slashes, Self.zigImports)
        case .protobuf: (blocks, comment, imports) = ([c], Self.slashes, Self.protoImports)
        case .gomod: (blocks, comment) = ([c], Self.slashes)
        case .css, .scss: (blocks, comment, imports) = ([c], Self.slashes, Self.styleImports)
        // A description at the beginning of a file is not code either.
        case .python: (blocks, comment, imports) = ([("\"\"\"", "\"\"\""), ("'''", "'''")], Self.hash, Self.pythonImports)
        case .ruby, .gemfile: (blocks, comment, imports) = ([("=begin", "\n=end")], Self.hash, Self.rubyImports)
        case .perl: (comment, imports) = (Self.hash, Self.perlImports)
        case .r: (comment, imports) = (Self.hash, Self.rImports)
        case .elixir: (comment, imports) = (Self.hash, Self.elixirImports)
        case .julia: (blocks, comment, imports) = ([("#=", "=#")], Self.hash, Self.juliaImports)
        case .powershell: (blocks, comment, imports) = ([("<#", "#>")], Self.hash, Self.powershellImports)
        case .cmake: (blocks, comment) = ([("#[[", "]]")], Self.hash)
        case .terraform: (blocks, comment) = ([c], Self.slashesOrHash)
        case .bash, .zsh, .graphql, .yaml, .dockercompose, .kubernetes, .githubactions, .dockerfile, .toml, .env, .nginx, .makefile,
            .ignorefile:
            comment = Self.hash
        case .ini: comment = Self.iniComment
        case .sql: (blocks, comment) = ([c], Self.dashes)
        case .lua: (blocks, comment, imports) = ([("--[[", "]]")], Self.dashes, Self.luaImports)
        case .haskell: (blocks, comment, imports) = ([("{-", "-}")], Self.dashes, Self.imports)
        case .erlang, .latex: comment = Self.percent
        case .clojure: comment = Self.semicolon
        case .batch: comment = Self.batchComment
        case .html, .xml, .vue, .svelte: blocks = [html]
        case .erb: blocks = [html, ("<%#", "%>")]
        // Their first line says the most. A heading of Markdown is not a comment.
        case .markdown, .csv, .diff, .log: break
        }
    }
}
