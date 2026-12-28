import Foundation

/// A place between two letters of a paragraph. The sign of a list is not counted.
public struct TextPlace: Comparable, Hashable, Sendable {
    public var paragraph: Int
    /// In UTF-16, like in a text view
    public var letter: Int

    public init(_ paragraph: Int, _ letter: Int) { (self.paragraph, self.letter) = (paragraph, letter) }
    public static func < (first: Self, second: Self) -> Bool { (first.paragraph, first.letter) < (second.paragraph, second.letter) }
}

/// Whole paragraphs that take the place of other ones
public struct ParagraphEdit: Equatable, Sendable {
    public var range: Range<Int>
    public var new: [EditedText.Paragraph]
    /// Where the cursor stands after it
    public var cursor: TextPlace
    /// Where the selection begins, if there is one
    public var start: TextPlace?
}

/// Everything that a key does besides typing inside of a paragraph. Tables never lose or get cells here, they only go as a whole.
extension EditedText {
    public enum KeyResult: Equatable, Sendable {
        case edit(ParagraphEdit)
        case move(TextPlace)
        case nothing
        /// Nothing special: the text view deletes a letter by itself.
        case usual
    }

    /// The limits of the preview. A larger text is not shown with its formatting.
    public var fits: Bool { (try? FormattedText.check(paragraphs.map(\.content))) != nil }

    /// Counts the numbers of lists again.
    /// - Returns: the other paragraphs that got another number
    public mutating func apply(_ edit: ParagraphEdit, _ lists: NumberedLists) -> [Int] {
        paragraphs.replaceSubrange(edit.range, with: edit.new)
        let new = edit.range.lowerBound..<edit.range.lowerBound + edit.new.count
        return countAgain(lists).filter { !new.contains($0) }
    }

    // MARK: Letters

    /// How a letter typed here looks. A link and a status do not get longer at their ends.
    /// - Parameter end: the end of the selection that it replaces
    public func style(at place: TextPlace, to end: TextPlace? = nil) -> FormattedText.Style {
        var start = 0
        var before: FormattedText.Style?
        var after: FormattedText.Style?
        for run in paragraphs[place.paragraph].content.runs {
            let next = start + run.text.utf16.count
            if run.picture == nil {
                if start < place.letter { before = run.style }
                if next > place.letter, after == nil { after = run.style }
            } else if start < place.letter {
                before = nil
            }
            start = next
        }
        if let after, let end, end > place { return after }
        guard var style = before ?? after else { return .init() }
        if style.link != nil, before == nil || after?.link != style.link {
            (style.link, style.isUnderlined, style.color) = (nil, false, nil)
        }
        if style.status != nil, before == nil || after?.status != style.status { style = .init() }
        return style
    }

    private func isSamePlace(_ first: Int, _ second: Int) -> Bool {
        isSamePlace(paragraphs[first].content.cell, paragraphs[second].content.cell)
    }
    private func isSamePlace(_ first: FormattedText.Cell?, _ second: FormattedText.Cell?) -> Bool {
        first?.table == second?.table && first?.row == second?.row && first?.column == second?.column
    }

    /// Something typed, pasted or deleted over a selection
    public func replacing(_ start: TextPlace, _ end: TextPlace, with text: String) -> ParagraphEdit {
        let lines = Self.lines(text)
        let hasText = !text.isEmpty
        let last = paragraphs[end.paragraph]
        let style = style(at: start, to: end)
        let index = start.paragraph
        var first = paragraphs[index]
        // A line has no letters.
        if index == end.paragraph, first.content.kind == .line {
            return hasText
                ? after(index, .body(in: first.content.cell, first.content.box), lines, style)
                : ParagraphEdit(range: index..<index, new: [], cursor: start)
        }
        guard isSamePlace(index, end.paragraph) else { return clearing(start, end, lines, style, hasText) }
        if first.content.kind == .line { first = first.asBody }
        let covered = index..<end.paragraph
        if !covered.isEmpty, end.letter == 0, hasText || start.letter == 0 {
            // Whole paragraphs: the next one stays as it is.
            if hasText {
                let new = first.with(first.runs(0..<start.letter), lines, style, [])
                return ParagraphEdit(range: covered, new: new, cursor: TextPlace(index + new.count - 1, new.last!.content.count))
            }
            return between(covered, first)
        }
        let suffix = last.runs(end.letter..<last.content.count)
        let prefix = first.runs(0..<start.letter)
        // What stays of the last paragraph keeps its look if nothing stays of the first one.
        let base = prefix.isEmpty && !hasText && !suffix.isEmpty ? last : first
        let new = base.with(prefix, lines, style, suffix)
        return ParagraphEdit(
            range: index..<end.paragraph + 1,
            new: new,
            cursor: TextPlace(index + new.count - 1, new.last!.content.count - suffix.reduce(0) { $0 + $1.text.utf16.count })
        )
    }

    /// Two tables never stick together, and there is always at least one paragraph.
    private func between(_ range: Range<Int>, _ paragraph: Paragraph) -> ParagraphEdit {
        let before = range.lowerBound > 0 ? paragraphs[range.lowerBound - 1].content.cell : nil
        let next = range.upperBound < paragraphs.count ? paragraphs[range.upperBound].content.cell : nil
        let isNeeded = range.count == paragraphs.count || (before != nil && next != nil && before?.table != next?.table)
        // After the end of the text the cursor stands in what is the last paragraph now.
        let isLast = !isNeeded && range.upperBound == paragraphs.count
        let cursor =
            isLast ? TextPlace(range.lowerBound - 1, paragraphs[range.lowerBound - 1].content.count) : TextPlace(range.lowerBound, 0)
        return ParagraphEdit(range: range, new: isNeeded ? [Paragraph(.body(), origin: paragraph.origin)] : [], cursor: cursor)
    }

    /// The selection goes over an edge of a cell. A table that is not selected as a whole keeps all of its cells.
    private func clearing(_ start: TextPlace, _ end: TextPlace, _ lines: [String], _ style: FormattedText.Style, _ hasText: Bool)
        -> ParagraphEdit
    {
        let range = start.paragraph..<end.paragraph + 1
        func isGone(_ table: Int) -> Bool {
            func isIn(_ index: Int) -> Bool { paragraphs.indices.contains(index) && paragraphs[index].content.cell?.table == table }
            guard let first = range.first(where: isIn), let last = range.last(where: isIn), !isIn(first - 1), !isIn(last + 1) else {
                return false
            }
            return start <= TextPlace(first, 0) && end >= TextPlace(last, paragraphs[last].content.count)
        }
        let gone = Set(Set(range.compactMap { paragraphs[$0].content.cell?.table }).filter(isGone))
        var new: [Paragraph] = []
        var cursor: TextPlace?
        func add(_ paragraphs: [Paragraph]) {
            // A text stays between two tables.
            if let last = new.last?.content.cell
                ?? (new.isEmpty && range.lowerBound > 0 ? self.paragraphs[range.lowerBound - 1].content.cell : nil),
                let next = paragraphs.first?.content.cell, last.table != next.table
            {
                new.append(Paragraph(.body(), origin: nil))
            }
            new += paragraphs
        }
        func putCursor() { cursor = TextPlace(range.lowerBound + new.count - 1, new.last?.content.count ?? 0) }
        for index in range {
            let paragraph = paragraphs[index]
            let cell = paragraph.content.cell
            let isFirst = index == start.paragraph
            let isLast = index == end.paragraph
            if isFirst {
                let paragraph = paragraph.content.kind == .line ? paragraph.asBody : paragraph
                if let cell, gone.contains(cell.table) {
                    guard hasText else { continue }
                    add(Paragraph(.body(), origin: nil).with([], lines, .init(), []))
                } else if cell != nil || start.letter > 0 || hasText {
                    add(paragraph.with(paragraph.runs(0..<start.letter), lines, style, []))
                } else {
                    continue
                }
                putCursor()
            } else if let cell, gone.contains(cell.table) {
                continue
            } else if isLast {
                if end.letter == 0 {
                    add([paragraph])
                } else {
                    add(paragraph.with(paragraph.runs(end.letter..<paragraph.content.count), [""], .init(), []))
                }
            } else if cell != nil, !isSamePlace(index - 1, index), !isSamePlace(index, end.paragraph) {
                // A cell in the middle gets empty.
                add([Paragraph(.body(in: cell), origin: paragraph.origin)])
            }
        }
        if new.isEmpty { return between(range, paragraphs[range.lowerBound]) }
        return ParagraphEdit(range: range, new: new, cursor: cursor ?? TextPlace(range.lowerBound, 0))
    }

    private static func lines(_ text: String) -> [String] {
        var lines = [""]
        for sign in text { if sign.isNewline { lines.append("") } else { lines[lines.count - 1].append(sign) } }
        return lines
    }

    /// Paragraphs after this one, which stays
    private func after(_ index: Int, _ paragraph: FormattedText.Paragraph, _ lines: [String], _ style: FormattedText.Style) -> ParagraphEdit
    {
        let new = Paragraph(paragraph, origin: nil).with([], lines, style, [])
        return ParagraphEdit(range: index + 1..<index + 1, new: new, cursor: TextPlace(index + new.count, new.last!.content.count))
    }

    // MARK: Keys

    /// A new line: the next item of a list, in an empty one its end
    public func newLine(at place: TextPlace, _ lists: NumberedLists) -> ParagraphEdit {
        let index = place.paragraph
        let paragraph = paragraphs[index]
        let content = paragraph.content
        let count = content.count
        func replaced(by new: [Paragraph], _ letter: Int = 0) -> ParagraphEdit {
            ParagraphEdit(range: index..<index + 1, new: new, cursor: TextPlace(index + new.count - 1, letter))
        }
        if content.kind == .line { return after(index, .body(in: content.cell, content.box), [""], .init()) }
        // An empty item goes a level up, at the first level it ends the list.
        if content.marker != nil, count == 0 { return leavingLevel(index, lists) ?? replaced(by: [paragraph.asBody]) }
        // An empty last line leaves the panel.
        if count == 0, content.kind == .body, content.box != .title, let own = box(at: index), own.count > 1, index == own.upperBound - 1 {
            var new = paragraph.asBody
            new.content.box = nil
            return replaced(by: [new])
        }
        // The next item also after a second paragraph of the item before it
        if content.level > 0, content.marker == nil, content.kind == .body, place.letter == count, count > 0,
            let item = (0..<index).last(where: { paragraphs[$0].content.level <= content.level && paragraphs[$0].content.marker != nil }),
            paragraphs[item].content.level == content.level
        {
            return after(
                index,
                [
                    Paragraph(
                        FormattedText.Paragraph(like: paragraphs[item].unchecked.content),
                        origin: paragraphs[item].origin,
                        list: paragraphs[item].list
                    )
                ]
            )
        }
        let before = paragraph.runs(0..<place.letter)
        let rest = paragraph.runs(place.letter..<count)
        // A line above a heading does not have to be a heading.
        if case .heading = content.kind, place.letter == 0, count > 0, content.box != .title {
            return replaced(by: [Paragraph(.body(in: content.cell, content.box), origin: paragraph.origin), paragraph])
        }
        if content.kind == .code {
            // Two empty lines at the end of the block leave it.
            if count == 0, index > 0, isCode(index - 1, like: index), paragraphs[index - 1].content.count == 0,
                index + 1 == paragraphs.count || !isCode(index + 1, like: index)
            {
                return ParagraphEdit(range: index - 1..<index + 1, new: [paragraph.asBody], cursor: TextPlace(index - 1, 0))
            }
            let start: String = before.map(\.text).joined()
            let indentation = String(start.prefix { $0 == " " || $0 == "\t" })
            let style = style(at: place)
            let indented = indentation.isEmpty ? rest : [FormattedText.Run(indentation, style: style)] + rest
            var first = paragraph.with(runs: before)
            first.content.hasGap = false
            return replaced(by: [first, paragraph.with(runs: indented)], indentation.utf16.count)
        }
        return replaced(by: [
            paragraph.with(runs: before), (rest.isEmpty || content.box == .title ? paragraph.next : paragraph.unchecked).with(runs: rest)
        ])
    }

    /// Both lines lie in one code block.
    private func isCode(_ index: Int, like other: Int) -> Bool {
        let first = paragraphs[index].content
        let second = paragraphs[other].content
        return first.kind == .code && second.kind == .code && first.cell == second.cell && first.quote == second.quote
            && first.level == second.level && !(index < other ? first : second).hasGap
    }

    private func after(_ index: Int, _ new: [Paragraph]) -> ParagraphEdit {
        ParagraphEdit(range: index + 1..<index + 1, new: new, cursor: TextPlace(index + new.count, 0))
    }

    /// A new line of the same paragraph or item, without another sign
    public func lineBreak(at place: TextPlace, _ lists: NumberedLists) -> ParagraphEdit {
        let index = place.paragraph
        let paragraph = paragraphs[index]
        let content = paragraph.content
        guard content.kind != .line, content.kind != .code else { return newLine(at: place, lists) }
        var first = paragraph.with(runs: paragraph.runs(0..<place.letter))
        var rest = paragraph.with(runs: paragraph.runs(place.letter..<content.count))
        first.content.hasGap = false
        (rest.content.marker, rest.list) = (nil, nil)
        if content.box == .title { rest = paragraph.next.with(runs: rest.content.runs) }
        return ParagraphEdit(range: index..<index + 1, new: [first, rest], cursor: TextPlace(index + 1, 0))
    }

    /// The last paragraph of the text is a code block, a table or a line, and the cursor wants to go under it.
    public func paragraphAfterEnd() -> ParagraphEdit? {
        guard let last = paragraphs.last?.content, last.kind == .code || last.kind == .line || last.cell != nil else { return nil }
        return after(paragraphs.count - 1, [Paragraph(.body(), origin: nil)])
    }

    /// The text begins with a table, a code block or a line, and the cursor wants to go above it.
    public func paragraphBeforeStart() -> ParagraphEdit? {
        guard let first = paragraphs.first?.content, first.kind == .code || first.kind == .line || first.cell != nil else { return nil }
        return ParagraphEdit(range: 0..<0, new: [Paragraph(.body(), origin: nil)], cursor: TextPlace(0, 0))
    }

    /// The only thing that is selected
    public func picture(in selection: TextSelection) -> FormattedText.Picture? {
        guard selection.start.paragraph == selection.end.paragraph, selection.end.letter == selection.start.letter + 1,
            paragraphs.indices.contains(selection.start.paragraph)
        else { return nil }
        return paragraphs[selection.start.paragraph].runs(selection.start.letter..<selection.end.letter).first?.picture
    }

    /// The picture right before the cursor, which Backspace selects before it deletes it
    public func picture(before place: TextPlace) -> TextSelection? {
        var end = place
        if place.letter == 0 {
            // At the beginning of body text it is the paragraph above.
            guard place.paragraph > 0, isSamePlace(place.paragraph - 1, place.paragraph),
                paragraphs[place.paragraph - 1].content.box == paragraphs[place.paragraph].content.box,
                paragraphs[place.paragraph].content.isPlainBody
            else { return nil }
            end = TextPlace(place.paragraph - 1, paragraphs[place.paragraph - 1].content.count)
        }
        guard end.letter > 0 else { return nil }
        let selection = TextSelection(TextPlace(end.paragraph, end.letter - 1), end)
        return picture(in: selection) == nil ? nil : selection
    }

    public func deletingBackward(at place: TextPlace, _ lists: NumberedLists) -> KeyResult {
        let index = place.paragraph
        let paragraph = paragraphs[index]
        let content = paragraph.content
        guard place.letter == 0 else { return .usual }
        let previous = index > 0 ? paragraphs[index - 1] : nil
        let isTogether = index > 0 && isSamePlace(index - 1, index)
        func same(_ new: Paragraph) -> KeyResult { .edit(ParagraphEdit(range: index..<index + 1, new: [new], cursor: place)) }
        if content.marker != nil, let edit = leavingLevel(index, lists) { return .edit(edit) }
        if content.marker != nil || content.kind == .line { return same(paragraph.asBody) }
        let continues = isTogether && previous?.content.kind == content.kind && previous?.content.quote == content.quote
        if !continues, content.kind != .body || content.quote > 0 { return same(paragraph.asBody) }
        // The panel around it goes, the text stays.
        if let own = box(at: index), own.lowerBound == index {
            var new = Array(paragraphs[own])
            for index in new.indices { new[index].content.box = nil }
            return .edit(ParagraphEdit(range: own, new: new, cursor: place))
        }
        guard let previous else { return .nothing }
        // After a table the cursor goes into its last cell.
        guard isTogether else { return content.cell == nil ? .move(TextPlace(index - 1, previous.content.count)) : .nothing }
        if previous.content.kind == .line {
            return .edit(ParagraphEdit(range: index - 1..<index, new: [], cursor: TextPlace(index - 1, 0)))
        }
        return .edit(replacing(TextPlace(index - 1, previous.content.count), place, with: ""))
    }

    public func deletingForward(at place: TextPlace) -> KeyResult {
        let index = place.paragraph
        let next = index + 1
        guard place.letter == paragraphs[index].content.count else { return .usual }
        guard next < paragraphs.count, isSamePlace(index, next) else { return .nothing }
        if paragraphs[next].content.kind == .line { return .edit(ParagraphEdit(range: next..<next + 1, new: [], cursor: place)) }
        if paragraphs[index].content.kind == .line {
            return .edit(ParagraphEdit(range: index..<next, new: [], cursor: TextPlace(index, 0)))
        }
        return .edit(replacing(place, TextPlace(next, 0), with: ""))
    }
}

extension FormattedText.Paragraph {
    /// Backspace at its beginning has nothing of its own to take away.
    fileprivate var isPlainBody: Bool { kind == .body && marker == nil && quote == 0 && level == 0 }
}

extension EditedText.Paragraph {
    func with(runs: [FormattedText.Run]) -> Self { Self(FormattedText.Paragraph(like: content, runs: runs), origin: origin, list: list) }
    /// Without the sign, the quote and everything else. Like a cell, the panel around it stays.
    var asBody: Self {
        var result = Self(FormattedText.Paragraph(like: .body(in: content.cell), runs: content.runs), origin: origin)
        result.content.box = content.box
        return result
    }
    /// A new task is not done.
    fileprivate var unchecked: Self { Self(content.marker == "☑" ? content.withMarker("☐") : content, origin: origin, list: list) }

    /// What a new line after the whole paragraph is
    var next: Self {
        let body = Self(.body(in: content.cell, content.box), origin: origin)
        if case .heading = content.kind { return body }
        return content.box == .title || content.quote > 0 && content.marker == nil && content.kind != .code ? body : unchecked
    }

    func runs(_ range: Range<Int>) -> [FormattedText.Run] {
        var result: [FormattedText.Run] = []
        var start = 0
        for run in content.runs {
            let text = run.text as NSString
            let part = range.clamped(to: start..<start + text.length)
            if !part.isEmpty {
                result.append(
                    FormattedText.Run(
                        part.count == text.length
                            ? run.text : text.substring(with: NSRange(location: part.lowerBound - start, length: part.count)),
                        style: run.style,
                        picture: run.picture
                    )
                )
            }
            start += text.length
        }
        return result
    }

    /// The new lines go between the two parts of the paragraph.
    fileprivate func with(_ prefix: [FormattedText.Run], _ lines: [String], _ style: FormattedText.Style, _ suffix: [FormattedText.Run])
        -> [Self]
    {
        var result = [with(runs: prefix + [FormattedText.Run(lines[0], style: style)] + (lines.count == 1 ? suffix : []))]
        guard lines.count > 1 else { return result }
        // The lines of a code block stay in one block.
        var next = next
        if content.kind == .code { (result[0].content.hasGap, next.content.hasGap) = (false, false) }
        for line in lines[1..<lines.count - 1] { result.append(next.with(runs: [FormattedText.Run(line, style: next.keeps(style))])) }
        let last = suffix.isEmpty || content.box == .title ? next : unchecked
        result.append(last.with(runs: [FormattedText.Run(lines[lines.count - 1], style: last.keeps(style))] + suffix))
        return result
    }

    /// The style of a heading or a link does not go on in the next paragraphs.
    private func keeps(_ style: FormattedText.Style) -> FormattedText.Style {
        content.kind == .body && content.marker == nil ? .init() : style
    }
}

extension FormattedText.Paragraph {
    /// The letters without the sign of the list, in UTF-16
    public var count: Int { runs.reduce(0) { $0 + $1.text.utf16.count } }
}
