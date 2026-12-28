import Foundation

/// What stands between texts that are pasted together.
public enum ClipSeparator: String, CaseIterable, Sendable {
    case newLine, blankLine, space, comma

    /// The texts themselves never change. A text that already ends with a new line or a space does not get another one.
    func text(after previous: String) -> String {
        switch self {
        case .comma: return ", "
        case .space: return previous.last?.isWhitespace == true ? "" : " "
        case .newLine, .blankLine:
            let there = previous.reversed().prefix(2).prefix(while: \.isNewline).count
            return String(repeating: "\n", count: max((self == .newLine ? 1 : 2) - there, 0))
        }
    }

    /// The texts stay in one line if they have no line breaks of their own.
    var isInLine: Bool { self == .space || self == .comma }
}

/// Several texts as one, in the given order.
public struct JoinedText: Equatable, Sendable {
    public struct Part: Sendable {
        let text: String
        public let formats: ClipFormats?
        /// Code keeps its indents also in apps that remove spaces from a formatted text.
        public let isCode: Bool
        /// See `ClipItem.isConcealed`.
        let isConcealed: Bool

        public init(_ text: String, formats: ClipFormats? = nil, isCode: Bool = false, isConcealed: Bool = false) {
            (self.text, self.formats, self.isCode, self.isConcealed) = (text, formats, isCode, isConcealed)
        }
    }

    public let text: String
    /// Where every part begins in the UTF-16 form of `text`. An empty part begins together with the next one.
    public let starts: [Int]
    /// The places of passwords, line by line
    public let secrets: [NSRange]
    /// The text with the formatting of its parts. `nil` if no part has any.
    public let formats: ClipFormats?
    /// The same with the marks that tell where the parts begin. It is only for the preview.
    private let marked: ClipFormats?
    /// The pictures of Safari and Mail are not in their HTML.
    private let archives: [Data]

    public init(_ parts: [Part], separator: ClipSeparator) {
        var text = ""
        var starts: [Int] = []
        var secrets: [NSRange] = []
        var length = 0
        for part in parts {
            if !part.text.isEmpty, !text.isEmpty {
                let between = separator.text(after: text)
                text += between
                length += between.utf16.count
            }
            starts.append(length)
            for range in SecretFinder.ranges(in: part.text, isConcealed: part.isConcealed) {
                secrets += Self.lines(of: range, in: part.text as NSString).map {
                    NSRange(location: $0.location + length, length: $0.length)
                }
            }
            text += part.text
            length += part.text.utf16.count
        }
        (self.text, self.starts, self.secrets) = (text, starts, secrets)
        let pieces =
            parts.contains { $0.formats != nil }
            ? parts.enumerated().filter { !$0.element.text.isEmpty }.map { Piece($0.element, number: $0.offset, separator) } : []
        let isFormatted = pieces.contains(where: \.isFormatted)
        formats = isFormatted ? Self.formats(pieces, separator, text, hasMarks: false) : nil
        marked = isFormatted ? Self.formats(pieces, separator, text, hasMarks: true) : nil
        archives = isFormatted ? parts.compactMap(\.formats).flatMap(WebArchive.find) : []
    }

    /// How the text with its formatting looks. The paragraphs know the number of their part, see `FormattedText.Paragraph.part`.
    public func reading() -> FormattedText.Reading { marked.map { FormattedText.read($0, text: text, archives: { archives }) } ?? .plain }

    /// The same password may look different across line breaks in a formatted text.
    private static func lines(of range: NSRange, in text: NSString) -> [NSRange] {
        var result: [NSRange] = []
        var start = range.location
        while start < NSMaxRange(range) {
            let end = text.rangeOfCharacter(from: .newlines, range: NSRange(location: start, length: NSMaxRange(range) - start))
            let stop = end.length > 0 ? end.location : NSMaxRange(range)
            if stop > start { result.append(NSRange(location: start, length: stop - start)) }
            start = stop + max(end.length, 1)
        }
        return result
    }

    // MARK: HTML

    private struct Piece {
        let number: Int, html: String, isFormatted: Bool

        init(_ part: Part, number: Int, _ separator: ClipSeparator) {
            self.number = number
            let isInLine = separator.isInLine && !part.text.contains(where: \.isNewline)
            if let html = part.formats.flatMap({ JoinedText.html(of: $0, text: part.text, isInLine: isInLine) }) {
                (self.html, isFormatted) = (html, true)
            } else {
                (html, isFormatted) = (JoinedText.html(of: part), false)
            }
        }
    }

    private static func formats(_ pieces: [Piece], _ separator: ClipSeparator, _ text: String, hasMarks: Bool) -> ClipFormats? {
        var html = "<meta charset=\"utf-8\">"
        for (index, piece) in pieces.enumerated() {
            if separator.isInLine {
                html += (index > 0 ? separator == .comma ? ", " : " " : "") + piece.html
            } else {
                if index > 0, separator == .blankLine { html += "<div><br></div>" }
                html += "<div\(hasMarks ? " \(HTMLReader.partMark)=\"\(piece.number)\"" : "")>\(piece.html)</div>"
            }
        }
        return ClipFormats([
            [.init(type: "public.html", data: Data(html.utf8)), .init(type: "public.utf8-plain-text", data: Data(text.utf8))]
        ])
    }

    /// `nil` if the formats have no document with this text.
    private static func html(of formats: ClipFormats, text: String, isInLine: Bool) -> String? {
        let letters = text.unicodeScalars.lazy.filter { !$0.properties.isWhitespace }.count
        for read in [htmlSource, rtfSource] {
            var html = ""
            var found = 0
            for entries in formats.items {
                guard let source = read(entries), let part = try? HTMLRewriter.fragment(source, isInLine: isInLine) else { continue }
                html += formats.items.count > 1 && !isInLine ? "<div>\(part.html)</div>" : part.html
                found += part.letters
            }
            // The same rule as for the preview of one text.
            if !html.isEmpty, found * 10 >= letters * 7 { return html }
        }
        return nil
    }

    private static func htmlSource(_ entries: [ClipFormats.Entry]) -> String? { FormattedText.htmlData(entries).map(HTMLReader.text) }
    private static func rtfSource(_ entries: [ClipFormats.Entry]) -> String? {
        FormattedText.rtfData(entries).flatMap { RTFReader.html($0, isPacked: $1) }
    }

    /// A plain text next to formatted ones
    private static func html(of part: Part) -> String {
        let text = part.text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let escaped = HTMLRewriter.escaped(text)
        let isAddress = (text.hasPrefix("https://") || text.hasPrefix("http://")) && !text.contains(where: \.isWhitespace)
        if isAddress { return "<a href=\"\(HTMLRewriter.escaped(text, inQuotes: true))\">\(escaped)</a>" }
        // Browsers skip the first line break in this tag.
        if part.isCode, text.contains("\n") { return "<pre>\(text.hasPrefix("\n") ? "\n" : "")\(escaped)</pre>" }
        let lines = escaped.replacingOccurrences(of: "\n", with: "<br>")
        return text.contains("  ") || text.contains("\t") || text.contains("\n ") || text.hasPrefix(" ")
            ? "<span style=\"white-space: pre-wrap\">\(lines)</span>" : lines
    }
}
