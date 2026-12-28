import Foundation

/// Everything that changes the cells of a table. Each one is one step of undo.
public enum TableAction: Hashable, Sendable {
    case rowAbove, rowBelow, columnLeft, columnRight
    case rowUp, rowDown, moveLeft, moveRight
    case headerRow
    case sort(isRising: Bool)
    case deleteRow, deleteColumn, deleteTable

    static let all: [TableAction] = [
        .rowAbove, .rowBelow, .columnLeft, .columnRight, .rowUp, .rowDown, .moveLeft, .moveRight, .headerRow, .sort(isRising: true),
        .sort(isRising: false), .deleteRow, .deleteColumn, .deleteTable
    ]
}

/// The table with the cursor
public struct TableState: Hashable, Sendable {
    public let table: Int
    /// The cell with the cursor
    public let row: Int, column: Int
    public let hasHeaderRow: Bool
    public let possible: Set<TableAction>
}

/// A table as rows and columns. After every change its cells fill it the same way as before, so no cell is torn.
struct TableGrid {
    typealias Cell = FormattedText.Cell
    typealias Paragraph = EditedText.Paragraph

    struct Entry {
        var cell: Cell
        var paragraphs: [Paragraph]
        /// The first paragraph of the cell in the text before the change. `nil` for a new cell.
        var old: Int?
    }

    let table: Int, range: Range<Int>
    var entries: [Entry] = []
    var rows: Int, columns: Int

    /// - Parameter index: any paragraph of the table
    init?(_ paragraphs: [Paragraph], at index: Int) {
        guard paragraphs.indices.contains(index), let table = paragraphs[index].content.cell?.table else { return nil }
        var start = index
        var end = index + 1
        while start > 0, paragraphs[start - 1].content.cell?.table == table { start -= 1 }
        while end < paragraphs.count, paragraphs[end].content.cell?.table == table { end += 1 }
        (self.table, range, rows, columns) = (table, start..<end, 0, 0)
        for index in range {
            let cell = paragraphs[index].content.cell!
            if let last = entries.last?.cell, last.row == cell.row, last.column == cell.column {
                entries[entries.count - 1].paragraphs.append(paragraphs[index])
            } else {
                entries.append(Entry(cell: cell, paragraphs: [paragraphs[index]], old: index))
            }
            (rows, columns) = (max(rows, cell.row + cell.rows), max(columns, cell.column + cell.columns))
        }
    }

    // MARK: What is there

    func entry(_ row: Int, _ column: Int) -> Int? { entries.firstIndex { $0.cell.covers(row, column) } }

    /// The first row only has cells of a header.
    var hasHeaderRow: Bool {
        let first = entries.filter { $0.cell.row == 0 }
        return !first.isEmpty && first.allSatisfy(\.cell.isHeader)
    }
    var hasHeaderColumn: Bool {
        let first = entries.filter { $0.cell.column == 0 && $0.cell.row > 0 }
        return !first.isEmpty && first.allSatisfy(\.cell.isHeader) && !entries.allSatisfy(\.cell.isHeader)
    }

    /// Two rows can change places if no tall cell holds them.
    func canSwapRows(_ upper: Int) -> Bool {
        upper >= (hasHeaderRow ? 1 : 0) && upper + 1 < rows
            && entries.allSatisfy { $0.cell.rows == 1 || !$0.cell.rowRange.overlaps(upper..<upper + 2) }
    }
    func canSwapColumns(_ left: Int) -> Bool {
        left >= (hasHeaderColumn ? 1 : 0) && left + 1 < columns
            && entries.allSatisfy { $0.cell.columns == 1 || !$0.cell.columnRange.overlaps(left..<left + 2) }
    }
    private var sortedRows: Range<Int> { (hasHeaderRow ? 1 : 0)..<max(rows, 1) }
    var canSort: Bool {
        sortedRows.count > 1 && entries.allSatisfy { $0.cell.rows == 1 || $0.cell.rowRange.upperBound <= sortedRows.lowerBound }
    }

    func can(_ action: TableAction, _ row: Int, _ column: Int, mayGrow: Bool = true) -> Bool {
        let hasRoom = mayGrow
        return switch action {
        // The header stays the first row.
        case .rowAbove: hasRoom && !(row == 0 && hasHeaderRow)
        case .rowBelow: hasRoom
        case .columnLeft, .columnRight: hasRoom && columns < FormattedText.limits.columns
        case .rowUp: row > 0 && canSwapRows(row - 1)
        case .rowDown: canSwapRows(row)
        case .moveLeft: column > 0 && canSwapColumns(column - 1)
        case .moveRight: canSwapColumns(column)
        case .sort: canSort
        case .headerRow, .deleteRow, .deleteColumn, .deleteTable: true
        }
    }

    // MARK: Changes

    /// A new cell looks like the one next to it, but only a header passes on its color.
    private func fresh(_ row: Int, _ column: Int, like other: Entry?, isHeader: Bool, keepsFill: Bool) -> Entry {
        var cell = Cell(table: table, row: row, column: column)
        var paragraph = FormattedText.Paragraph.body()
        cell.isHeader = isHeader
        if keepsFill { cell.fill = other?.cell.fill }
        paragraph.cell = cell
        if let first = other?.paragraphs.first?.content, first.kind == .body, first.marker == nil { paragraph.alignment = first.alignment }
        return Entry(cell: cell, paragraphs: [Paragraph(paragraph, origin: nil)])
    }

    mutating func insertRow(at row: Int) {
        let isColumn = hasHeaderColumn
        let hasHeader = hasHeaderRow
        let old = self
        var covered: Set<Int> = []
        for index in entries.indices {
            if entries[index].cell.row >= row {
                entries[index].cell.row += 1
            } else if entries[index].cell.rowRange.upperBound > row {
                entries[index].cell.rows += 1
                covered.formUnion(entries[index].cell.columnRange)
            }
        }
        // Under a header the row below shows how a usual one looks.
        let model = row > 1 || row == 1 && !hasHeader || old.rows <= row ? row - 1 : row
        for column in 0..<columns where !covered.contains(column) {
            let other = old.entry(max(model, 0), column).map { old.entries[$0] }
            entries.append(
                fresh(row, column, like: model == 0 && hasHeader ? nil : other, isHeader: isColumn && column == 0, keepsFill: false)
            )
        }
        rows += 1
        sort()
    }

    mutating func insertColumn(at column: Int) {
        let hasHeader = hasHeaderRow
        let old = self
        var covered: Set<Int> = []
        for index in entries.indices {
            if entries[index].cell.column >= column {
                entries[index].cell.column += 1
            } else if entries[index].cell.columnRange.upperBound > column {
                entries[index].cell.columns += 1
                covered.formUnion(entries[index].cell.rowRange)
            }
        }
        let isFirstColored = Set(old.entries.filter { $0.cell.row == 0 }.map(\.cell.fill)).count == 1
        let model = column > 1 || column == 1 && !old.hasHeaderColumn || old.columns <= column ? column - 1 : column
        for row in 0..<rows where !covered.contains(row) {
            let other = old.entry(row, max(model, 0)).map { old.entries[$0] }
            entries.append(fresh(row, column, like: other, isHeader: hasHeader && row == 0, keepsFill: row == 0 && isFirstColored))
        }
        columns += 1
        sort()
    }

    mutating func deleteRow(_ row: Int) {
        entries.removeAll { $0.cell.row == row && $0.cell.rows == 1 }
        for index in entries.indices {
            if entries[index].cell.rowRange.contains(row) {
                entries[index].cell.rows -= 1
            } else if entries[index].cell.row > row {
                entries[index].cell.row -= 1
            }
        }
        rows -= 1
        sort()
    }

    mutating func deleteColumn(_ column: Int) {
        entries.removeAll { $0.cell.column == column && $0.cell.columns == 1 }
        for index in entries.indices {
            if entries[index].cell.columnRange.contains(column) {
                entries[index].cell.columns -= 1
            } else if entries[index].cell.column > column {
                entries[index].cell.column -= 1
            }
        }
        columns -= 1
        sort()
    }

    mutating func swapRows(_ upper: Int) {
        for index in entries.indices {
            if entries[index].cell.row == upper {
                entries[index].cell.row += 1
            } else if entries[index].cell.row == upper + 1 {
                entries[index].cell.row -= 1
            }
        }
        sort()
    }

    mutating func swapColumns(_ left: Int) {
        for index in entries.indices {
            if entries[index].cell.column == left {
                entries[index].cell.column += 1
            } else if entries[index].cell.column == left + 1 {
                entries[index].cell.column -= 1
            }
        }
        sort()
    }

    mutating func toggleHeader() {
        let isOn = !hasHeaderRow
        let isColumn = hasHeaderColumn
        for index in entries.indices where entries[index].cell.row == 0 {
            entries[index].cell.isHeader = isOn || isColumn && entries[index].cell.column == 0
        }
    }

    /// Rows with nothing in this column stay at the end in both directions.
    mutating func sort(by column: Int, isRising: Bool) {
        let own = sortedRows
        let keys = own.map { row in entry(row, column).map { SortKey(entries[$0].text) } ?? SortKey("") }
        let kind = SortKey.common(keys)
        let order = Array(own).sorted { first, second in
            let (one, other) = (keys[first - own.lowerBound], keys[second - own.lowerBound])
            if one.text.isEmpty || other.text.isEmpty {
                return one.text.isEmpty == other.text.isEmpty ? first < second : other.text.isEmpty
            }
            switch one.compare(other, as: kind) {
            case .orderedSame: return first < second
            case .orderedAscending: return isRising
            case .orderedDescending: return !isRising
            }
        }
        var places: [Int: Int] = [:]
        for (new, old) in order.enumerated() { places[old] = own.lowerBound + new }
        for index in entries.indices { if let new = places[entries[index].cell.row] { entries[index].cell.row = new } }
        sort()
    }

    private mutating func sort() { entries.sort { ($0.cell.row, $0.cell.column) < ($1.cell.row, $1.cell.column) } }

    /// The paragraphs of the table with their cells
    var paragraphs: [Paragraph] {
        entries.flatMap { entry in
            entry.paragraphs.map { paragraph in
                var paragraph = paragraph
                paragraph.content.cell = entry.cell
                return paragraph
            }
        }
    }

    /// Where the paragraphs of a cell begin in the text after the change
    func start(of index: Int) -> Int { range.lowerBound + entries[..<index].reduce(0) { $0 + $1.paragraphs.count } }
}

extension TableGrid.Entry {
    fileprivate var text: String {
        paragraphs.map { $0.content.runs.filter { $0.picture == nil }.map(\.text).joined() }.joined(separator: " ").trimmingCharacters(
            in: .whitespacesAndNewlines
        )
    }
}

extension FormattedText.Cell {
    var rowRange: Range<Int> { row..<row + rows }
    var columnRange: Range<Int> { column..<column + columns }
    func covers(_ row: Int, _ column: Int) -> Bool { rowRange.contains(row) && columnRange.contains(column) }
}

/// Numbers and dates are not sorted by their letters.
struct SortKey {
    enum Kind { case number, date, text }

    let text: String
    private let number: Double?, date: Int?

    init(_ text: String) {
        self.text = text
        (number, date) = (Self.number(text), Self.date(text))
    }

    static func common(_ keys: [SortKey]) -> Kind {
        let all = keys.filter { !$0.text.isEmpty }
        if all.allSatisfy({ $0.date != nil }) { return .date }
        return all.allSatisfy { $0.number != nil } ? .number : .text
    }

    func compare(_ other: SortKey, as kind: Kind) -> ComparisonResult {
        func order<Value: Comparable>(_ first: Value, _ second: Value) -> ComparisonResult {
            first == second ? .orderedSame : first < second ? .orderedAscending : .orderedDescending
        }
        switch kind {
        case .number: return order(number ?? 0, other.number ?? 0)
        case .date: return order(date ?? 0, other.date ?? 0)
        case .text: return text.localizedStandardCompare(other.text)
        }
    }

    /// `1 234,50 ₴`, `$1,234.50`, `-12%`
    static func number(_ text: String) -> Double? {
        guard
            let match = text.wholeMatch(
                of: /(?:[\p{Sc}]\s?)?([-+−–]?)\s?(?:[\p{Sc}]\s?)?(\d[\d\s\u{A0}\u{202F}'’.,]*)\s?(?:%|\p{Sc}|\p{L}{1,3}\.?)?/
            )
        else { return nil }
        var digits = match.2.filter { $0.isNumber || $0 == "." || $0 == "," }
        // The last sign is the one of a fraction, unless it separates thousands.
        if let last = digits.lastIndex(where: { $0 == "." || $0 == "," }) {
            let sign = digits[last]
            let rest = digits.distance(from: last, to: digits.endIndex) - 1
            let count = digits.count { $0 == sign }
            let isMixed = digits.contains { $0 != sign && !$0.isNumber }
            let isFraction = count == 1 && (isMixed || rest != 3 || digits.hasPrefix("0") || sign == ".")
            let whole = digits[..<last].filter(\.isNumber)
            let fraction = digits[digits.index(after: last)...]
            digits = isFraction ? whole + "." + fraction : whole + fraction
        }
        return Double(digits).map { match.1.isEmpty || match.1 == "+" ? $0 : -$0 }
    }

    /// `2026-12-24` and `24.12.2026`. With slashes nobody knows which one is the month.
    static func date(_ text: String) -> Int? {
        if let match = text.wholeMatch(of: /(\d{4})-(\d{1,2})-(\d{1,2})/), let year = Int(match.1), let month = Int(match.2),
            let day = Int(match.3)
        {
            return (year * 100 + month) * 100 + day
        }
        if let match = text.wholeMatch(of: /(\d{1,2})\.(\d{1,2})\.(\d{4})/), let day = Int(match.1), let month = Int(match.2),
            let year = Int(match.3), month <= 12, day <= 31
        {
            return (year * 100 + month) * 100 + day
        }
        return nil
    }
}

extension EditedText {
    // MARK: The cell with the cursor

    func tableState(at index: Int) -> TableState? {
        guard let cell = paragraphs[index].content.cell, let grid = TableGrid(paragraphs, at: index) else { return nil }
        let count = paragraphs.lazy.compactMap(\.content.cell).count
        let possible = TableAction.all.filter { action in
            let more =
                switch action {
                case .rowAbove, .rowBelow: grid.columns
                case .columnLeft, .columnRight: grid.rows
                default: 0
                }
            return grid.can(
                action,
                action == .rowDown ? cell.rowRange.upperBound - 1 : cell.row,
                action == .moveRight ? cell.columnRange.upperBound - 1 : cell.column,
                mayGrow: count + more <= FormattedText.limits.cells
            )
        }
        return TableState(table: cell.table, row: cell.row, column: cell.column, hasHeaderRow: grid.hasHeaderRow, possible: Set(possible))
    }

    /// All letters of the cell of this paragraph
    public func cell(at index: Int) -> TextSelection? {
        guard paragraphs.indices.contains(index), let cell = paragraphs[index].content.cell else { return nil }
        var start = index
        var end = index
        while start > 0, let other = paragraphs[start - 1].content.cell, other.table == cell.table, other.row == cell.row,
            other.column == cell.column
        { start -= 1 }
        while end + 1 < paragraphs.count, let other = paragraphs[end + 1].content.cell, other.table == cell.table, other.row == cell.row,
            other.column == cell.column
        { end += 1 }
        return TextSelection(TextPlace(start, 0), TextPlace(end, paragraphs[end].content.count))
    }

    /// The cell that Tab goes to. `nil` at the end of the table.
    public func cell(after index: Int, isBack: Bool = false) -> TextSelection? {
        guard let own = cell(at: index), let table = paragraphs[index].content.cell?.table else { return nil }
        let next = isBack ? own.start.paragraph - 1 : own.end.paragraph + 1
        guard paragraphs.indices.contains(next), paragraphs[next].content.cell?.table == table else { return nil }
        return cell(at: next)
    }

    /// The cell under or above this one
    public func cell(under index: Int, isAbove: Bool = false) -> TextSelection? {
        guard let cell = paragraphs[index].content.cell, let grid = TableGrid(paragraphs, at: index),
            let entry = grid.entry(isAbove ? cell.row - 1 : cell.rowRange.upperBound, cell.column)
        else { return nil }
        return self.cell(at: grid.start(of: entry))
    }

    /// The paragraphs of the table around this one
    public func table(at index: Int) -> Range<Int>? { TableGrid(paragraphs, at: index)?.range }

    // MARK: Whole rows and columns

    /// A row or a column that the user has chosen by its handle
    public struct TableLine: Hashable, Sendable {
        public let table: Int, isRow: Bool, index: Int

        public init(table: Int, isRow: Bool, index: Int) { (self.table, self.isRow, self.index) = (table, isRow, index) }
    }

    /// The first letters of the cells in a row or a column
    public func cells(of line: TableLine) -> [TextSelection] {
        guard let first = paragraphs.firstIndex(where: { $0.content.cell?.table == line.table }),
            let grid = TableGrid(paragraphs, at: first)
        else { return [] }
        return grid.entries.indices.filter {
            (line.isRow ? grid.entries[$0].cell.rowRange : grid.entries[$0].cell.columnRange).contains(line.index)
        }.compactMap { cell(at: grid.start(of: $0)) }
    }

    /// A row or a column as a table of its own
    public func part(_ line: TableLine) -> EditedText? {
        let own = cells(of: line)
        guard !own.isEmpty else { return nil }
        var result: [Paragraph] = []
        for cell in own {
            for index in cell.start.paragraph...cell.end.paragraph {
                var paragraph = paragraphs[index]
                var place = paragraph.content.cell!
                if line.isRow { (place.row, place.rows) = (0, 1) } else { (place.column, place.columns) = (0, 1) }
                paragraph.content.cell = place
                paragraph = Paragraph(paragraph.content, origin: nil, list: paragraph.list)
                result.append(paragraph)
            }
        }
        return EditedText(result, embedded: embedded)
    }

    /// A style for every cell of a row or a column
    public func applying(_ command: TextCommand, to line: TableLine, _ lists: NumberedLists) -> ParagraphEdit? {
        let own = cells(of: line)
        guard let first = own.first, let last = own.last else { return nil }
        var new = self
        var state = self.state(of: first)
        // Only what all of them have can be taken away.
        for cell in own.dropFirst() where !(cell.start.paragraph == cell.end.paragraph && cell.isEmpty) {
            state.marks.formIntersection(self.state(of: cell).marks)
        }
        for cell in own { if let edit = new.applying(command, to: cell, lists, state) { _ = new.apply(edit, lists) } }
        let range = first.start.paragraph..<last.end.paragraph + 1
        guard new.paragraphs.count == paragraphs.count else { return nil }
        return edit(range, Array(new.paragraphs[range]), TextSelection(first.start, first.start))
    }

    // MARK: Actions

    /// - Parameter line: the chosen row or column. Otherwise the cell with the cursor decides.
    public func applying(_ action: TableAction, at place: TextPlace, line: TableLine? = nil) -> ParagraphEdit? {
        guard paragraphs.indices.contains(place.paragraph), let cell = paragraphs[place.paragraph].content.cell,
            var grid = TableGrid(paragraphs, at: place.paragraph), let own = grid.entry(cell.row, cell.column)
        else { return nil }
        if action == .deleteTable { return deletingTable(grid.range) }
        var row = cell.row
        var column = cell.column
        if let line, line.table == cell.table { if line.isRow { row = line.index } else { column = line.index } }
        // Below and on the right of a merged cell is behind all of it.
        let lastRow = line?.isRow == true ? row : cell.rowRange.upperBound - 1
        let lastColumn = line?.isRow == false ? column : cell.columnRange.upperBound - 1
        guard grid.can(action, action == .rowDown ? lastRow : row, action == .moveRight ? lastColumn : column) else { return nil }
        let old = grid.entries[own].old!
        /// The cell where the cursor goes. `nil` if it stays in its own one.
        var goal: (row: Int, column: Int)?
        switch action {
        case .rowAbove:
            grid.insertRow(at: row)
            goal = (row, column)
        case .rowBelow:
            grid.insertRow(at: lastRow + 1)
            goal = (lastRow + 1, column)
        case .columnLeft:
            grid.insertColumn(at: column)
            goal = (row, column)
        case .columnRight:
            grid.insertColumn(at: lastColumn + 1)
            goal = (row, lastColumn + 1)
        case .rowUp: grid.swapRows(row - 1)
        case .rowDown: grid.swapRows(lastRow)
        case .moveLeft: grid.swapColumns(column - 1)
        case .moveRight: grid.swapColumns(lastColumn)
        case .headerRow: grid.toggleHeader()
        case .sort(let isRising): grid.sort(by: column, isRising: isRising)
        case .deleteRow:
            grid.deleteRow(row)
            goal = (min(row, max(grid.rows - 1, 0)), column)
        case .deleteColumn:
            grid.deleteColumn(column)
            goal = (row, min(column, max(grid.columns - 1, 0)))
        case .deleteTable: break
        }
        guard !grid.entries.isEmpty, grid.rows > 0, grid.columns > 0 else { return deletingTable(grid.range) }
        var cursor = TextPlace(grid.range.lowerBound, 0)
        if let goal, let index = grid.entry(goal.row, goal.column) {
            cursor = TextPlace(grid.start(of: index), 0)
        } else if let index = grid.entries.firstIndex(where: { $0.old == old }) {
            cursor = TextPlace(grid.start(of: index) + place.paragraph - old, place.letter)
        }
        var new = self
        new.paragraphs.replaceSubrange(grid.range, with: grid.paragraphs)
        guard new.fits else { return nil }
        return difference(new, cursor)
    }

    private func deletingTable(_ range: Range<Int>) -> ParagraphEdit {
        replacing(TextPlace(range.lowerBound, 0), TextPlace(range.upperBound - 1, paragraphs[range.upperBound - 1].content.count), with: "")
    }

    /// A new table under the paragraph with the cursor. An empty paragraph gives its place to it.
    /// - Returns: `nil` in a cell, which cannot have a table inside
    func insertingTable(after selection: TextSelection, rows: Int = 3, columns: Int = 3) -> ParagraphEdit? {
        let index = selection.end.paragraph
        let content = paragraphs[index].content
        guard content.cell == nil else { return nil }
        let table = (paragraphs.lazy.compactMap { $0.content.cell?.table }.max() ?? -1) + 1
        var new: [Paragraph] = []
        for row in 0..<rows {
            for column in 0..<columns {
                var cell = FormattedText.Cell(table: table, row: row, column: column)
                cell.isHeader = row == 0
                new.append(Paragraph(.body(in: cell), origin: nil))
            }
        }
        // It does not go into the middle of a list or a quote that is not empty.
        let isReplaced = content.kind == .body && content.count == 0
        let range = isReplaced ? index..<index + 1 : index + 1..<index + 1
        let before = range.lowerBound > 0 ? paragraphs[range.lowerBound - 1].content : nil
        let next = range.upperBound < paragraphs.count ? paragraphs[range.upperBound].content : nil
        var cursor = TextPlace(range.lowerBound, 0)
        if before?.cell != nil {
            new.insert(Paragraph(.body(), origin: nil), at: 0)
            cursor.paragraph += 1
        }
        if next == nil || next?.cell != nil { new.append(Paragraph(.body(), origin: isReplaced ? paragraphs[index].origin : nil)) }
        return ParagraphEdit(range: range, new: new, cursor: cursor)
    }

    // MARK: Pasting over cells

    /// A pasted table goes cell by cell over the ones there, from the cell with the cursor on. The table grows if it has to.
    /// - Returns: `nil` if the text is not one table or a merged cell is in the way
    func spreading(_ text: FormattedText, _ selection: TextSelection, _ lists: NumberedLists) -> (text: EditedText, cursor: TextPlace)? {
        let index = selection.start.paragraph
        guard let cell = paragraphs[index].content.cell, paragraphs[selection.end.paragraph].content.cell?.table == cell.table,
            var grid = TableGrid(paragraphs, at: index)
        else { return nil }
        let own = text.paragraphs.drop { $0.cell == nil && $0.isEmpty }
        let pasted = own.prefix { $0.cell != nil }
        guard let table = pasted.first?.cell?.table, pasted.allSatisfy({ $0.cell?.table == table }),
            own.dropFirst(pasted.count).allSatisfy({ $0.cell == nil && $0.isEmpty }),
            let source = TableGrid(pasted.map { Paragraph($0, origin: nil) }, at: 0)
        else { return nil }
        let rows = cell.row..<cell.row + source.rows
        let columns = cell.column..<cell.column + source.columns
        guard columns.upperBound <= FormattedText.limits.columns,
            (max(grid.rows, rows.upperBound)) * max(grid.columns, columns.upperBound) <= FormattedText.limits.cells
        else { return nil }
        guard
            !grid.entries.contains(where: {
                ($0.cell.rows > 1 || $0.cell.columns > 1) && $0.cell.rowRange.overlaps(rows) && $0.cell.columnRange.overlaps(columns)
            })
        else { return nil }
        while grid.rows < rows.upperBound { grid.insertRow(at: grid.rows) }
        while grid.columns < columns.upperBound { grid.insertColumn(at: grid.columns) }
        var last: Int?
        var new = self
        for entry in source.entries {
            guard let place = grid.entry(cell.row + entry.cell.row, cell.column + entry.cell.column) else { continue }
            let content = FormattedText(
                entry.paragraphs.map { paragraph in
                    var content = paragraph.content
                    content.cell = nil
                    return content
                }
            )
            // Its first paragraph stays the one of the cell, so its font stays too.
            var adopted = new.adopted(content, in: grid.entries[place].cell, near: grid.entries[place].paragraphs[0], lists)
            if let first = adopted.first {
                adopted[0] = Paragraph(first.content, origin: grid.entries[place].paragraphs[0].origin, list: first.list)
            }
            grid.entries[place].paragraphs = adopted
            last = max(last ?? place, place)
        }
        guard let last else { return nil }
        new.paragraphs.replaceSubrange(grid.range, with: grid.paragraphs)
        let end = grid.start(of: last) + grid.entries[last].paragraphs.count - 1
        return (new, TextPlace(end, new.paragraphs[end].content.count))
    }
}
