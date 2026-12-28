import Foundation

/// Turns Markdown into a formatted text with the reader of the system. Nothing is loaded, and tags of HTML stay letters.
enum MarkdownReader {
    typealias Paragraph = FormattedText.Paragraph

    /// `nil` if the text is too large for the formatted preview.
    static func read(_ source: String) -> FormattedText? {
        guard source.utf8.count <= FormattedText.mostLetters * 4 else { return nil }
        var text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let head = frontMatter(&text)
        // A sign that no text has. It keeps the reader from taking away what is not shown: footnotes and images without a name.
        guard
            let mark = (0xE000...0xE0FF)
                .lazy.compactMap(Unicode.Scalar.init)
                .first(where: { !text.unicodeScalars.contains($0) })
                .map(String.init)
        else { return nil }
        text = text.replacing(/(?m)^(\ {0,3}(?:>\ ?)*)(\[\^[^\]\n]+\]:)/) { "\($0.1)\(mark)\($0.2)" }.replacingOccurrences(
            of: "![](",
            with: "![\(mark)]("
        ).replacingOccurrences(of: "\\[", with: "\\[\(mark)")
        let links = MarkdownLinks(&text)
        guard let read = try? AttributedString(markdown: text, options: options) else { return nil }
        var builder = Builder(mark: mark, links: links)
        if let head { builder.addCode(head) }
        for run in read.runs { builder.add(String(read[run.range].characters), run) }
        let paragraphs = builder.finished()
        guard !paragraphs.isEmpty, (try? FormattedText.check(paragraphs)) != nil else { return nil }
        return FormattedText(paragraphs)
    }

    static let options = AttributedString.MarkdownParsingOptions(
        allowsExtendedAttributes: false,
        interpretedSyntax: .full,
        failurePolicy: .returnPartiallyParsedIfPossible
    )

    /// The settings of a document before its text. The reader would make a line and a heading of them.
    private static func frontMatter(_ text: inout String) -> String? {
        guard text.hasPrefix("---\n"), let end = text.range(of: "\n---\n", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex)
        else { return nil }
        let own = text[text.index(text.startIndex, offsetBy: 4)..<max(end.lowerBound, text.index(text.startIndex, offsetBy: 4))]
        guard own.contains(":"), !own.contains("\n\n") else { return nil }
        defer { text = String(text[end.upperBound...]) }
        return String(own)
    }

    private struct Builder {
        let mark: String
        private var links: MarkdownLinks
        private var paragraphs: [Paragraph] = []
        private let pictures = PictureCollector()
        /// The block that the last paragraph belongs to
        private var block: Int?
        private var items: Set<Int> = []
        /// The next number of every list
        private var numbers: [Int: Int] = [:]
        private var tables: [Int: (number: Int, columns: Int, alignments: [FormattedText.Alignment])] = [:]
        private var cells: [Int: [[Int]: [Paragraph]]] = [:]
        private var place: (table: Int, cell: [Int])?

        init(mark: String, links: MarkdownLinks) { (self.mark, self.links) = (mark, links) }

        mutating func addCode(_ text: String) {
            var lines = text.components(separatedBy: "\n")
            if lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }
            for (index, line) in lines.enumerated() {
                var paragraph = Paragraph()
                (paragraph.kind, paragraph.hasGap) = (.code, index == lines.count - 1)
                if !line.isEmpty { paragraph.append(.init(line, style: .init())) }
                paragraphs.append(paragraph)
            }
        }

        mutating func add(_ letters: String, _ run: AttributedString.Runs.Run) {
            var text = letters
            let inline = run.inlinePresentationIntent ?? []
            let parts = run.presentationIntent?.components ?? []
            // From the outer block to the inner one
            let outer = Array(parts.reversed())
            var look = Paragraph()
            var isCode = false
            var isLine = false
            var list: (id: Int, isNumbered: Bool)?
            var item: (id: Int, number: Int)?
            var table: Int?
            var row = 0
            var column: Int?
            for part in outer {
                switch part.kind {
                case .header(let level): look.kind = .heading(level)
                case .orderedList: (look.level, list) = (look.level + 1, (part.identity, true))
                case .unorderedList: (look.level, list) = (look.level + 1, (part.identity, false))
                case .listItem(let ordinal): item = (part.identity, ordinal)
                case .codeBlock: isCode = true
                case .blockQuote:
                    look.quote += 1
                    // Which quote it is, until the text is ready
                    if look.part == nil { look.part = part.identity }
                case .thematicBreak: isLine = true
                case .table(let columns):
                    if tables[part.identity] == nil {
                        endTable()
                        tables[part.identity] = (
                            tables.count, columns.count,
                            columns.map { $0.alignment == .center ? .center : $0.alignment == .right ? .right : .natural }
                        )
                    }
                    table = part.identity
                case .tableHeaderRow: row = 0
                case .tableRow(let index): row = index
                case .tableCell(let index): column = index
                default: break
                }
            }
            let id = parts.first?.identity ?? -1
            if isCode || inline.contains(.code) || inline.contains(.blockHTML) { text = links.source(text) }
            if let table, let column {
                place = (table, [row, column])
                if cells[table]?[[row, column]] == nil { cells[table, default: [:]][[row, column]] = [Paragraph()] }
                addInline(text, inline, run)
                return
            }
            endTable()
            if let list, let item, items.insert(item.id).inserted {
                // Empty items have no letters, so the reader does not tell about them.
                if let next = numbers[list.id], next < item.number, item.number - next < 100 {
                    for number in next..<item.number { paragraphs.append(start(look, list.isNumbered, number)) }
                }
                numbers[list.id] = item.number + 1
                look = start(look, list.isNumbered, item.number)
                block = nil
            }
            if isLine {
                look.kind = .line
                look.runs = []
                paragraphs.append(look)
                block = nil
                return
            }
            if isCode {
                look.kind = .code
                var lines = text.components(separatedBy: "\n")
                if lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }
                for (index, line) in lines.enumerated() {
                    var paragraph = look
                    if index > 0 { paragraph.marker = nil }
                    paragraph.hasGap = index == lines.count - 1
                    let line = line.replacingOccurrences(of: mark, with: "")
                    if !line.isEmpty { paragraph.append(.init(line, style: .init())) }
                    paragraphs.append(paragraph)
                }
                block = nil
                return
            }
            if inline.contains(.blockHTML) {
                for line in text.trimmingCharacters(in: .newlines).components(separatedBy: "\n") {
                    var paragraph = look
                    if !line.isEmpty { paragraph.append(.init(line, style: .init())) }
                    paragraphs.append(paragraph)
                }
                paragraphs[paragraphs.count - 1].hasGap = true
                block = nil
                return
            }
            if block != id {
                // Items stand close to each other.
                look.hasGap = look.level == 0
                paragraphs.append(look)
                block = id
            }
            addInline(text, inline, run)
        }

        private func start(_ look: Paragraph, _ isNumbered: Bool, _ number: Int) -> Paragraph {
            var result = look
            result.marker = isNumbered ? "\(number)." : ["•", "◦", "▪"][min(max(look.level, 1), 3) - 1]
            return result
        }

        private mutating func change(_ change: (inout [Paragraph]) -> Void) {
            if let place { change(&cells[place.table]![place.cell]!) } else { change(&paragraphs) }
        }

        private mutating func addInline(_ text: String, _ inline: InlinePresentationIntent, _ run: AttributedString.Runs.Run) {
            let isTag = inline.contains(.inlineHTML) && text.wholeMatch(of: /(?i)<br\s*\/?>/) != nil
            if inline.contains(.lineBreak) || isTag {
                return change { paragraphs in
                    guard let last = paragraphs.last else { return }
                    paragraphs[paragraphs.count - 1].hasGap = false
                    var next = Paragraph(like: last)
                    (next.marker, next.hasGap, next.part) = (nil, last.hasGap, last.part)
                    paragraphs.append(next)
                }
            }
            var style = FormattedText.Style()
            (style.isItalic, style.isBold) = (inline.contains(.emphasized), inline.contains(.stronglyEmphasized))
            (style.isStruck, style.isCode) = (inline.contains(.strikethrough), inline.contains(.code))
            let address = run.link.map(\.absoluteString).flatMap { LinkAddress.isRefused($0) ? nil : $0 }
            style.link = address ?? links.open
            if let image = run.imageURL {
                let source = image.absoluteString
                let name = links.source(text).replacingOccurrences(of: mark, with: "")
                var picture = FormattedText.Picture(host: image.host(), name: name.isEmpty ? nil : name)
                if let found = pictures.find(source) { (picture.key, picture.link) = (found.key, found.link) }
                let own = FormattedText.Run("\u{FFFC}", style: style, picture: picture)
                return change { $0[$0.count - 1].append(own) }
            }
            // A line of the source is not a line of the text.
            let words = inline.contains(.softBreak) ? " " : text
            var runs: [FormattedText.Run] = []
            for (part, link) in style.isCode ? [(words, links.open)] : links.parts(words) where !part.isEmpty {
                var own = style
                own.link = address ?? link
                runs += own.link == nil && !own.isCode ? Self.withLinks(part, own) : [FormattedText.Run(part, style: own)]
            }
            guard !runs.isEmpty else { return }
            change { paragraphs in
                guard !(words == " " && paragraphs[paragraphs.count - 1].runs.isEmpty) else { return }
                for run in runs { paragraphs[paragraphs.count - 1].append(run) }
            }
        }

        /// GitHub makes links of bare addresses, the reader of the system does not.
        private static func withLinks(_ text: String, _ style: FormattedText.Style) -> [FormattedText.Run] {
            guard text.contains("://") else { return [FormattedText.Run(text, style: style)] }
            var result: [FormattedText.Run] = []
            var place = text.startIndex
            for match in text.matches(of: /https?:\/\/[^\s<>"]+/) {
                var address = match.output
                while let last = address.last,
                    ".,:;!?'*_~".contains(last) || last == ")" && address.count(where: { $0 == ")" }) > address.count(where: { $0 == "(" })
                { address = address.dropLast() }
                guard address.count > 8, LinkAddress.normalized(String(address)) != nil else { continue }
                if match.range.lowerBound > place { result.append(.init(String(text[place..<match.range.lowerBound]), style: style)) }
                var own = style
                own.link = String(address)
                result.append(.init(String(address), style: own))
                place = address.endIndex
            }
            if place < text.endIndex { result.append(.init(String(text[place...]), style: style)) }
            return result
        }

        /// Empty cells are not read, so the table is filled here.
        private mutating func endTable() {
            place = nil
            guard let (id, own) = cells.first, let table = tables[id] else { return }
            cells = [:]
            for row in 0...(own.keys.map { $0[0] }.max() ?? 0) {
                for column in 0..<max(table.columns, 1) {
                    var cell = FormattedText.Cell(table: table.number, row: row, column: column)
                    cell.isHeader = row == 0
                    for paragraph in own[[row, column]] ?? [Paragraph()] {
                        var paragraph = paragraph
                        (paragraph.cell, paragraph.alignment) = (
                            cell, table.alignments.indices.contains(column) ? table.alignments[column] : .natural
                        )
                        paragraphs.append(paragraph)
                    }
                }
            }
            block = nil
        }

        /// `> [!NOTE]` of GitHub is a panel and not a quote.
        private mutating func findPanels() {
            var panel: (part: Int, kind: FormattedText.Panel)?
            var result: [Paragraph] = []
            for var paragraph in paragraphs {
                defer { result.append(paragraph) }
                guard let part = paragraph.part else { continue }
                paragraph.part = nil
                if panel?.part != part, let first = paragraph.runs.first, first.picture == nil, first.style == .init(),
                    let sign = first.text.prefixMatch(of: /(?i)\[!(note|tip|important|warning|caution)\]\s*/)
                {
                    let kinds: [String: FormattedText.Panel] = [
                        "note": .info, "tip": .success, "important": .note, "warning": .warning, "caution": .error
                    ]
                    panel = (part, kinds[sign.1.lowercased()] ?? .info)
                    paragraph.runs[0].text = String(first.text[sign.range.upperBound...])
                    if paragraph.runs[0].text.isEmpty { paragraph.runs.removeFirst() }
                }
                guard let panel, panel.part == part, paragraph.cell == nil else { continue }
                (paragraph.box, paragraph.quote) = (.panel(panel.kind), max(paragraph.quote - 1, 0))
            }
            // The sign may have had a paragraph of its own.
            paragraphs = result.enumerated().filter { index, paragraph in
                guard case .panel = paragraph.box, paragraph.isEmpty, paragraph.marker == nil, paragraph.kind == .body,
                    index + 1 < result.count, result[index + 1].box == paragraph.box
                else { return true }
                return index > 0 && result[index - 1].box == paragraph.box
            }.map(\.element)
        }

        private mutating func clean(_ index: Int) {
            guard paragraphs[index].runs.contains(where: { $0.text.contains(mark) }) else { return }
            for run in paragraphs[index].runs.indices {
                paragraphs[index].runs[run].text = paragraphs[index].runs[run].text.replacingOccurrences(of: mark, with: "")
            }
            paragraphs[index].runs.removeAll(where: \.text.isEmpty)
        }

        /// Puts the checkboxes in and the space after a list.
        mutating func finished() -> [Paragraph] {
            endTable()
            findPanels()
            for index in paragraphs.indices {
                let next = index + 1 < paragraphs.count ? paragraphs[index + 1] : nil
                if paragraphs[index].level > 0, next?.level == 0 { paragraphs[index].hasGap = true }
                defer { clean(index) }
                guard paragraphs[index].marker?.count == 1, let first = paragraphs[index].runs.first, first.picture == nil,
                    first.style == .init(), let sign = first.text.firstMatch(of: /^\[([ xX])\](?:\s|$)/)
                else { continue }
                paragraphs[index].marker = sign.1 == " " ? "☐" : "☑"
                paragraphs[index].runs[0].text = String(first.text[sign.range.upperBound...])
                if paragraphs[index].runs[0].text.isEmpty { paragraphs[index].runs.removeFirst() }
            }
            return paragraphs
        }
    }
}

/// The reader of the system forgets styles and images inside of links. So the brackets of a link become other ones, which it does not know.
private struct MarkdownLinks {
    /// Signs of the same kind as brackets, so the styles next to them are read the same way
    private static let pairs: [(Unicode.Scalar, Unicode.Scalar)] = [
        ("\u{27E6}", "\u{27E7}"), ("\u{2987}", "\u{2988}"), ("\u{2E28}", "\u{2E29}"), ("\u{27EC}", "\u{27ED}"), ("\u{2989}", "\u{298A}")
    ]
    private var signs: (open: Character, close: Character) = ("[", "]")
    /// In the order of their closing brackets, which is also the order of the opening ones
    private var links: [(address: String, source: String)] = []
    private var next = 0
    /// The address of the link that the next letters belong to
    private(set) var open: String?

    init(_ text: inout String) {
        guard text.contains("]("),
            let pair = Self.pairs.first(where: { !text.unicodeScalars.contains($0.0) && !text.unicodeScalars.contains($0.1) })
        else { return }
        signs = (Character(pair.0), Character(pair.1))
        var letters = Array(text.unicodeScalars)
        var result = String.UnicodeScalarView()
        var brackets: [(place: Int, isImage: Bool)] = []
        var changes: [(range: Range<Int>, new: Unicode.Scalar)] = []
        var place = 0
        while place < letters.count {
            switch letters[place] {
            case "\\": place += 1
            case "`":
                // Nothing inside of a code is a link.
                let start = place
                while place + 1 < letters.count, letters[place + 1] == "`" { place += 1 }
                if let end = Self.end(ofCode: place - start + 1, letters, from: place + 1) { place = end }
            case "\n": if place + 1 < letters.count, letters[place + 1] == "\n" { brackets = [] }
            case "[": brackets.append((place, place > 0 && letters[place - 1] == "!"))
            case "]":
                guard let start = brackets.popLast(), let end = Self.end(ofAddress: place + 1, letters) else { break }
                if !start.isImage {
                    let source = String(String.UnicodeScalarView(letters[place...end]))
                    let link = "[a" + source
                    if let address = (try? AttributedString(markdown: link, options: MarkdownReader.options))?.runs.first?.link {
                        // An address that runs something stays a text, so nothing of it is lost.
                        if LinkAddress.isRefused(address.absoluteString) {
                            changes.append((start.place..<start.place, "\\"))
                        } else {
                            changes += [(start.place..<start.place + 1, pair.0), (place..<end + 1, pair.1)]
                            links.append((address.absoluteString, source))
                        }
                        // There are no links inside of links.
                        brackets.removeAll { !$0.isImage }
                    }
                }
                place = end
            default: break
            }
            place += 1
        }
        place = 0
        for change in changes {
            result.append(contentsOf: letters[place..<change.range.lowerBound])
            result.append(change.new)
            place = change.range.upperBound
        }
        result.append(contentsOf: letters[place...])
        letters = []
        text = String(result)
    }

    private static func end(ofCode count: Int, _ letters: [Unicode.Scalar], from start: Int) -> Int? {
        var place = start
        while place < letters.count {
            if letters[place] == "\n", place + 1 < letters.count, letters[place + 1] == "\n" { return nil }
            guard letters[place] == "`" else {
                place += 1
                continue
            }
            var end = place
            while end < letters.count, letters[end] == "`" { end += 1 }
            if end - place == count { return end - 1 }
            place = end
        }
        return nil
    }

    /// The place of the closing bracket of `(address "title")`
    private static func end(ofAddress start: Int, _ letters: [Unicode.Scalar]) -> Int? {
        guard start < letters.count, letters[start] == "(" else { return nil }
        var depth = 0
        var place = start
        var quote: Unicode.Scalar?
        var isInBrackets = false
        while place < letters.count, place - start < 8_000 {
            let sign = letters[place]
            if sign == "\n", place + 1 < letters.count, letters[place + 1] == "\n" { return nil }
            if sign == "\\" {
                place += 2
                continue
            }
            if isInBrackets {
                if sign == ">" { isInBrackets = false }
            } else if let open = quote {
                if sign == open { quote = nil }
            } else {
                switch sign {
                case "<" where place == start + 1: isInBrackets = true
                case "\"", "'": if letters[place - 1] == " " { quote = sign }
                case "(": depth += 1
                case ")":
                    depth -= 1
                    if depth == 0 { return place }
                default: break
                }
            }
            place += 1
        }
        return nil
    }

    /// The letters with the link of every part
    mutating func parts(_ text: String) -> [(String, String?)] {
        guard !links.isEmpty, text.contains(where: { $0 == signs.open || $0 == signs.close }) else { return [(text, open)] }
        var result: [(String, String?)] = []
        var part = ""
        for sign in text {
            if sign == signs.open, next < links.count {
                result.append((part, open))
                (part, open) = ("", links[next].address)
            } else if sign == signs.close, open != nil {
                result.append((part, open))
                (part, open) = ("", nil)
                next += 1
            } else {
                part.append(sign)
            }
        }
        return result + [(part, open)]
    }

    /// In a code and in tags everything stays as it was written.
    mutating func source(_ text: String) -> String {
        guard !links.isEmpty, text.contains(where: { $0 == signs.open || $0 == signs.close }) else { return text }
        var result = ""
        for sign in text {
            if sign == signs.open, next < links.count {
                result += "["
            } else if sign == signs.close, next < links.count {
                result += links[next].source
                next += 1
            } else {
                result.append(sign)
            }
        }
        return result
    }
}

extension FormattedText {
    /// A text in Markdown the way it is meant. `nil` if there is nothing to format, or if it is too large to be shown.
    static func markdown(_ text: String) -> FormattedText? { MarkdownReader.read(text).flatMap { EditedText($0).isStyled ? $0 : nil } }
}
