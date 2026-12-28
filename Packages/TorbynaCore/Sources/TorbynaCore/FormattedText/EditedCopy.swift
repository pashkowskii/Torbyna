import Foundation

/// A copy that can be written again with the changes of the user. Making it takes some time for a long text, so it is made once, not in the main thread.
public struct EditedCopy: Sendable {
    public struct Result: Sendable {
        /// HTML, the plain text and, if the copy had it and the same change could be made there, RTF
        public let formats: ClipFormats
        public let text: String
        /// The document could not be changed in its place. Fonts and sizes that the preview does not show are lost.
        public let isWrittenAnew: Bool
        /// Macros and mentions that only their app understands are usual words now.
        public let losesMacros: Bool
    }

    /// The copy has data that only its app understands. An edited text cannot have it.
    public let losesPrivateData: Bool
    /// How many macros and mentions the HTML has, and whether their app reads them from there
    private let macros: Int, areMacrosInHTML: Bool
    private let html: HTMLWriter?, rtf: [(type: String, writer: RTFWriter)]
    /// The line breaks of a text that had no formatting. `nil` if it had some.
    private let lineEnd: String?

    /// A text without formatting that gets its first styles
    public init(plain text: String) {
        (losesPrivateData, macros, areMacrosInHTML, html, rtf) = (false, 0, false, nil, [])
        lineEnd = text.contains("\r\n") ? "\r\n" : "\n"
    }

    /// - Parameter shown: how the preview reads the copy
    public init(_ formats: ClipFormats, shown: FormattedText) {
        lineEnd = nil
        losesPrivateData = formats.items.joined().contains { !Self.known.contains($0.type) }
        let own = formats.items.compactMap(FormattedText.htmlData).map(HTMLReader.text)
        (macros, areMacrosInHTML) = (own.reduce(0) { $0 + Self.macros(in: $1) }, own.contains { $0.contains("data-pm-slice") })
        html =
            [FormattedText.htmlData, FormattedText.rtfHTML].lazy.compactMap { read in Self.document(formats, read) }.compactMap {
                HTMLWriter($0, shown: shown)
            }.first
        let entries = formats.items.count == 1 ? formats.items[0] : []
        rtf = ["public.rtf", "com.apple.flat-rtfd"].compactMap { type in
            entries.first { $0.type == type }.flatMap { RTFWriter($0.data, isPacked: type != "public.rtf", shown: shown) }.map {
                (type, $0)
            }
        }
    }

    /// Formats that have the same text in another form, and what tells where it is from
    private static let known: Set<String> = [
        "public.html", "Apple HTML pasteboard type", "public.rtf", "NeXT Rich Text Format v1.0 pasteboard type", "com.apple.flat-rtfd",
        "NeXT RTFD pasteboard type", "com.apple.webarchive", "Apple Web Archive pasteboard type",
        "public.utf8-plain-text", "public.utf16-external-plain-text", "public.utf16-plain-text", "com.apple.traditional-mac-plain-text",
        "NSStringPboardType", "public.url", "public.url-name", "org.chromium.source-url"
    ]

    /// Atlassian editors, Slack and others mark them each in their own way.
    private static let marks: [[UInt8]] = {
        let nodes = ["mention", "status", "date", "extension", "inlineExtension", "bodiedExtension", "inlineCard", "blockCard"]
        let others = ["data-extension-type=", "data-member-id=", "data-macro-name=", "data-type=\"mention\""]
        return (nodes.map { "data-node-type=\"\($0)\"" } + others).map { Array($0.lowercased().utf8) }
    }()
    private static let macro = Array("<ac:structured-macro".utf8)

    /// The tags with such a mark. A tag may have megabytes of an image inside.
    static func macros(in html: String) -> Int {
        guard html.contains("data-") || html.contains("ac:structured-macro") else { return 0 }
        let bytes = Array(html.utf8)
        func small(_ byte: UInt8) -> UInt8 { (65...90).contains(byte) ? byte + 32 : byte }
        func has(_ word: [UInt8], _ place: Int) -> Bool {
            place + word.count <= bytes.count && word.indices.allSatisfy { small(bytes[place + $0]) == word[$0] }
        }
        var result = 0
        var place = 0
        while let start = bytes[place...].firstIndex(of: UInt8(ascii: "<")) {
            place = start + 1
            guard place < bytes.count, (97...122).contains(small(bytes[place])) else { continue }
            var isMacro = has(macro, start)
            place += 1
            let end = bytes[place...].firstIndex { $0 == UInt8(ascii: "<") || $0 == UInt8(ascii: ">") } ?? bytes.count
            // Every mark begins with this letter.
            while !isMacro, let next = bytes[place..<end].firstIndex(where: { $0 | 32 == 100 }) {
                isMacro = marks.contains { has($0, next) }
                place = next + 1
            }
            place = end
            if isMacro { result += 1 }
        }
        return result
    }

    /// Several items of the pasteboard are one document, like in the preview.
    private static func document(_ formats: ClipFormats, _ read: ([ClipFormats.Entry]) -> Data?) -> String? {
        if formats.items.count == 1 { return read(formats.items[0]).map(page) }
        let parts = formats.items.compactMap { read($0).map(HTMLReader.text) }.compactMap {
            try? HTMLRewriter.fragment($0, isInLine: false).html
        }
        return parts.isEmpty ? nil : "<meta charset=\"utf-8\">" + parts.map { "<div>\($0)</div>" }.joined()
    }

    /// The result is always written in UTF-8.
    private static func page(_ data: Data) -> String {
        let text = HTMLReader.text(of: data)
        guard String(data: data, encoding: .utf8) == nil else { return text }
        return text.replacing(/(?i)charset\s*=\s*["']?[A-Za-z0-9_-]+/, with: "charset=utf-8", maxReplacements: 1)
    }

    public func write(_ text: EditedText) -> Result {
        let plain = lineEnd == "\r\n" ? text.plainText.replacingOccurrences(of: "\n", with: "\r\n") : text.plainText
        let page = html?.write(text) ?? HTMLWriter.whole(text)
        var entries = [ClipFormats.Entry(type: "public.html", data: Data(page.html.utf8))]
        for (type, writer) in rtf { if let data = writer.write(text) { entries.append(.init(type: type, data: data)) } }
        // The HTML is always there, so these are formats.
        entries.append(.init(type: "public.utf8-plain-text", data: Data(plain.utf8)))
        return Result(
            formats: ClipFormats([entries])!,
            text: plain,
            isWrittenAnew: page.isWrittenAnew && lineEnd == nil,
            losesMacros: macros > 0 && (!areMacrosInHTML || Self.macros(in: page.html) < macros)
        )
    }
}

extension FormattedText {
    static func rtfHTML(_ entries: [ClipFormats.Entry]) -> Data? {
        rtfData(entries).flatMap { RTFReader.html($0, isPacked: $1) }.map { Data($0.utf8) }
    }
}
