import Foundation

/// What of the text is selected, or only a cursor
public struct TextSelection: Hashable, Sendable {
    public let start: TextPlace, end: TextPlace

    public init(_ start: TextPlace, _ end: TextPlace) { (self.start, self.end) = (min(start, end), max(start, end)) }
    public var isEmpty: Bool { start == end }
    /// The paragraphs that a change of paragraphs belongs to. The last one is not there if nothing of it is selected.
    var paragraphs: Range<Int> {
        start.paragraph..<(end.paragraph > start.paragraph && end.letter == 0 ? end.paragraph : end.paragraph + 1)
    }
}

/// A style of letters that is on or off
public enum TextMark: CaseIterable, Hashable, Sendable { case bold, italic, underlined, struck, code, above, below }

/// What a sign before an item is
public enum ListKind: Hashable, Sendable { case dots, numbers, tasks }

/// Every action of the row of styles, its menus and its keys. Each one is one step of undo.
public enum TextCommand: Hashable, Sendable {
    case mark(TextMark)
    case color(FormattedText.RGB?)
    case highlight(FormattedText.RGB?)
    case clear
    case body
    case heading(Int)
    case quote, code
    /// The same list again takes the signs away.
    case list(ListKind)
    case noList, indent, outdent, done
    case align(FormattedText.Alignment)
    case line, moveUp, moveDown
    case table(TableAction)
    case insertTable
    /// The same panel again takes it away.
    case panel(FormattedText.Panel?)
    case fold
    /// The selected letters or the word with the cursor become a colored label.
    case status(FormattedText.Status?)
}

/// What the selection has now
public struct StyleState: Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case body
        case heading(Int)
        case quote, code, line, table, image
    }

    /// Only what all selected letters have
    public var marks: Set<TextMark> = []
    public var color: FormattedText.RGB?, highlight: FormattedText.RGB?
    public var kind = Kind.body
    public var list: ListKind?
    public var isDone = false
    /// How deep the item is
    public var level = 0
    public var alignment = FormattedText.Alignment.natural
    /// All of it is in a link.
    public var isLink = false
    /// Letters can get a style. In a code block they cannot.
    public var hasStyles = true
    /// A heading is always bold.
    public var canBeBold = true
    /// Headings, code blocks and lists cannot be started in a cell.
    public var canBeBlock = true
    /// The panel or the folding block around the first paragraph
    public var box: FormattedText.Box?
    public var status: FormattedText.Status?
    /// There are letters for a status.
    public var canBeStatus = false
    /// The table with the cursor
    public var table: TableState?

    public init() {}
}

extension FormattedText.Style {
    public subscript(_ mark: TextMark) -> Bool {
        get {
            switch mark {
            case .bold: isBold
            case .italic: isItalic
            case .underlined: isUnderlined
            case .struck: isStruck
            case .code: isCode
            case .above: baseline > 0
            case .below: baseline < 0
            }
        }
        set {
            switch mark {
            case .bold: isBold = newValue
            case .italic: isItalic = newValue
            case .underlined: isUnderlined = newValue
            case .struck: isStruck = newValue
            case .code: isCode = newValue
            case .above: baseline = newValue ? 1 : 0
            case .below: baseline = newValue ? -1 : 0
            }
        }
    }

    /// - Parameter state: what the letters around have, so the same command can take it back
    public mutating func apply(_ command: TextCommand, _ state: StyleState) {
        // A status has no other styles.
        if status != nil, command.isForLetters { return }
        switch command {
        case .mark(let mark): self[mark] = !state.marks.contains(mark)
        case .color(let color): self.color = color
        case .highlight(let highlight): self.highlight = highlight
        case .clear:
            var plain = FormattedText.Style()
            plain.link = link
            self = plain
        default: break
        }
    }
}

extension TextCommand {
    /// It changes letters and not paragraphs.
    public var isForLetters: Bool {
        switch self {
        case .mark, .color, .highlight: true
        default: false
        }
    }
}

extension EditedText {
    static let deepestLevel = 6

    /// Something that a plain text does not have
    public var isStyled: Bool {
        paragraphs.contains { paragraph in
            let content = paragraph.content
            return content.kind != .body || content.marker != nil || content.level > 0 || content.quote > 0 || content.cell != nil
                || content.box != nil || content.alignment != .natural
                || content.runs.contains { $0.picture != nil || $0.style != .init() }
        }
    }

    // MARK: State

    /// - Parameter typing: the style of the next typed letter, if the user has chosen it
    public func state(of selection: TextSelection, typing: FormattedText.Style? = nil) -> StyleState {
        var result = StyleState()
        let range = selection.paragraphs
        guard paragraphs.indices.contains(range.lowerBound), paragraphs.indices.contains(range.upperBound - 1) else { return result }
        let first = paragraphs[range.lowerBound].content

        // Letters
        var styles: [FormattedText.Style] = []
        var isBold: Bool?
        var statuses: Set<FormattedText.Status?> = []
        if selection.isEmpty {
            styles = [typing ?? style(at: selection.start)]
        } else {
            for index in selection.start.paragraph...selection.end.paragraph {
                let paragraph = paragraphs[index]
                for run in paragraph.runs(letters(of: selection, in: index)) where run.picture == nil && paragraph.content.kind != .code {
                    statuses.insert(run.style.status)
                    // A status has no other styles.
                    if run.style.status != nil { continue }
                    styles.append(run.style)
                    // Headings are bold anyway.
                    if case .heading = paragraph.content.kind { continue }
                    isBold = (isBold ?? true) && run.style.isBold
                }
            }
        }
        if let style = styles.first {
            result.marks = Set(TextMark.allCases.filter { mark in styles.allSatisfy { $0[mark] } })
            if let isBold { if isBold { result.marks.insert(.bold) } else { result.marks.remove(.bold) } }
            result.isLink = selection.isEmpty ? linkPlace(selection)?.address != nil : styles.allSatisfy { $0.link != nil }
            if styles.allSatisfy({ $0.color == style.color }) { result.color = style.color }
            if styles.allSatisfy({ $0.highlight == style.highlight }) { result.highlight = style.highlight }
        }
        result.status = selection.isEmpty ? status(at: selection.start)?.status : statuses.count == 1 ? statuses.first! : nil
        result.canBeStatus = statusPlace(selection) != nil
        let contents = paragraphs[range].lazy.map(\.content)
        result.hasStyles = contents.contains { $0.kind != .code && $0.kind != .line }
        result.canBeBold = contents.contains { if case .heading = $0.kind { false } else { $0.kind != .code && $0.kind != .line } }

        // Paragraphs
        func kind(_ content: FormattedText.Paragraph) -> StyleState.Kind {
            if content.cell != nil { return .table }
            switch content.kind {
            case .heading(let level): return .heading(min(level, 3))
            case .code: return .code
            case .line: return .line
            case .body: return content.quote > 0 ? .quote : .body
            }
        }
        result.kind = kind(first)
        if contents.contains(where: { kind($0) != result.kind }) { result.kind = .body }
        let list = Self.list(first)
        if list != nil, contents.allSatisfy({ Self.list($0) == list || $0.marker == nil && ($0.level > 0 || $0.isEmpty) }) {
            result.list = list
        }
        result.isDone = contents.contains { $0.marker == "☑" } && !contents.contains { $0.marker == "☐" }
        result.level = first.level
        if contents.allSatisfy({ $0.alignment == first.alignment }) { result.alignment = first.alignment }
        result.canBeBlock = contents.contains { $0.cell == nil }
        if contents.allSatisfy({ $0.box == first.box }) || first.box?.isFold == true { result.box = first.box }
        if first.cell != nil { result.table = tableState(at: range.lowerBound) }
        // Nothing of the letters and the paragraph can be changed on a picture, it can only be moved and deleted.
        if picture(in: selection) != nil {
            (
                result.kind, result.list, result.marks, result.hasStyles, result.canBeBold, result.canBeBlock, result.canBeStatus,
                result.status
            ) = (.image, nil, [], false, false, false, false, nil)
        }
        return result
    }

    private static func list(_ content: FormattedText.Paragraph) -> ListKind? {
        switch content.markerKind {
        case .none: nil
        case .task: .tasks
        case .number: .numbers
        case .dot, .other: .dots
        }
    }

    func letters(of selection: TextSelection, in index: Int) -> Range<Int> {
        let count = paragraphs[index].content.count
        let start = index == selection.start.paragraph ? min(selection.start.letter, count) : 0
        return start..<max(index == selection.end.paragraph ? min(selection.end.letter, count) : count, start)
    }

    // MARK: Actions

    /// - Parameter state: what counts as switched on, if the selection is a part of a larger one
    /// - Returns: `nil` if there is nothing to change.
    public func applying(_ command: TextCommand, to selection: TextSelection, _ lists: NumberedLists, _ state: StyleState? = nil)
        -> ParagraphEdit?
    {
        let range = selection.paragraphs
        guard paragraphs.indices.contains(range.lowerBound), paragraphs.indices.contains(selection.end.paragraph) else { return nil }
        switch command {
        case .mark, .color, .highlight: return styling(command, selection, state)
        case .clear: return clearing(selection)
        case .body:
            return changing(range, selection) {
                $0.content.kind = .body
                $0.content.quote = 0
            }
        case .heading(let level):
            return changing(range, selection, inCells: false) { paragraph in
                guard paragraph.content.kind != .line else { return }
                paragraph = paragraph.asBody
                paragraph.content.kind = .heading(level)
                // Everything is bold there.
                paragraph.content.changeStyles { $0.isBold = false }
            }
        case .quote:
            return changing(range, selection) { paragraph in
                guard paragraph.content.kind != .line else { return }
                paragraph.content.kind = .body
                paragraph.content.quote = max(paragraph.content.quote, 1)
            }
        case .code:
            let last = range.last { paragraphs[$0].content.cell == nil }
            var index = range.lowerBound
            return changing(range, selection, inCells: false) { paragraph in
                defer { index += 1 }
                guard paragraph.content.kind != .line, paragraph.content.box != .title else { return }
                paragraph = paragraph.asBody
                paragraph.content.kind = .code
                paragraph.content.hasGap = index == last
                paragraph.content.changeStyles { $0 = .init() }
            }
        case .list(let kind): return listing(kind, range, selection, lists)
        case .noList: return listing(nil, range, selection, lists)
        case .indent: return moving(levels: 1, range, selection, lists)
        case .outdent: return moving(levels: -1, range, selection, lists)
        case .done:
            let isDone = self.state(of: selection).isDone
            return changing(range, selection) { if $0.content.markerKind == .task { $0.content.marker = isDone ? "☐" : "☑" } }
        case .align(let alignment):
            return changing(range, selection) { if $0.content.kind != .code, $0.content.kind != .line { $0.content.alignment = alignment } }
        case .line: return line(after: selection)
        case .moveUp, .moveDown:
            let isUp = command == .moveUp
            // In a table the row moves.
            if let cell = paragraphs[range.lowerBound].content.cell {
                guard paragraphs[range].allSatisfy({ $0.content.cell?.table == cell.table && $0.content.cell?.row == cell.row }) else {
                    return nil
                }
                return applying(isUp ? .rowUp : .rowDown, at: selection.end)
            }
            return move(up: isUp, range, selection, lists)
        case .table(let action): return applying(action, at: selection.start)
        case .insertTable: return insertingTable(after: selection)
        case .panel(let panel): return boxing(panel, range, selection)
        case .fold: return folding(range, selection)
        case .status(let status): return labeling(status, selection)
        }
    }

    /// A task on which the user clicked
    public func toggling(_ index: Int, cursor: TextSelection) -> ParagraphEdit? {
        guard paragraphs.indices.contains(index), paragraphs[index].content.markerKind == .task else { return nil }
        return changing(index..<index + 1, cursor) { $0.content.marker = $0.content.marker == "☑" ? "☐" : "☑" }
    }

    /// The letters stay where they are, so the selection stays too.
    private func changing(_ range: Range<Int>, _ selection: TextSelection, inCells: Bool = true, _ change: (inout Paragraph) -> Void)
        -> ParagraphEdit?
    {
        var new = Array(paragraphs[range])
        for index in new.indices where inCells || new[index].content.cell == nil { change(&new[index]) }
        return edit(range, new, selection)
    }

    /// Only the paragraphs that are really others
    func edit(_ range: Range<Int>, _ new: [Paragraph], _ selection: TextSelection) -> ParagraphEdit? {
        guard range.count == new.count else { return ParagraphEdit(range: range, new: new, cursor: selection.end, start: selection.start) }
        guard let first = range.first(where: { paragraphs[$0] != new[$0 - range.lowerBound] }),
            let last = range.last(where: { paragraphs[$0] != new[$0 - range.lowerBound] })
        else { return nil }
        return ParagraphEdit(
            range: first..<last + 1,
            new: Array(new[(first - range.lowerBound)...(last - range.lowerBound)]),
            cursor: selection.end,
            start: selection.start
        )
    }

    private func styling(_ command: TextCommand, _ selection: TextSelection, _ state: StyleState?) -> ParagraphEdit? {
        guard !selection.isEmpty else { return nil }
        let state = state ?? self.state(of: selection)
        let all = selection.start.paragraph..<selection.end.paragraph + 1
        var index = all.lowerBound - 1
        return changing(all, selection) { paragraph in
            index += 1
            if paragraph.content.kind == .code || paragraph.content.kind == .line { return }
            if case .heading = paragraph.content.kind, command == .mark(.bold) { return }
            paragraph = paragraph.changingStyles(in: letters(of: selection, in: index)) { $0.apply(command, state) }
        }
    }

    /// Whole paragraphs become usual ones, of the others only the selected letters. Tables and images stay.
    private func clearing(_ selection: TextSelection) -> ParagraphEdit? {
        let all = selection.start.paragraph..<selection.end.paragraph + 1
        let last = paragraphs.count - 1
        let isWholeText = selection.start == TextPlace(0, 0) && selection.end == TextPlace(last, paragraphs[last].content.count)
        var index = all.lowerBound - 1
        return changing(all, selection) { paragraph in
            index += 1
            guard paragraph.content.kind != .line else { return }
            let count = paragraph.content.count
            let own = letters(of: selection, in: index)
            let isWhole = selection.isEmpty || own == 0..<count && selection.paragraphs.contains(index)
            if isWhole {
                let hasGap = paragraph.content.hasGap
                paragraph = paragraph.asBody
                paragraph.content.hasGap = hasGap
                // A panel goes when all of it is selected.
                if !selection.isEmpty, let box = box(at: index), selection.paragraphs.contains(box.lowerBound),
                    selection.paragraphs.contains(box.upperBound - 1)
                {
                    paragraph.content.box = nil
                }
            }
            paragraph = paragraph.changingStyles(in: isWhole ? 0..<count : own) { style in
                let link = isWholeText ? nil : style.link
                style = .init()
                style.link = link
            }
        }
    }

    // MARK: Lists

    /// The item with everything that is inside of it
    func item(at index: Int) -> Range<Int> {
        let level = paragraphs[index].content.level
        var end = index + 1
        while end < paragraphs.count, paragraphs[end].content.cell == paragraphs[index].content.cell,
            paragraphs[end].content.level > level
                || paragraphs[end].content.level == level && level > 0 && paragraphs[end].content.marker == nil
        { end += 1 }
        return index..<end
    }

    /// The numbered list of an item. `nil` also while it still has to be found.
    private func reference(of index: Int, _ lists: NumberedLists) -> ListReference? {
        guard let marker = paragraphs[index].content.marker, ListNumber(marker) != nil else { return nil }
        let own = paragraphs[index].list ?? paragraphs[index].origin.flatMap(lists.list)
        return own == .unknown ? nil : own
    }

    /// The list next to this item, if the item belongs to it
    private func neighbor(of index: Int, _ lists: NumberedLists) -> ListReference? {
        let content = paragraphs[index].content
        func find(_ places: some Sequence<Int>) -> ListReference? {
            for place in places {
                let other = paragraphs[place].content
                guard other.cell == content.cell, other.quote == content.quote, other.level >= content.level else { return nil }
                if other.level > content.level || other.marker == nil || paragraphs[place].list == .unknown { continue }
                return reference(of: place, lists)
            }
            return nil
        }
        return find((0..<index).reversed()) ?? find(index + 1..<paragraphs.count)
    }

    private static let dots = ["•", "◦", "▪"]
    private static func dot(_ level: Int) -> String { dots[min(max(level, 1), 3) - 1] }

    /// Puts the signs of these items as their new places want them. A list that is here as a whole keeps its numbers.
    private mutating func putSigns(_ range: Range<Int>, _ lists: NumberedLists, start: Int = 1) {
        let numbered = range.filter { paragraphs[$0].content.markerKind == .number }
        for index in range where paragraphs[index].content.markerKind == .dot {
            paragraphs[index].content.marker = Self.dot(paragraphs[index].content.level)
        }
        guard !numbered.isEmpty else { return }
        let old = numbered.map { reference(of: $0, lists) }
        var taken = Set(paragraphs.indices.filter { !range.contains($0) }.compactMap { reference(of: $0, lists)?.id })
        var next = min(paragraphs.lazy.compactMap { $0.list?.id }.min() ?? 0, 0) - 1
        for index in numbered { paragraphs[index].list = .unknown }
        for (index, old) in zip(numbered, old) {
            var list = neighbor(of: index, lists)
            if list == nil, let old, taken.insert(old.id).inserted { list = old }
            if list == nil {
                list = ListReference(id: next, start: start, sign: ListNumber(.decimal, end: "."))
                next -= 1
            }
            (paragraphs[index].list, paragraphs[index].content.marker) = (list, list!.sign.text(list!.start))
        }
    }

    private func listing(_ kind: ListKind?, _ range: Range<Int>, _ selection: TextSelection, _ lists: NumberedLists, start: Int = 1)
        -> ParagraphEdit?
    {
        let hasText = range.contains { !paragraphs[$0].content.isEmpty }
        let places = range.filter { index in
            let content = paragraphs[index].content
            guard content.cell == nil, content.kind != .line, content.kind != .code else { return false }
            return content.marker != nil || (content.level > 0 ? range.count == 1 : kind != nil && !(hasText && content.isEmpty))
        }
        guard let first = places.first, let last = places.last else { return nil }
        // The same list again takes the signs away.
        let isOff = kind == nil || places.allSatisfy { Self.list(paragraphs[$0].content) == kind }
        var new = self
        if isOff {
            var end = last + 1
            for index in places {
                // What was inside of the item does not stay deeper than it can.
                let inside = item(at: index)
                end = max(end, inside.upperBound)
                for place in inside.dropFirst() where !places.contains(place) {
                    new.paragraphs[place].content.level = max(
                        new.paragraphs[place].content.level - 1,
                        new.paragraphs[place].content.marker == nil ? 0 : 1
                    )
                }
                let hasGap = new.paragraphs[index].content.hasGap
                (new.paragraphs[index].content.marker, new.paragraphs[index].content.level, new.paragraphs[index].list) = (nil, 0, nil)
                new.paragraphs[index].content.hasGap = hasGap
            }
            new.putSigns(first..<end, lists)
            return edit(first..<end, Array(new.paragraphs[first..<end]), selection)
        }
        var selection = selection
        for index in places {
            var content = new.paragraphs[index].content
            // A checkbox that was only a letter becomes the sign of the item.
            var isDone: Bool?
            if content.marker == nil, let first = content.runs.first, first.picture == nil, let sign = first.text.first,
                sign == "☐" || sign == "☑"
            {
                let size = first.text.dropFirst().first == " " ? 2 : 1
                isDone = sign == "☑"
                content = FormattedText.Paragraph(like: content, runs: new.paragraphs[index].runs(size..<content.count))
                func moved(_ place: TextPlace) -> TextPlace {
                    place.paragraph == index ? TextPlace(index, max(place.letter - size, 0)) : place
                }
                selection = TextSelection(moved(selection.start), moved(selection.end))
            }
            if case .heading = content.kind { content.kind = .body }
            content.level = max(content.level, 1)
            content.hasGap = index == last && content.hasGap
            if Self.list(content) != kind {
                switch kind {
                case .dots: content.marker = Self.dot(content.level)
                case .tasks: content.marker = isDone == true ? "☑" : "☐"
                default: content.marker = "1."
                }
                new.paragraphs[index].list = kind == .numbers ? .unknown : nil
            }
            new.paragraphs[index].content = content
        }
        if kind == .numbers { new.putSigns(first..<last + 1, lists, start: start) }
        return edit(first..<last + 1, Array(new.paragraphs[first..<last + 1]), selection)
    }

    /// Items with everything inside of them
    private func moving(levels: Int, _ range: Range<Int>, _ selection: TextSelection, _ lists: NumberedLists) -> ParagraphEdit? {
        guard let first = range.first(where: { paragraphs[$0].content.level > 0 && paragraphs[$0].content.cell == nil }),
            var last = range.last(where: { paragraphs[$0].content.level > 0 && paragraphs[$0].content.cell == nil })
        else { return nil }
        // A second paragraph of an item moves with the item.
        var start = first
        while start > 0, paragraphs[start].content.marker == nil, paragraphs[start - 1].content.level >= paragraphs[start].content.level {
            start -= 1
        }
        guard paragraphs[start].content.marker != nil else { return nil }
        last = item(at: last).upperBound - 1
        if levels > 0 {
            // An item is at most one level deeper than the one before it.
            guard start > 0, paragraphs[start - 1].content.cell == nil,
                paragraphs[start - 1].content.level >= paragraphs[start].content.level
            else { return nil }
            guard paragraphs[start...last].contains(where: { $0.content.level > 0 && $0.content.level < Self.deepestLevel }) else {
                return nil
            }
        }
        var new = self
        for index in start...last where new.paragraphs[index].content.level > 0 {
            let level = new.paragraphs[index].content.level
            new.paragraphs[index].content.level = levels > 0 ? max(min(level + 1, Self.deepestLevel), level) : max(level - 1, 1)
        }
        guard zip(new.paragraphs[start...last], paragraphs[start...last]).contains(where: { $0.content.level != $1.content.level }) else {
            return nil
        }
        new.putSigns(start..<last + 1, lists)
        return edit(start..<last + 1, Array(new.paragraphs[start...last]), selection)
    }

    /// The item goes one level up with what is inside of it, from the first level it becomes a usual paragraph.
    func leavingLevel(_ index: Int, _ lists: NumberedLists) -> ParagraphEdit? {
        let cursor = TextPlace(index, 0)
        let selection = TextSelection(cursor, cursor)
        let isDeep = paragraphs[index].content.level > 1 && paragraphs[index].content.cell == nil
        return isDeep ? moving(levels: -1, index..<index + 1, selection, lists) : listing(nil, index..<index + 1, selection, lists)
    }

    // MARK: Lines and moving

    private func line(after selection: TextSelection) -> ParagraphEdit? {
        let index = selection.end.paragraph
        let content = paragraphs[index].content
        guard content.cell == nil else { return nil }
        var line = FormattedText.Paragraph()
        (line.kind, line.box) = (.line, content.box == .title ? .inside : content.box)
        var new = [Paragraph(line, origin: nil)]
        let isReplaced = content.kind == .body && content.count == 0 && content.box != .title
        let next = index + 1 < paragraphs.count ? paragraphs[index + 1].content : nil
        // The cursor needs a text after the line.
        if next == nil || next?.cell != nil || next?.kind == .line || next?.box != line.box {
            new.append(Paragraph(.body(in: nil, line.box), origin: isReplaced ? paragraphs[index].origin : nil))
        }
        return ParagraphEdit(
            range: isReplaced ? index..<index + 1 : index + 1..<index + 1,
            new: new,
            cursor: TextPlace(index + (isReplaced ? 1 : 2), 0)
        )
    }

    /// The paragraphs or the items with everything inside of them change places with their neighbor. A table and a code block are moved over as a whole.
    private func move(up isUp: Bool, _ range: Range<Int>, _ selection: TextSelection, _ lists: NumberedLists) -> ParagraphEdit? {
        guard paragraphs[range].allSatisfy({ $0.content.cell == nil }) else { return nil }
        var own = range
        for index in range where paragraphs[index].content.marker != nil {
            own = own.lowerBound..<max(own.upperBound, item(at: index).upperBound)
        }
        // The title of a folding block goes with everything under it.
        for index in range where paragraphs[index].content.box == .title {
            if let box = box(at: index) { own = min(own.lowerBound, box.lowerBound)..<max(own.upperBound, box.upperBound) }
        }
        guard isUp ? own.lowerBound > 0 : own.upperBound < paragraphs.count else { return nil }
        let isWholeBox = own.allSatisfy { index in
            box(at: index).map { own.lowerBound <= $0.lowerBound && $0.upperBound <= own.upperBound } ?? false
        }
        let level = paragraphs[own.lowerBound].content.marker == nil ? 0 : paragraphs[own.lowerBound].content.level
        let isInCode = paragraphs[own.lowerBound].content.kind == .code
        let near = isUp ? own.lowerBound - 1 : own.upperBound
        let content = paragraphs[near].content
        var other = near..<near + 1
        func grow(while isPart: (FormattedText.Paragraph) -> Bool) {
            while other.lowerBound > 0, isPart(paragraphs[other.lowerBound - 1].content) { other = other.lowerBound - 1..<other.upperBound }
            while other.upperBound < paragraphs.count, isPart(paragraphs[other.upperBound].content) {
                other = other.lowerBound..<other.upperBound + 1
            }
        }
        if let cell = content.cell {
            grow { $0.cell?.table == cell.table }
        } else if content.kind == .code, !isInCode {
            grow { $0.kind == .code && $0.cell == nil }
        } else if content.level > 0, level > 0, content.level >= level {
            // The neighbor of the same level with everything inside of it
            if isUp {
                while other.lowerBound > 0,
                    paragraphs[other.lowerBound].content.level > level || paragraphs[other.lowerBound].content.marker == nil,
                    paragraphs[other.lowerBound - 1].content.level >= level
                { other = other.lowerBound - 1..<other.upperBound }
            } else {
                other = item(at: near)
            }
        } else if content.level > 0, level == 0 {
            if isUp {
                while other.lowerBound > 0,
                    paragraphs[other.lowerBound].content.level > 1 || paragraphs[other.lowerBound].content.marker == nil,
                    paragraphs[other.lowerBound - 1].content.level > 0
                { other = other.lowerBound - 1..<other.upperBound }
            } else {
                other = item(at: near)
            }
        }
        if isWholeBox, let box = box(at: near) { other = box }
        other = other.clamped(to: isUp ? 0..<own.lowerBound : own.upperBound..<paragraphs.count)
        let all = min(own.lowerBound, other.lowerBound)..<max(own.upperBound, other.upperBound)
        var new = self
        let moved = Array(paragraphs[own])
        let passed = Array(paragraphs[other])
        new.paragraphs.replaceSubrange(all, with: isUp ? moved + passed : passed + moved)
        let shift = isUp ? -other.count : other.count
        let place = own.lowerBound + shift
        // Two tables would become one.
        for edge in [all.lowerBound, all.upperBound, isUp ? all.lowerBound + own.count : all.lowerBound + other.count]
        where edge > 0 && edge < new.paragraphs.count {
            if let before = new.paragraphs[edge - 1].content.cell, let after = new.paragraphs[edge].content.cell,
                before.table != after.table
            {
                return nil
            }
        }
        if level > 0 {
            // The first item of a list cannot be deep.
            let before = place > 0 && new.paragraphs[place - 1].content.cell == nil ? new.paragraphs[place - 1].content.level : 0
            let extra = level - (before + 1)
            if extra > 0 {
                for index in place..<place + own.count {
                    new.paragraphs[index].content.level = max(new.paragraphs[index].content.level - extra, 1)
                }
            }
            new.putSigns(place..<place + own.count, lists)
        }
        // It goes into a panel and out of it, a whole panel stays one.
        if !isWholeBox {
            let before = place > 0 ? new.paragraphs[place - 1].content : nil
            let after = place + own.count < new.paragraphs.count ? new.paragraphs[place + own.count].content : nil
            func isInside(_ box: FormattedText.Box?) -> Bool { box == .inside || box != nil && box?.isFold == false }
            var box: FormattedText.Box?
            if let next = after, next.cell == nil, isInside(next.box), let last = before, last.cell == nil,
                last.box == next.box || next.box == .inside && last.box == .title
            {
                box = next.box
            }
            for index in place..<place + own.count where new.paragraphs[index].content.cell == nil {
                let old = new.paragraphs[index].content.box
                let stays =
                    old != nil
                    && (before?.cell == nil && (before?.box == old || old == .inside && before?.box == .title)
                        || old != .inside && after?.cell == nil && after?.box == old)
                if !stays { new.paragraphs[index].content.box = box }
            }
        }
        // The end of the selection may stand in the next paragraph, which was not moved.
        let end = selection.end.paragraph + shift
        let cursor =
            end < new.paragraphs.count && range.contains(selection.end.paragraph)
            ? TextPlace(end, selection.end.letter) : TextPlace(range.upperBound - 1 + shift, paragraphs[range.upperBound - 1].content.count)
        return ParagraphEdit(
            range: all,
            new: Array(new.paragraphs[all]),
            cursor: cursor,
            start: TextPlace(selection.start.paragraph + shift, selection.start.letter)
        )
    }
}

// MARK: - Markdown while typing

extension EditedText {
    /// Signs at the start of a paragraph
    /// - Parameter place: the cursor after the typed space
    public func sign(beforeSpaceAt place: TextPlace, _ lists: NumberedLists) -> (edit: ParagraphEdit, command: TextCommand)? {
        let index = place.paragraph
        let content = paragraphs[index].content
        guard content.kind == .body, content.cell == nil, content.marker == nil, content.quote == 0, content.level == 0, place.letter > 1
        else { return nil }
        let typed = paragraphs[index].runs(0..<place.letter)
        guard typed.allSatisfy({ $0.picture == nil && !$0.style.isCode }) else { return nil }
        let text = typed.map(\.text).joined()
        guard text.last == " " || text.last == "\u{A0}" else { return nil }
        let command: TextCommand
        var start = 1
        var isDone = false
        switch text.dropLast() {
        case "#": command = .heading(1)
        case "##": command = .heading(2)
        case "###": command = .heading(3)
        case "-", "*": command = .list(.dots)
        case "[]", "[ ]": command = .list(.tasks)
        case "[x]", "[X]", "[х]", "[Х]": (command, isDone) = (.list(.tasks), true)
        case ">": command = .quote
        case let sign:
            guard sign.last == ".", sign.count <= 4, let number = Int(sign.dropLast()), number >= 0 else { return nil }
            (command, start) = (.list(.numbers), number)
        }
        var new = self
        new.paragraphs[index] = paragraphs[index].with(runs: paragraphs[index].runs(place.letter..<content.count))
        let cursor = TextPlace(index, 0)
        let selection = TextSelection(cursor, cursor)
        let edit =
            command == .list(.numbers)
            ? new.listing(.numbers, index..<index + 1, selection, lists, start: start) : new.applying(command, to: selection, lists)
        guard var edit, edit.range == index..<index + 1 else { return nil }
        if isDone { edit.new[0].content.marker = "☑" }
        edit.start = nil
        return (edit, command)
    }

    /// Three backquotes and three hyphens before a new line
    public func sign(beforeNewLineAt place: TextPlace) -> (edit: ParagraphEdit, command: TextCommand)? {
        let index = place.paragraph
        let paragraph = paragraphs[index]
        let content = paragraph.content
        guard content.kind == .body, content.cell == nil, content.marker == nil, content.quote == 0, content.level == 0,
            place.letter == content.count, content.runs.allSatisfy({ $0.picture == nil && !$0.style.isCode })
        else { return nil }
        let text = content.runs.map(\.text).joined()
        guard content.box != .title else { return nil }
        if text == "---" {
            var line = FormattedText.Paragraph()
            (line.kind, line.box) = (.line, content.box)
            return (
                ParagraphEdit(
                    range: index..<index + 1,
                    new: [Paragraph(line, origin: nil), Paragraph(.body(in: nil, content.box), origin: paragraph.origin)],
                    cursor: TextPlace(index + 1, 0)
                ), .line
            )
        }
        guard text.hasPrefix("```"), text.dropFirst(3).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+#-".contains($0)) }),
            text.count < 20
        else { return nil }
        var code = FormattedText.Paragraph()
        (code.kind, code.hasGap, code.box) = (.code, true, content.box)
        return (
            ParagraphEdit(range: index..<index + 1, new: [Paragraph(code, origin: paragraph.origin)], cursor: TextPlace(index, 0)), .code
        )
    }

    private static let signs: [(sign: String, mark: TextMark)] = [("**", .bold), ("~~", .struck), ("*", .italic), ("`", .code)]

    /// `**bold**`, `*italic*`, `~~struck~~` and `` `code` `` when the last sign is typed
    /// - Parameter place: the cursor after it
    public func sign(closedAt place: TextPlace) -> (edit: ParagraphEdit, mark: TextMark, next: FormattedText.Style)? {
        let index = place.paragraph
        let paragraph = paragraphs[index]
        let content = paragraph.content
        guard content.kind != .code, content.kind != .line else { return nil }
        let text = paragraph.runs(0..<place.letter).map(\.text).joined() as NSString
        let next = style(at: place)
        for (sign, mark) in Self.signs where text.hasSuffix(sign) {
            let size = sign.utf16.count
            let end = text.length - size
            guard end > size else { continue }
            let open = text.range(of: sign, options: [.backwards, .literal], range: NSRange(location: 0, length: end))
            guard open.location != NSNotFound, NSMaxRange(open) < end else { continue }
            let inside = text.substring(with: NSRange(location: NSMaxRange(open), length: end - NSMaxRange(open)))
            let own = String(sign.first!)
            // `2 * 3 * 4` and `a*b*c` are not styles, and the first closing sign of `**bold**` is not the last one.
            func near(_ place: Int) -> Character? {
                place >= 0 && place < text.length ? text.substring(with: text.rangeOfComposedCharacterSequence(at: place)).first : nil
            }
            let before = near(open.location - 1)
            guard inside.first?.isWhitespace == false, inside.last?.isWhitespace == false, !inside.hasPrefix(own), !inside.hasSuffix(own),
                before.map({ String($0) != own && !$0.isLetter && !$0.isNumber }) ?? true
            else { continue }
            let inner = paragraph.runs(NSMaxRange(open)..<end)
            guard inner.allSatisfy({ $0.picture == nil }), !paragraph.runs(open.location..<place.letter).contains(where: \.style.isCode)
            else { continue }
            if case .heading = content.kind, mark == .bold { continue }
            let changed = inner.map { run in
                var run = run
                run.style[mark] = true
                return run
            }
            let new = paragraph.with(runs: paragraph.runs(0..<open.location) + changed + paragraph.runs(place.letter..<content.count))
            return (ParagraphEdit(range: index..<index + 1, new: [new], cursor: TextPlace(index, place.letter - 2 * size)), mark, next)
        }
        return nil
    }
}

extension EditedText.Paragraph {
    /// - Parameter range: in UTF-16. Pictures have no styles.
    func changingStyles(in range: Range<Int>, withPictures: Bool = false, _ change: (inout FormattedText.Style) -> Void) -> Self {
        guard !range.isEmpty else { return self }
        let middle = runs(range).map { run in
            guard run.picture == nil || withPictures else { return run }
            var run = run
            change(&run.style)
            return run
        }
        return with(runs: runs(0..<range.lowerBound) + middle + runs(range.upperBound..<content.count))
    }
}

extension FormattedText.Paragraph {
    fileprivate mutating func changeStyles(_ change: (inout FormattedText.Style) -> Void) {
        var new = runs
        for index in new.indices where new[index].picture == nil { change(&new[index].style) }
        self = FormattedText.Paragraph(like: self, runs: new)
    }
}
