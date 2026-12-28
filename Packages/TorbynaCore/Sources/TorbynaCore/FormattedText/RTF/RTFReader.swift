import AppKit

/// RTF is read by the system. It cannot name anything on the internet that would be loaded.
enum RTFReader {
    /// Almost all of it are pictures, which are not decoded here.
    static let largestPacked = 100_000_000
    /// The reading takes about a second for every 10 MB.
    private static let largest = 3_000_000

    /// The only way to give RTF to the system.
    static func open(_ data: Data, isPacked: Bool = false) -> NSAttributedString? {
        var safe = data
        if isPacked {
            guard let file = RTFWriter.file(of: data) else { return nil }
            let new = disarmed(file)
            guard let package = new == file ? data : RTFWriter.packed(data, new) else { return nil }
            safe = package
        } else {
            safe = disarmed(data)
        }
        return try? NSAttributedString(
            data: safe,
            options: [.documentType: isPacked ? NSAttributedString.DocumentType.rtfd : .rtf],
            documentAttributes: nil
        )
    }

    /// The system never returns from a table of colors that does not end with `;`, and from the sign of a list that is not closed.
    /// Unknown words are skipped: the same colors are in `\colortbl` too, and a file with an open group is refused anyway.
    static func disarmed(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        var place = 0
        var depth = 0
        var signs: [(depth: Int, word: Int)] = []
        var brokenEnd = 0
        func isLetter(_ place: Int) -> Bool { place < bytes.count && (97...122).contains(bytes[place] | 32) }
        /// Where the plain signs and commands of a table end
        func tableEnd(_ start: Int) -> Int {
            var end = start
            while end < bytes.count, [10, 13].contains(bytes[end]) || (32...126).contains(bytes[end]), bytes[end] != UInt8(ascii: "{"),
                bytes[end] != UInt8(ascii: "}"), bytes[end] != UInt8(ascii: "\\") || isLetter(end + 1)
            { end += 1 }
            return end
        }
        while place < bytes.count {
            let start = place
            place += 1
            switch bytes[start] {
            case UInt8(ascii: "{"): depth += 1
            case UInt8(ascii: "}"):
                depth -= 1
                while let last = signs.last, last.depth > depth { signs.removeLast() }
            case UInt8(ascii: "\\"):
                while isLetter(place) { place += 1 }
                func isWord(_ word: String) -> Bool { bytes[(start + 1)..<place].elementsEqual(word.utf8) }
                if place == start + 1 {
                    // `\'` takes the next two signs, whatever they are.
                    place += place < bytes.count && bytes[place] == UInt8(ascii: "'") ? 3 : 1
                } else if isWord("listtext") {
                    signs.append((depth, start))
                } else if isWord("expandedcolortbl") {
                    let end = start < brokenEnd ? brokenEnd : tableEnd(place)
                    if start >= brokenEnd, end < bytes.count, bytes[end] == UInt8(ascii: "}"), end > place,
                        bytes[end - 1] == UInt8(ascii: ";")
                    {
                        place = end
                        continue
                    }
                    brokenEnd = end
                    bytes.replaceSubrange(
                        start..<place,
                        with: (start > 0 && bytes[start - 1] == UInt8(ascii: "{") ? #"\*\unknowncolours"# : #"\unknowncolorstbl"#).utf8
                    )
                }
            default: break
            }
        }
        for sign in signs { bytes.replaceSubrange(sign.word..<(sign.word + 9), with: #"\unknowns"#.utf8) }
        return Data(bytes)
    }

    static func paragraphs(_ data: Data, isPacked: Bool, _ pictures: PictureCollector = PictureCollector()) throws -> [FormattedText
        .Paragraph]?
    {
        guard data.count <= (isPacked ? largestPacked : largest) else { throw FormattedText.TooLarge() }
        return try autoreleasepool {
            guard let text = open(data, isPacked: isPacked) else { return nil }
            guard text.length <= FormattedText.limits.letters else { throw FormattedText.TooLarge() }
            return paragraphs(text, pictures)
        }
    }

    /// The same document as HTML. `nil` if it cannot be read or is too large.
    static func html(_ data: Data, isPacked: Bool) -> String? {
        guard data.count <= (isPacked ? largestPacked : largest) else { return nil }
        return autoreleasepool {
            guard let text = open(data, isPacked: isPacked) else { return nil }
            let html = try? text.data(
                from: NSRange(location: 0, length: text.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue]
            )
            return html.flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    /// The pictures of a packed file in the order of the text
    static func pictures(_ data: Data) -> [Data] {
        guard data.count <= largestPacked else { return [] }
        return autoreleasepool {
            guard let text = open(data, isPacked: true) else { return [] }
            var result: [Data] = []
            text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                if let data = (value as? NSTextAttachment)?.fileWrapper?.regularFileContents { result.append(data) }
            }
            return result
        }
    }

    static func paragraphs(_ text: NSAttributedString, _ pictures: PictureCollector = PictureCollector()) -> [FormattedText.Paragraph] {
        var result: [FormattedText.Paragraph] = []
        var numbers = Numbers()
        let string = text.string as NSString
        var start = 0
        while start < string.length {
            var end = 0
            var contentsEnd = 0
            string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
            result.append(paragraph(text, NSRange(location: start, length: contentsEnd - start), &numbers, pictures))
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

    private static func paragraph(_ text: NSAttributedString, _ range: NSRange, _ numbers: inout Numbers, _ pictures: PictureCollector)
        -> FormattedText.Paragraph
    {
        var result = FormattedText.Paragraph()
        var range = range
        let place = min(range.location, text.length - 1)
        if let style = text.attribute(.paragraphStyle, at: place, effectiveRange: nil) as? NSParagraphStyle {
            result.alignment = style.alignment == .center ? .center : style.alignment == .right ? .right : .natural
            result.hasGap = style.paragraphSpacing >= 3
            if style.headerLevel > 0 { result.kind = .heading(min(style.headerLevel, 6)) }
            if let block = style.textBlocks.compactMap({ $0 as? NSTextTableBlock }).first {
                let id = ObjectIdentifier(block.table)
                let table = numbers.tables[id] ?? numbers.tables.count
                numbers.tables[id] = table
                var cell = FormattedText.Cell(
                    table: table,
                    row: block.startingRow,
                    column: block.startingColumn,
                    rows: max(block.rowSpan, 1),
                    columns: max(block.columnSpan, 1)
                )
                cell.fill = block.backgroundColor.flatMap { color($0, isBack: true) }
                result.cell = cell
            }
            let line = (text.string as NSString).substring(with: range)
            let written = line.prefixMatch(of: writtenMarker)
            if let list = style.textLists.last {
                let id = ObjectIdentifier(list)
                let number = numbers.items[id].map { $0 + 1 } ?? max(list.startingItemNumber, 1)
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
            let run = run((text.string as NSString).substring(with: part), attributes, pictures)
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

    private static func run(_ text: String, _ attributes: [NSAttributedString.Key: Any], _ pictures: PictureCollector) -> FormattedText.Run
    {
        if let attachment = attributes[.attachment] as? NSTextAttachment, text.contains("\u{FFFC}") {
            // The second file with the same name gets a prefix.
            let name = attachment.fileWrapper?.preferredFilename.map {
                String(($0.components(separatedBy: "#$!@%!#__").last ?? $0).prefix(80))
            }
            var picture = FormattedText.Picture(host: nil, name: name)
            picture.key = attachment.fileWrapper.flatMap { $0.isRegularFile ? $0.regularFileContents : nil }.flatMap {
                pictures.add($0, inPoints: true)
            }
            if attachment.bounds.width > 0, attachment.bounds.height > 0 {
                (picture.width, picture.height) = (attachment.bounds.width, attachment.bounds.height)
            }
            return FormattedText.Run(text: "\u{FFFC}", style: .init(), picture: picture)
        }
        var style = FormattedText.Style()
        var size: Double?
        if let font = attributes[.font] as? NSFont {
            let traits = font.fontDescriptor.symbolicTraits
            (style.isBold, style.isItalic, style.isCode) = (
                traits.contains(.bold), traits.contains(.italic), traits.contains(.monoSpace) || font.isFixedPitch
            )
            size = font.pointSize
        }
        style.isUnderlined = (attributes[.underlineStyle] as? Int ?? 0) != 0
        style.isStruck = (attributes[.strikethroughStyle] as? Int ?? 0) != 0
        style.baseline = (attributes[.superscript] as? Int ?? 0).signum()
        style.color = (attributes[.foregroundColor] as? NSColor).flatMap { color($0) }
        style.highlight = (attributes[.backgroundColor] as? NSColor).flatMap { color($0, isBack: true) }
        if let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String {
            style.link = LinkAddress.isRefused(link) ? "" : String(link.prefix(2_000))
        }
        let clean = String(
            String.UnicodeScalarView(
                text.unicodeScalars.map {
                    ["\u{A0}", "\u{2028}", "\u{2029}", "\u{85}", "\u{B}", "\u{C}", "\u{FFFC}", "\0"].contains($0) ? " " : $0
                }
            )
        )
        return FormattedText.Run(text: clean, style: style, size: size)
    }

    private static func color(_ color: NSColor, isBack: Bool = false) -> FormattedText.RGB? {
        guard let color = color.usingColorSpace(.sRGB), color.alphaComponent >= 0.15 else { return nil }
        func unit(_ value: CGFloat) -> Double { min(max(value, 0), 1) }
        let result = FormattedText.RGB(unit(color.redComponent), unit(color.greenComponent), unit(color.blueComponent))
        return (isBack ? result.isGrayBack : result.isGray) ? nil : result
    }
}
