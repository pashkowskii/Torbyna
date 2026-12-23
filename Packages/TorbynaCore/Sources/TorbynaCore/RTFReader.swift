import AppKit

/// RTF is read by the system. It cannot name anything on the internet that would be loaded.
enum RTFReader {
    static func paragraphs(_ data: Data, isPacked: Bool) throws -> [FormattedText.Paragraph]? {
        // The reading takes about a second for every 10 MB. Pictures are the largest part of packed files.
        guard data.count <= (isPacked ? 20_000_000 : 3_000_000) else { throw FormattedText.TooLarge() }
        return try autoreleasepool {
            guard let text = try? NSAttributedString(data: data, options: [.documentType: isPacked ? NSAttributedString.DocumentType.rtfd : .rtf], documentAttributes: nil) else { return nil }
            guard text.length <= FormattedText.limits.letters else { throw FormattedText.TooLarge() }
            return paragraphs(text)
        }
    }

    /// The same document as HTML. `nil` if it cannot be read or is too large.
    static func html(_ data: Data, isPacked: Bool) -> String? {
        guard data.count <= (isPacked ? 20_000_000 : 3_000_000) else { return nil }
        return autoreleasepool {
            guard let text = try? NSAttributedString(data: data, options: [.documentType: isPacked ? NSAttributedString.DocumentType.rtfd : .rtf], documentAttributes: nil) else { return nil }
            let html = try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue])
            return html.flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    static func paragraphs(_ text: NSAttributedString) -> [FormattedText.Paragraph] {
        var result: [FormattedText.Paragraph] = [], numbers = Numbers()
        let string = text.string as NSString
        var start = 0
        while start < string.length {
            var end = 0, contentsEnd = 0
            string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
            result.append(paragraph(text, NSRange(location: start, length: contentsEnd - start), &numbers))
            start = end
        }
        return result
    }

    private struct Numbers {
        var tables: [ObjectIdentifier: Int] = [:]
        /// The last number of every list
        var items: [ObjectIdentifier: Int] = [:]
    }

    /// Word writes the signs of lists as a text between two tabs.
    nonisolated(unsafe) private static let writtenMarker = /\t([•◦▪●∙⁃·o]|\d{1,3}[.)]?|[A-Za-z][.)])\t/

    private static func paragraph(_ text: NSAttributedString, _ range: NSRange, _ numbers: inout Numbers) -> FormattedText.Paragraph {
        var result = FormattedText.Paragraph(), range = range
        let place = min(range.location, text.length - 1)
        if let style = text.attribute(.paragraphStyle, at: place, effectiveRange: nil) as? NSParagraphStyle {
            result.alignment = style.alignment == .center ? .center : style.alignment == .right ? .right : .natural
            result.hasGap = style.paragraphSpacing >= 3
            if style.headerLevel > 0 { result.kind = .heading(min(style.headerLevel, 6)) }
            if let block = style.textBlocks.compactMap({ $0 as? NSTextTableBlock }).first {
                let id = ObjectIdentifier(block.table), table = numbers.tables[id] ?? numbers.tables.count
                numbers.tables[id] = table
                var cell = FormattedText.Cell(table: table, row: block.startingRow, column: block.startingColumn, rows: max(block.rowSpan, 1), columns: max(block.columnSpan, 1))
                cell.fill = block.backgroundColor.flatMap { color($0, isBack: true) }
                result.cell = cell
            }
            let line = (text.string as NSString).substring(with: range), written = line.prefixMatch(of: writtenMarker)
            if let list = style.textLists.last {
                let id = ObjectIdentifier(list), number = numbers.items[id].map { $0 + 1 } ?? max(list.startingItemNumber, 1)
                numbers.items[id] = number
                result.level = min(style.textLists.count, 9)
                result.marker = marker(written.map { String($0.1) } ?? list.marker(forItemNumber: number))
            } else if let written {
                result.level = min(max(Int((style.headIndent / 36).rounded()), 1), 9)
                result.marker = marker(String(written.1))
            }
            if let written {
                let length = String(written.0).utf16.count
                range = NSRange(location: range.location + length, length: range.length - length)
            }
        }
        var isCode = range.length > 0
        text.enumerateAttributes(in: range) { attributes, part, _ in
            let run = run((text.string as NSString).substring(with: part), attributes)
            if !run.style.isCode { isCode = false }
            result.append(run)
        }
        if isCode, result.kind == .body, result.cell == nil, result.marker == nil {
            result.kind = .code
            for index in result.runs.indices { result.runs[index].style.isCode = false }
        }
        return result
    }

    private static func marker(_ sign: String) -> String {
        let sign = sign.trimmingCharacters(in: .whitespaces)
        if ["", "⁃", "●", "∙", "·", "o"].contains(sign) { return "•" }
        return sign.allSatisfy { $0.isNumber || $0.isLetter } ? sign.prefix(12) + "." : String(sign.prefix(12))
    }

    private static func run(_ text: String, _ attributes: [NSAttributedString.Key: Any]) -> FormattedText.Run {
        if let attachment = attributes[.attachment] as? NSTextAttachment, text.contains("\u{FFFC}") {
            return FormattedText.Run(text: "\u{FFFC}", style: .init(), picture: .init(host: nil, name: attachment.fileWrapper?.preferredFilename.map { String($0.prefix(80)) }))
        }
        var style = FormattedText.Style(), size: Double?
        if let font = attributes[.font] as? NSFont {
            let traits = font.fontDescriptor.symbolicTraits
            (style.isBold, style.isItalic, style.isCode) = (traits.contains(.bold), traits.contains(.italic), traits.contains(.monoSpace) || font.isFixedPitch)
            size = font.pointSize
        }
        style.isUnderlined = (attributes[.underlineStyle] as? Int ?? 0) != 0
        style.isStruck = (attributes[.strikethroughStyle] as? Int ?? 0) != 0
        style.baseline = (attributes[.superscript] as? Int ?? 0).signum()
        style.color = (attributes[.foregroundColor] as? NSColor).flatMap { color($0) }
        style.highlight = (attributes[.backgroundColor] as? NSColor).flatMap { color($0, isBack: true) }
        if let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String { style.link = String(link.prefix(2_000)) }
        let clean = String(String.UnicodeScalarView(text.unicodeScalars.map { ["\u{A0}", "\u{2028}", "\u{2029}", "\u{85}", "\u{B}", "\u{C}", "\u{FFFC}", "\0"].contains($0) ? " " : $0 }))
        return FormattedText.Run(text: clean, style: style, size: size)
    }

    private static func color(_ color: NSColor, isBack: Bool = false) -> FormattedText.RGB? {
        guard let color = color.usingColorSpace(.sRGB), color.alphaComponent >= 0.15 else { return nil }
        func unit(_ value: CGFloat) -> Double { min(max(value, 0), 1) }
        let result = FormattedText.RGB(unit(color.redComponent), unit(color.greenComponent), unit(color.blueComponent))
        return (isBack ? result.isGrayBack : result.isGray) ? nil : result
    }
}
