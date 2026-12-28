import Foundation
import UniformTypeIdentifiers

/// A part of a formatted text that is copied or pasted
extension EditedText {
    // MARK: Taking a part

    /// The selected part as a text of its own. A part of one paragraph is only letters, whole rows of cells stay a table.
    public func part(_ selection: TextSelection) -> EditedText {
        let (start, end) = (selection.start, selection.end)
        func cut(_ index: Int) -> Paragraph {
            let paragraph = paragraphs[index]
            let count = paragraph.content.count
            return paragraph.with(
                runs: paragraph.runs(
                    (index == start.paragraph ? min(start.letter, count) : 0)..<(index == end.paragraph ? min(end.letter, count) : count)
                )
            )
        }
        guard !paragraphs.isEmpty else { return self }
        if start.paragraph == end.paragraph, paragraphs[start.paragraph].content.kind != .line {
            return EditedText(
                [Paragraph(FormattedText.Paragraph(like: .body(), runs: cut(start.paragraph).content.runs), origin: nil)],
                embedded: embedded
            )
        }
        // Nothing of the last paragraph is selected.
        let last =
            end.letter == 0 && end.paragraph > start.paragraph && paragraphs[end.paragraph].content.count > 0
            ? end.paragraph - 1 : end.paragraph
        var result: [Paragraph] = []
        var index = start.paragraph
        while index <= last {
            guard let cell = paragraphs[index].content.cell else {
                result.append(cut(index))
                // Without its title nothing folds.
                if result.last?.content.box == .inside, result.dropLast().last?.content.box?.isFold != true {
                    result[result.count - 1].content.box = nil
                }
                index += 1
                continue
            }
            var next = index
            while next <= last, paragraphs[next].content.cell?.table == cell.table { next += 1 }
            let own = index..<next
            result +=
                Set(own.compactMap { paragraphs[$0].content.cell.map { [$0.row, $0.column] } }).count == 1
                ? own.map { cut($0).outOfCell } : rows(own, cut)
            index = next
        }
        // The space after the text belongs to what follows.
        return EditedText(result, embedded: embedded)
    }

    /// The rows of these cells. What was not selected in them is empty.
    private func rows(_ own: Range<Int>, _ cut: (Int) -> Paragraph) -> [Paragraph] {
        let cells = own.compactMap { paragraphs[$0].content.cell }
        let table = cells[0].table
        let rows = cells.map(\.row).min()!...cells.map(\.row).max()!
        let columns =
            rows.count == 1
            ? cells.map(\.column).min()!...cells.map(\.column).max()!
            : 0...paragraphs.compactMap { $0.content.cell?.table == table ? $0.content.cell : nil }.map { $0.column + $0.columns - 1 }
                .max()!
        var result: [Paragraph] = []
        for index in paragraphs.indices {
            guard let cell = paragraphs[index].content.cell, cell.table == table, rows.contains(cell.row), columns.contains(cell.column)
            else { continue }
            var paragraph = own.contains(index) ? cut(index) : Paragraph(.body(in: cell), origin: nil)
            // One empty line is enough for a cell that was not selected.
            if !own.contains(index), let last = result.last?.content.cell, last.row == cell.row - rows.lowerBound,
                last.column == cell.column - columns.lowerBound
            {
                continue
            }
            var new = cell
            (new.row, new.column, new.rows) = (
                cell.row - rows.lowerBound, cell.column - columns.lowerBound, min(cell.rows, rows.upperBound - cell.row + 1)
            )
            paragraph.content.cell = new
            result.append(paragraph)
        }
        return Self.filled(result)
    }

    /// Cells whose tall neighbor from above was left out would move to the left.
    private static func filled(_ cells: [Paragraph]) -> [Paragraph] {
        var taken: Set<[Int]> = []
        var result: [Paragraph] = []
        var columns = 0
        var rows = 0
        for cell in cells.compactMap(\.content.cell) {
            for row in cell.row..<cell.row + cell.rows {
                for column in cell.column..<cell.column + cell.columns { taken.insert([row, column]) }
            }
            (columns, rows) = (max(columns, cell.column + cell.columns), max(rows, cell.row + 1))
        }
        guard taken.count < rows * columns, rows * columns <= FormattedText.limits.cells, let table = cells.first?.content.cell?.table
        else { return cells }
        var holes: [FormattedText.Cell] = []
        for row in 0..<rows {
            for column in 0..<columns where !taken.contains([row, column]) { holes.append(.init(table: table, row: row, column: column)) }
        }
        for cell in cells {
            while let hole = holes.first, let own = cell.content.cell, (hole.row, hole.column) < (own.row, own.column) {
                result.append(Paragraph(.body(in: holes.removeFirst()), origin: nil))
            }
            result.append(cell)
        }
        return result + holes.map { Paragraph(.body(in: $0), origin: nil) }
    }

    /// The text for the pasteboard. HTML is there only if the text has a style, and RTF never.
    public var formats: (formats: ClipFormats?, text: String) {
        let plain = plainText
        guard isStyled else { return (nil, plain) }
        let entries = [
            ClipFormats.Entry(type: "public.html", data: Data(HTMLWriter.whole(self).html.utf8)),
            .init(type: "public.utf8-plain-text", data: Data(plain.utf8))
        ]
        return (ClipFormats([entries]), plain)
    }

    // MARK: Pasting

    public struct Insertion: Sendable {
        public let edit: ParagraphEdit
        /// The pictures of the pasted text
        public let embedded: [String: EmbeddedPicture]
    }

    /// Letters are always pasted without styles here: a code has none.
    public func isPlainPlace(_ place: TextPlace) -> Bool { paragraphs[place.paragraph].content.kind == .code || style(at: place).isCode }

    /// Another text over the selection. Paragraphs without a look of their own get the one of their new place.
    /// - Returns: `nil` if the text would become too large.
    public func inserting(_ text: FormattedText, _ start: TextPlace, _ end: TextPlace, _ lists: NumberedLists) -> Insertion? {
        guard !text.paragraphs.isEmpty else { return nil }
        if let (new, cursor) = spreading(text, TextSelection(start, end), lists) { return insertion(new, cursor, text.embedded) }
        var new = self
        var place = start
        if start != end {
            let edit = replacing(start, end, with: "")
            _ = new.apply(edit, lists)
            place = edit.cursor
            // Whole paragraphs that are gone leave nothing of their look.
            let isWhole = start.letter == 0 && end.paragraph > start.paragraph && end.letter == paragraphs[end.paragraph].content.count
            if isWhole, text.paragraphs.count > 1, new.paragraphs[place.paragraph].content.count == 0 {
                new.paragraphs[place.paragraph] = new.paragraphs[place.paragraph].asBody
                new.paragraphs[place.paragraph].content.box = nil
            }
        }
        let index = place.paragraph
        let own = new.paragraphs[index]
        var prefix = own.runs(0..<min(place.letter, own.content.count))
        var suffix = own.runs(min(place.letter, own.content.count)..<own.content.count)
        let isEmpty = prefix.isEmpty && suffix.isEmpty && own.content.kind != .line
        let cell = own.content.cell
        let box = own.content.box
        var all = new.adopted(text, in: own.content.cell, near: own, lists)

        // A few words go between the letters, whatever paragraph they were in.
        let isInLine = all.count == 1 && all[0].isLetters(in: cell)
        let takesFirst = !isEmpty && own.content.kind != .line && (isInLine || all[0].isUsual(in: cell, box))
        var result: [Paragraph] = []
        var cursor: TextPlace
        if isInLine, isEmpty, !own.isUsual(in: cell, nil) || all[0].isUsual(in: cell, box) {
            result = [own.with(runs: own.letters(all[0].content.runs))]
            cursor = TextPlace(index, result[0].content.count)
        } else if isInLine, takesFirst {
            let inside = own.letters(all[0].content.runs)
            result = [own.with(runs: prefix + inside + suffix)]
            cursor = TextPlace(index, (prefix + inside).reduce(0) { $0 + $1.text.utf16.count })
        } else {
            let next = own.next
            for number in all.indices where all[number].isUsual(in: cell, box) && (number > 0 || isEmpty) {
                // In a list every pasted line is an item, like without styles.
                if own.content.marker != nil || own.content.kind == .body && own.content.level > 0 {
                    let runs = all[number].content.runs
                    all[number] = (number == 0 ? own : next).with(runs: runs)
                }
            }
            if own.content.kind == .line {
                result = [own]
                (prefix, suffix) = ([], [])
            } else if !isEmpty {
                if takesFirst {
                    result = [own.with(runs: prefix + own.letters(all.removeFirst().content.runs))]
                    result[0].content.hasGap = text.paragraphs[0].hasGap
                } else if !prefix.isEmpty {
                    result = [own.with(runs: prefix)]
                }
            }
            result += all
            let last = result.count - 1
            cursor = TextPlace(index + last, result[last].content.count)
            if !suffix.isEmpty {
                if result[last].isLetters(in: cell) {
                    let runs = result[last].content.runs
                    result[last] = result[last].with(runs: runs + suffix)
                    result[last].content.hasGap = own.content.hasGap
                } else {
                    result.append((own.content.box == .title ? own.next : own).with(runs: suffix))
                }
            }
        }
        // The cursor needs a text after a table or a line at the end.
        if index + 1 == new.paragraphs.count, let last = result.last?.content, last.kind == .line || last.cell != cell {
            result.append(Paragraph(.body(), origin: nil))
        }
        new.paragraphs.replaceSubrange(index..<index + 1, with: result)
        new.separateTables(&cursor)
        return insertion(new, cursor, text.embedded)
    }

    private func insertion(_ new: EditedText, _ cursor: TextPlace, _ embedded: [String: EmbeddedPicture]) -> Insertion? {
        var pictures = embedded
        for key in self.embedded.keys { pictures[key] = nil }
        guard self.embedded.count + pictures.count <= PictureCollector.limits.count,
            (Array(self.embedded.values) + pictures.values).reduce(0, { $0 + $1.data.count }) <= PictureCollector.limits.bytes
                || pictures.isEmpty
        else { return nil }
        guard new.fits, new.fitsCells, let edit = difference(new, cursor) else { return nil }
        return Insertion(edit: edit, embedded: pictures)
    }

    /// Another text in the place of all of this one. The cursor is at its beginning, so what has changed is in sight.
    public func replacingAll(with text: FormattedText, _ lists: NumberedLists) -> Insertion? {
        guard let last = paragraphs.last,
            let new = inserting(text, TextPlace(0, 0), TextPlace(paragraphs.count - 1, last.content.count), lists)
        else { return nil }
        var edit = new.edit
        edit.cursor = TextPlace(0, 0)
        return Insertion(edit: edit, embedded: new.embedded)
    }

    /// A text that did not come from any copy. `nil` if it is too large.
    public static func new(_ text: FormattedText) -> EditedText? {
        var result = EditedText(FormattedText.plain(""))
        let lists = NumberedLists(.plain(""))
        guard let insertion = result.replacingAll(with: text, lists) else { return nil }
        _ = result.apply(insertion.edit, lists)
        result.add(insertion.embedded)
        return EditedText(result.paragraphs.map { Paragraph($0.content, origin: nil, list: $0.list) }, embedded: result.embedded)
    }

    private var fitsCells: Bool { paragraphs.allSatisfy { ($0.content.cell?.column ?? 0) < FormattedText.limits.columns } }

    /// One change that makes the other text out of this one
    func difference(_ new: EditedText, _ cursor: TextPlace) -> ParagraphEdit? {
        var start = 0
        var end = 0
        let (count, other) = (paragraphs.count, new.paragraphs.count)
        while start < min(count, other), paragraphs[start] == new.paragraphs[start] { start += 1 }
        while end < min(count, other) - start, paragraphs[count - 1 - end] == new.paragraphs[other - 1 - end] { end += 1 }
        if start == count, start == other { return nil }
        return ParagraphEdit(range: start..<count - end, new: Array(new.paragraphs[start..<other - end]), cursor: cursor)
    }

    /// There is a text between two tables.
    private mutating func separateTables(_ cursor: inout TextPlace) {
        var index = 1
        while index < paragraphs.count {
            if let before = paragraphs[index - 1].content.cell, let cell = paragraphs[index].content.cell, before.table != cell.table {
                paragraphs.insert(Paragraph(.body(), origin: nil), at: index)
                if cursor.paragraph >= index { cursor.paragraph += 1 }
            }
            index += 1
        }
        // A line has no place for the cursor.
        if paragraphs[cursor.paragraph].content.kind == .line, cursor.paragraph + 1 < paragraphs.count {
            cursor = TextPlace(cursor.paragraph + 1, 0)
        }
    }

    /// The paragraphs of another text with numbers of tables and lists that are free here
    func adopted(_ text: FormattedText, in cell: FormattedText.Cell?, near own: Paragraph, _ lists: NumberedLists) -> [Paragraph] {
        let theirs = NumberedLists(text)
        let table = (paragraphs.lazy.compactMap { $0.content.cell?.table }.max() ?? -1) + 1
        var free = min(paragraphs.lazy.compactMap { $0.list?.id }.min() ?? 0, 0) - 1
        var taken: [Int: ListReference] = [:]
        var result: [Paragraph] = []
        var row: [Int]?
        // Items pasted into a list go on with it.
        let near = own.content.marker == nil || cell != nil ? nil : own.list ?? own.origin.flatMap(lists.list)
        let first = text.paragraphs[0]
        let shift = own.content.level > 0 && cell == nil && first.level > 0 ? own.content.level - first.level : 0
        for (index, paragraph) in text.paragraphs.enumerated() {
            var content = FormattedText.Paragraph(like: paragraph, runs: paragraph.runs)
            var list: ListReference?
            if let old = theirs.list(of: index) {
                if taken[old.id] == nil {
                    if let near, near != .unknown, near.sign.kind == old.sign.kind, paragraph.level == first.level, paragraph.cell == nil,
                        first.marker != nil
                    {
                        taken[old.id] = near
                    } else {
                        taken[old.id] = ListReference(id: free, start: old.start, sign: old.sign)
                        free -= 1
                    }
                }
                list = taken[old.id]
            }
            if content.level > 0 { content.level = min(max(content.level + shift, 1), max(Self.deepestLevel, content.level)) }
            if let cell {
                // There are no tables in a cell: the cells of a row become one line.
                if let inner = content.cell {
                    let place = [inner.table, inner.row]
                    let isNext = row == place
                    row = place
                    if isNext, let last = result.last {
                        result[result.count - 1] = last.with(runs: last.content.runs + [.init("  ", style: .init())] + content.runs)
                        continue
                    }
                    content = FormattedText.Paragraph(like: .body(), runs: content.runs)
                    list = nil
                } else {
                    row = nil
                }
                if case .heading = content.kind { content.kind = .body }
                if content.kind == .line { continue }
                content.cell = cell
            } else {
                content.cell?.table += table
            }
            // Inside of a panel everything belongs to it, in a cell there are none.
            if content.cell == cell {
                if let box = own.content.box { content.box = box == .title ? .inside : box } else if cell != nil { content.box = nil }
            }
            result.append(Paragraph(content, origin: nil, list: list))
        }
        return result.isEmpty ? [Paragraph(.body(in: cell), origin: nil)] : result
    }

    // MARK: Links

    /// What ⌘K is about
    public struct LinkPlace: Equatable, Sendable {
        /// The letters that are or become the link. Empty if a new word has to be written.
        public let selection: TextSelection
        /// `nil` if there is no link yet. Empty if the preview does not know the address.
        public let address: String?

        public init(selection: TextSelection, address: String? = nil) { (self.selection, self.address) = (selection, address) }
    }

    /// The whole link at the cursor, otherwise the selection or the word under the cursor
    /// - Returns: `nil` in a code block, which has no links
    public func linkPlace(_ selection: TextSelection) -> LinkPlace? {
        let index = selection.start.paragraph
        guard paragraphs.indices.contains(index), paragraphs.indices.contains(selection.end.paragraph) else { return nil }
        if selection.start.paragraph == selection.end.paragraph, let (range, address) = link(at: selection) {
            return LinkPlace(
                selection: TextSelection(TextPlace(index, range.lowerBound), TextPlace(index, range.upperBound)),
                address: address
            )
        }
        func hasPlace(_ content: FormattedText.Paragraph) -> Bool { content.kind != .code && content.kind != .line }
        if !selection.isEmpty {
            let own = selection.start.paragraph...selection.end.paragraph
            guard own.contains(where: { hasPlace(paragraphs[$0].content) }) else { return nil }
            let first = own.lazy.compactMap { index in
                paragraphs[index].runs(letters(of: selection, in: index)).lazy.compactMap(\.style.link).first
            }.first
            return LinkPlace(selection: selection, address: first)
        }
        guard hasPlace(paragraphs[index].content) else { return nil }
        let text = paragraphs[index].content.runs.map(\.text).joined() as NSString
        var word: NSRange?
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byWords, .substringNotRequired]) {
            _,
            range,
            _,
            stop in
            if range.location <= selection.start.letter, NSMaxRange(range) >= selection.start.letter { word = range }
            if range.location > selection.start.letter { stop.pointee = true }
        }
        return LinkPlace(
            selection: word.map { TextSelection(TextPlace(index, $0.location), TextPlace(index, NSMaxRange($0))) } ?? selection,
            address: nil
        )
    }

    /// The link that all of the selection lies in, with its letters in every style
    private func link(at selection: TextSelection) -> (Range<Int>, String)? {
        var parts: [(range: Range<Int>, link: String?)] = []
        var start = 0
        for run in paragraphs[selection.start.paragraph].content.runs {
            let end = start + run.text.utf16.count
            if let last = parts.last, last.link == run.style.link {
                parts[parts.count - 1].range = last.range.lowerBound..<end
            } else {
                parts.append((start..<end, run.style.link))
            }
            start = end
        }
        return parts.lazy.compactMap { part in part.link.map { (part.range, $0) } }.first { range, _ in
            range.lowerBound <= selection.start.letter && range.upperBound >= selection.end.letter
                && (!selection.isEmpty || range.contains(selection.start.letter) || range.upperBound == selection.start.letter)
        }
    }

    /// - Parameter address: `nil` takes the link away.
    public func linking(_ place: LinkPlace, to address: String?) -> ParagraphEdit? {
        let selection = place.selection
        if selection.isEmpty {
            guard let address else { return nil }
            // There is no word, so the address itself is what is read.
            var style = style(at: selection.start)
            var edit = replacing(selection.start, selection.start, with: "\u{0}")
            style.link = address
            guard edit.new.count == 1 else { return nil }
            let text = address.hasPrefix("mailto:") ? String(address.dropFirst(7)) : address
            let own = paragraphs[selection.start.paragraph]
            let letter = selection.start.letter
            edit.new = [own.with(runs: own.runs(0..<letter) + [.init(text, style: style)] + own.runs(letter..<own.content.count))]
            edit.cursor = TextPlace(selection.start.paragraph, letter + text.utf16.count)
            return edit
        }
        let all = selection.start.paragraph..<selection.end.paragraph + 1
        var new = Array(paragraphs[all])
        for index in all where new[index - all.lowerBound].content.kind != .code {
            new[index - all.lowerBound] = new[index - all.lowerBound].changingStyles(
                in: letters(of: selection, in: index),
                withPictures: address == nil
            ) { style in
                // Pages color and underline their links by themselves.
                if address == nil, style.link != nil { (style.color, style.isUnderlined) = (nil, false) }
                style.link = address
            }
        }
        return edit(all, new, selection)
    }

    /// `true` if an address pasted here becomes the link of the selection
    public func takesLink(_ selection: TextSelection) -> Bool {
        !selection.isEmpty
            && (selection.start.paragraph...selection.end.paragraph).contains { index in
                let paragraph = paragraphs[index]
                return paragraph.content.kind != .code
                    && paragraph.runs(letters(of: selection, in: index)).contains {
                        $0.picture == nil && !$0.style.isCode && $0.text.contains { !$0.isWhitespace }
                    }
            }
    }
}

extension EditedText.Paragraph {
    /// A paragraph without a look of its own
    /// - Parameter cell: the one that the text is pasted into. Another cell belongs to a pasted table.
    fileprivate func isUsual(in cell: FormattedText.Cell?, _ box: FormattedText.Box?) -> Bool {
        isLetters(in: cell) && (content.box == nil || content.box == box || content.box == .inside && box == .title)
            && content.kind == .body && content.marker == nil && content.level == 0 && content.quote == 0 && content.alignment == .natural
    }
    /// It can stand between other letters.
    fileprivate func isLetters(in cell: FormattedText.Cell?) -> Bool {
        content.kind != .code && content.kind != .line && content.cell == cell
    }

    fileprivate var outOfCell: Self {
        var result = self
        result.content.cell = nil
        return result
    }

    /// Everything is bold in a heading.
    fileprivate func letters(_ runs: [FormattedText.Run]) -> [FormattedText.Run] {
        guard case .heading = content.kind else { return runs }
        return runs.map { run in
            var run = run
            run.style.isBold = false
            return run
        }
    }
}

extension FormattedText {
    /// Several texts under each other
    public static func lines(_ texts: [FormattedText]) -> FormattedText {
        FormattedText(texts.flatMap(\.paragraphs), embedded: texts.reduce(into: [:]) { $0.merge($1.embedded) { first, _ in first } })
    }

    /// A few words with an address
    public static func link(_ text: String, to address: String) -> FormattedText {
        var paragraph = Paragraph()
        var style = Style()
        style.link = address
        paragraph.append(Run(text, style: style))
        return FormattedText([paragraph])
    }

    /// Whether something in it differs from a plain text
    public var hasStyles: Bool { EditedText(self).isStyled }

    /// The picture in a file with the name of the file. `nil` if the file is something else.
    public static func picture(at url: URL) -> FormattedText? {
        guard FileTextReader.isLocalFile(url), let facts = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey]),
            facts.contentType?.conforms(to: .image) == true, let size = facts.fileSize, size <= PictureDecoder.largestFile,
            let data = try? Data(contentsOf: url)
        else { return nil }
        return picture(data, name: url.lastPathComponent)
    }

    /// A picture as a text of its own. `nil` if it cannot be shown.
    public static func picture(_ data: Data, name: String?) -> FormattedText? {
        let pictures = PictureCollector()
        guard let key = pictures.add(data) else { return nil }
        var picture = Picture(host: nil, name: name)
        var paragraph = Paragraph()
        picture.key = key
        paragraph.append(Run("\u{FFFC}", style: .init(), picture: picture))
        return FormattedText([paragraph], embedded: pictures.embedded)
    }
}
