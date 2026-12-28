import Foundation

/// Makes a part of a page that can stand next to parts of other pages: tags are closed, styles are in the tags. Nothing that the copy shows is left out.
struct HTMLRewriter {
    /// - Parameter isInLine: leaves out the tags that start a new line. Throws if that is not possible.
    static func fragment(_ html: String, isInLine: Bool) throws -> (html: String, letters: Int) {
        var writer = HTMLRewriter(isInLine: isInLine)
        try HTMLTokens.read(html) { try writer.take($0) }
        writer.close(all: 0)
        return (writer.result, writer.letters)
    }

    static func escaped(_ text: String, inQuotes: Bool = false) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for sign in text.unicodeScalars {
            switch sign {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"" where inQuotes: result += "&quot;"
            case "\0": break
            default: result.unicodeScalars.append(sign)
            }
        }
        return result
    }

    private struct NotPossible: Error {}

    private let isInLine: Bool
    private var result = "", letters = 0
    private var stack: [String] = []
    private var rules: [String: String] = [:]

    private init(isInLine: Bool) { self.isInLine = isInLine }

    /// They are about the whole page. Their content stays.
    private static let ofPage: Set<String> = ["html", "head", "body", "meta", "link", "base"]
    private static let empty: Set<String> = ["br", "img", "hr", "input", "col", "wbr", "area", "embed", "source", "track", "param"]
    /// A tag of the first set ends an open tag of the same set, unless there is one of the others between them.
    private static let ends: [(Set<String>, until: Set<String>)] = [
        (["li"], ["ul", "ol", "menu", "table"]), (["dt", "dd"], ["dl", "table"]), (["td", "th"], ["table"]), (["tr"], ["table"]),
        (["thead", "tbody", "tfoot"], ["table"]),
        (["p"], ["div", "td", "th", "li", "blockquote", "table", "section", "article"])
    ]
    private static let depth = 1_000

    private mutating func take(_ token: HTMLTokens.Token) throws {
        switch token {
        case .placedText: break
        case .text(let text):
            letters += text.unicodeScalars.lazy.filter { !$0.properties.isWhitespace }.count
            result += Self.escaped(text)
        case .css(let css): add(css)
        case .open(let name, let attributes): try open(name, attributes)
        case .close(let name):
            if name == "br" { return try open(name, [:]) }
            if let place = stack.lastIndex(of: name) { close(all: place) }
        }
    }

    private mutating func close(all place: Int) { while stack.count > place { result += "</\(stack.removeLast())>" } }

    private mutating func open(_ name: String, _ attributes: [String: String]) throws {
        guard !Self.ofPage.contains(name), name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-:_".contains($0)) }) else {
            return
        }
        // Browsers add it only for old programs.
        if name == "br", attributes["class"] == "Apple-interchange-newline" { return }
        // A picture in a file of another app cannot be reached.
        if name == "img", let source = attributes["src"], source.hasPrefix("file:") || source.hasPrefix("cid:") || source.isEmpty { return }
        var name = name
        if isInLine {
            if ["table", "hr", "img"].contains(name) { throw NotPossible() }
            if name == "br" {
                result += " "
                return
            }
            if name == "pre" { name = "code" } else if HTMLReader.blocks.contains(name) { return }
        }
        for (names, borders) in Self.ends where names.contains(name) {
            if let place = stack.lastIndex(where: { names.contains($0) || borders.contains($0) }), names.contains(stack[place]) {
                close(all: place)
            }
        }
        result += "<\(name)"
        let style = style(of: name, attributes)
        for key in attributes.keys.sorted() where key != "style" {
            // The classes belong to the styles that are in the tags now.
            guard key != HTMLReader.partMark, !key.hasPrefix("on"), rules.isEmpty || key != "class", let value = attributes[key],
                key.allSatisfy({ $0.isASCII && !"\"'<>`".contains($0) })
            else { continue }
            if ["href", "xlink:href", "action", "formaction"].contains(key), LinkAddress.isRefused(value) { continue }
            result += " \(key)=\"\(Self.escaped(value, inQuotes: true))\""
        }
        if !style.isEmpty { result += " style=\"\(Self.escaped(style, inQuotes: true))\"" }
        result += ">"
        guard !Self.empty.contains(name) else { return }
        guard stack.count < Self.depth else { throw NotPossible() }
        stack.append(name)
    }

    // MARK: Styles

    /// Only simple selectors, the same as in the preview: a tag, a class or both. The other ones depend on the rest of the page.
    private mutating func add(_ css: String) {
        for (names, style) in HTMLStyleSheet.rules(css) where !style.isEmpty {
            for name in names { rules[name, default: ""] += (rules[name] == nil ? "" : "; ") + style }
        }
    }

    /// The last one of several values wins, so the style of the tag itself goes last.
    private func style(of name: String, _ attributes: [String: String]) -> String {
        guard !rules.isEmpty else { return attributes["style"] ?? "" }
        let classes = attributes["class"]?.lowercased().split(whereSeparator: \.isWhitespace).prefix(10).map(String.init) ?? []
        let found = [rules[name]] + classes.map { rules["." + $0] } + classes.map { rules[name + "." + $0] } + [attributes["style"]]
        return found.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "; ")
    }
}
