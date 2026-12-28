import Foundation

/// New, deleted and moved rows and columns, made in the page first, so that a moved cell keeps its font, color and width.
extension HTMLWriter {
    private typealias Cell = FormattedText.Cell

    /// A table of the page
    private struct Source {
        let table: Int, node: Int
        /// The tags of all rows, and the part of the table that each of them stands in
        var rows: [Int] = [], groups: [Int] = []
        /// The rows that are not shown, by the number of the shown one before them, or -1
        var hidden: [Int: [Int]] = [:]
        /// The shown paragraphs and the tag of every cell by its first row and column
        var cells: [[Int]: (cell: Cell, paragraphs: [Int], node: Int)] = [:]
        var columns = 0
    }

    private struct Change {
        let grid: TableGrid, source: Source
        /// Where every cell, row and column was. `nil` for a new one.
        var cells: [[Int]?], rows: [Int?], columns: [Int?]
        /// The rows that are not shown, as in `Source`. They stay when the row before them is deleted.
        var hidden: [Int: [Int]] {
            var result: [Int: [Int]] = [:]
            var last = -1
            for row in -1..<source.rows.count {
                if rows.contains(row) { last = row }
                if let own = source.hidden[row] { result[last, default: []] += own }
            }
            return result
        }

        var isNeeded: Bool {
            // A row that only has the lower parts of tall cells has nothing to be known by.
            grid.columns != source.columns || grid.rows != source.rows.count
                || rows.enumerated().contains { $0.element != nil && $0.element != $0.offset }
                || columns.enumerated().contains { $0.element != nil && $0.element != $0.offset }
                || zip(grid.entries, cells).contains { entry, place in
                    place.map { !Self.isSame(source.cells[$0]!.cell, entry.cell) } ?? true
                }
        }
        static func isSame(_ first: Cell, _ second: Cell) -> Bool {
            first.row == second.row && first.column == second.column && first.rows == second.rows && first.columns == second.columns
                && first.isHeader == second.isHeader
        }
    }

    /// A page whose tables already have the cells of the edited text, and the text that knows its places there
    /// - Returns: `nil` if the tables are the same or it cannot be done in their place
    func withTables(of text: EditedText) -> (writer: HTMLWriter, text: EditedText)? {
        var changes: [Change] = []
        var used: Set<Int> = []
        var index = 0
        while index < text.paragraphs.count {
            guard let grid = TableGrid(text.paragraphs, at: index) else {
                index += 1
                continue
            }
            index = grid.range.upperBound
            // Most of its cells come from there.
            var votes: [Int: Int] = [:]
            for origin in grid.range.compactMap({ text.paragraphs[$0].origin }) where shown.indices.contains(origin) {
                if let table = shown[origin].cell?.table { votes[table, default: 0] += 1 }
            }
            guard let table = votes.filter({ !used.contains($0.key) }).max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) })?.key,
                let source = source(table)
            else { continue }
            used.insert(table)
            let change = compare(grid, source)
            if change.isNeeded { changes.append(change) }
        }
        guard !changes.isEmpty else { return nil }

        // The paragraphs of the new page
        var paragraphs: [Paragraph] = []
        var places: [Int: Int] = [:]
        var fresh: [[Int]: Int] = [:]
        var patches: [Patch] = []
        var place = 0
        while place < shown.count {
            if let table = shown[place].cell?.table, let change = changes.first(where: { $0.source.table == table }) {
                guard let html = html(change) else { return nil }
                let node = page.nodes[change.source.node]
                patches.append(
                    Patch(range: node.open.lowerBound..<max(node.close.upperBound, node.open.upperBound), text: Array(html.utf8))
                )
                for (entry, old) in zip(change.grid.entries, change.cells) {
                    guard let old, let known = change.source.cells[old] else {
                        fresh[[change.grid.table, entry.cell.row, entry.cell.column]] = paragraphs.count
                        var paragraph = Paragraph()
                        paragraph.cell = entry.cell
                        paragraph.cell?.table = table
                        paragraphs.append(paragraph)
                        continue
                    }
                    for index in known.paragraphs {
                        places[index] = paragraphs.count
                        var paragraph = shown[index]
                        var cell = entry.cell
                        (cell.table, cell.fill) = (table, paragraph.cell?.fill)
                        paragraph.cell = cell
                        paragraphs.append(paragraph)
                    }
                }
                while place < shown.count, shown[place].cell?.table == table { place += 1 }
            } else {
                places[place] = paragraphs.count
                paragraphs.append(shown[place])
                place += 1
            }
        }
        guard let html = page.applying(patches), let writer = HTMLWriter(html, shown: FormattedText(paragraphs, embedded: embedded)),
            writer.hasCells
        else { return nil }
        // New empty cells take their alignment from the page.
        var result = text
        var last: [Int]?
        for index in result.paragraphs.indices {
            let cell = result.paragraphs[index].content.cell
            let own = cell.map { [$0.table, $0.row, $0.column] }
            defer { last = own }
            if let own, own != last, let new = fresh[own] {
                result.paragraphs[index].origin = new
                continue
            }
            if let origin = result.paragraphs[index].origin { result.paragraphs[index].origin = places[origin] }
        }
        return (writer, result)
    }

    /// Whether the cells of the page are the ones that are shown
    private var hasCells: Bool {
        shown.indices.allSatisfy { index in
            guard let cell = shown[index].cell, let other = page.paragraphs[first + index].cell else { return true }
            return Change.isSame(cell, other) && (cell.fill == nil) == (other.fill == nil)
        }
    }

    // MARK: What the page has

    private func source(_ table: Int) -> Source? {
        let own = shown.indices.filter { shown[$0].cell?.table == table }
        guard let index = own.first,
            let node = page.chain(page.paragraphs[first + index].origin.block, upTo: -1).last(where: { page.nodes[$0].name == "table" })
        else { return nil }
        var result = Source(table: table, node: node)
        for tag in page.nodes.indices
        where page.nodes[tag].name == "tr" && page.nodes[tag].open.lowerBound > page.nodes[node].open.lowerBound {
            let parent = page.nodes[tag].parent
            guard
                parent == node
                    || parent >= 0 && page.nodes[parent].parent == node && ["thead", "tbody", "tfoot"].contains(page.nodes[parent].name)
            else { continue }
            if page.nodes[tag].isHidden {
                result.hidden[result.rows.count - 1, default: []].append(tag)
                continue
            }
            result.rows.append(tag)
            result.groups.append(parent)
        }
        for index in own {
            guard let cell = page.paragraphs[first + index].cell,
                let tag = page.chain(page.paragraphs[first + index].origin.block, upTo: node).last(where: {
                    ["td", "th"].contains(page.nodes[$0].name)
                }),
                result.rows.indices.contains(cell.row), page.nodes[tag].parent == result.rows[cell.row]
            else { return nil }
            let place = [cell.row, cell.column]
            if result.cells[place] == nil {
                result.cells[place] = (cell, [index], tag)
            } else {
                result.cells[place]?.paragraphs.append(index)
            }
            result.columns = max(result.columns, cell.column + cell.columns)
        }
        // Rows without a cell of their own at the end are not a part of what is shown.
        guard result.cells.values.allSatisfy({ $0.cell.rowRange.upperBound <= result.rows.count }) else { return nil }
        return result
    }

    private func compare(_ grid: TableGrid, _ source: Source) -> Change {
        var cells: [[Int]?] = []
        var used: Set<[Int]> = []
        var rowVotes: [[Int]: Int] = [:]
        var columnVotes: [[Int]: Int] = [:]
        for entry in grid.entries {
            var own: [Int]?
            for origin in entry.paragraphs.compactMap(\.origin) where own == nil && shown.indices.contains(origin) {
                guard let cell = shown[origin].cell, cell.table == source.table, used.insert([cell.row, cell.column]).inserted else {
                    continue
                }
                own = [cell.row, cell.column]
                // A merged cell also stays when its first row is deleted.
                rowVotes[[entry.cell.row, cell.row], default: 0] += cell.rows == 1 ? 100 : 1
                columnVotes[[entry.cell.column, cell.column], default: 0] += cell.columns == 1 ? 100 : 1
            }
            cells.append(own)
        }
        func assign(_ votes: [[Int]: Int], _ count: Int) -> [Int?] {
            var result = [Int?](repeating: nil, count: count)
            var taken: Set<Int> = []
            for (pair, _) in votes.sorted(by: { ($1.value, $0.key[0], $0.key[1]) < ($0.value, $1.key[0], $1.key[1]) })
            where result[pair[0]] == nil && taken.insert(pair[1]).inserted { result[pair[0]] = pair[1] }
            return result
        }
        let rows = assign(rowVotes, grid.rows)
        let columns = assign(columnVotes, grid.columns)
        // Everything in this cell was typed anew, but it is still the same cell.
        for (index, entry) in grid.entries.enumerated() where cells[index] == nil {
            guard let row = rows[entry.cell.row], let column = columns[entry.cell.column], source.cells[[row, column]] != nil,
                used.insert([row, column]).inserted
            else { continue }
            cells[index] = [row, column]
        }
        return Change(grid: grid, source: source, cells: cells, rows: rows, columns: columns)
    }

    // MARK: The new table

    private func html(_ change: Change) -> String? {
        let source = change.source
        let table = page.nodes[source.node]
        guard let firstRow = source.rows.first, let lastRow = source.rows.last else { return nil }
        let start = source.groups[0] == source.node ? page.nodes[firstRow].open.lowerBound : page.nodes[source.groups[0]].open.lowerBound
        let endNode =
            source.groups[source.groups.count - 1] == source.node ? page.nodes[lastRow] : page.nodes[source.groups[source.groups.count - 1]]
        let end = max(endNode.close.upperBound, page.nodes[lastRow].close.upperBound, page.nodes[lastRow].open.upperBound)
        guard start >= table.open.upperBound else { return nil }
        // The spaces come again with the first row or part.
        var result = columns(page.text(table.open.lowerBound..<start - space(before: start).utf8.count), change)

        var parts: [Int] = []
        for group in source.groups where !parts.contains(group) { parts.append(group) }
        func isHead(_ group: Int?) -> Bool { group.map { page.nodes[$0].name == "thead" } ?? false }
        var current = -1
        var isOwnBody = false
        var isOpen = false
        func close() -> String {
            defer { (isOpen, isOwnBody) = (false, false) }
            if isOwnBody { return "</tbody>" }
            return isOpen && parts[current] != source.node ? "</\(page.nodes[parts[current]].name)>" : ""
        }
        let hiddenRows = source.hidden.isEmpty ? [:] : change.hidden
        // Those before the first row and after the last one stand in the rest of the table.
        func hidden(after row: Int) -> String {
            (hiddenRows[row] ?? []).map { page.nodes[$0] }.filter { start <= $0.open.lowerBound && $0.open.lowerBound < end }.map { row in
                let open = page.text(row.open)
                let isInHiddenPart = row.parent >= 0 && page.nodes[row.parent].isHidden
                return (isInHiddenPart ? HTMLPage.tag(open, css: [(["display"], "none")]) : open)
                    + page.text(row.open.upperBound..<max(row.close.lowerBound, row.open.upperBound)) + "</tr>"
            }.joined()
        }
        /// A tall cell also counts the rows inside of it that are not shown.
        func inside(_ rows: Range<Int>, _ hidden: [Int: [Int]], _ place: (Int) -> Int?) -> Int {
            hidden.isEmpty ? 0 : rows.dropLast().reduce(0) { $0 + (place($1).flatMap { hidden[$0]?.count } ?? 0) }
        }
        let heights = change.grid.entries.map { $0.cell.rows + inside($0.cell.rowRange, hiddenRows) { change.rows[$0] } }
        let oldHeights = source.cells.mapValues { $0.cell.rows + inside($0.cell.rowRange, source.hidden) { $0 } }
        let byRow = Dictionary(grouping: change.grid.entries.indices, by: { change.grid.entries[$0].cell.row })
        for row in 0..<change.grid.rows {
            let entries = byRow[row] ?? []
            let isHeader = !entries.isEmpty && entries.allSatisfy { change.grid.entries[$0].cell.isHeader }
            // Every row stays in its part of the table, the head only has headers.
            var wanted = max(change.rows[row].flatMap { parts.firstIndex(of: source.groups[$0]) } ?? current, current, 0)
            if change.rows[row] == nil, current < 0, let next = change.rows[row...].lazy.compactMap(\.self).first {
                wanted = parts.firstIndex(of: source.groups[next]) ?? 0
            }
            if !isHeader || change.rows[row] == nil && row > 0 { while wanted < parts.count, isHead(parts[wanted]) { wanted += 1 } }
            if wanted >= parts.count {
                if !isOwnBody {
                    result += close() + "<tbody>"
                    (isOwnBody, current) = (true, parts.count)
                }
            } else if wanted != current || !isOpen {
                result += close()
                (current, isOpen) = (wanted, true)
                if parts[wanted] != source.node {
                    result += space(before: page.nodes[parts[wanted]].open.lowerBound) + page.text(page.nodes[parts[wanted]].open)
                }
            }
            if row == 0 { result += hidden(after: -1) }
            result += self.row(row, entries, change, heights, oldHeights, isInHead: !isOwnBody && isHead(parts[wanted]))
            if let old = change.rows[row] { result += hidden(after: old) }
        }
        return result + close() + (end < table.close.lowerBound ? page.text(end..<table.close.lowerBound) : "") + "</\(table.name)>"
    }

    /// The spaces of the source in front of a tag
    private func space(before place: Int) -> String {
        var start = place
        while start > 0, page.bytes[start - 1] <= 32 { start -= 1 }
        return page.text(start..<place)
    }

    private func row(_ row: Int, _ entries: [Int], _ change: Change, _ heights: [Int], _ oldHeights: [[Int]: Int], isInHead: Bool) -> String
    {
        let source = change.source
        let old = change.rows[row]
        let tag = old.map { page.nodes[source.rows[$0]] }
        let own = old.map { old in source.cells.values.filter { $0.cell.row == old }.sorted { $0.cell.column < $1.cell.column } } ?? []
        func name(_ entry: TableGrid.Entry, _ old: String?) -> String { entry.cell.isHeader ? (isInHead ? old ?? "th" : "th") : "td" }
        if let tag, own.count == entries.count,
            zip(own, entries).allSatisfy({ old, index in
                let entry = change.grid.entries[index]
                return change.cells[index] == [old.cell.row, old.cell.column]
                    && oldHeights[[old.cell.row, old.cell.column]] == heights[index] && old.cell.columns == entry.cell.columns
                    && page.nodes[old.node].name == name(entry, page.nodes[old.node].name)
            })
        {
            return space(before: tag.open.lowerBound) + page.text(tag.open.lowerBound..<max(tag.close.lowerBound, tag.open.upperBound))
                + "</tr>"
        }
        let model = model(of: row, change)
        var result = ""
        if let tag {
            result = space(before: tag.open.lowerBound) + page.text(tag.open)
        } else if let like = model.flatMap({ change.rows[$0] }) {
            result =
                space(before: page.nodes[source.rows[like]].open.lowerBound) + Self.clean(page.text(page.nodes[source.rows[like]].open))
        } else {
            result = "<tr>"
        }
        for index in entries {
            let entry = change.grid.entries[index]
            if let place = change.cells[index], let known = source.cells[place] {
                let node = page.nodes[known.node]
                var open = page.text(node.open)
                if oldHeights[place] != heights[index] {
                    open = HTMLPage.tag(open, "rowspan", heights[index] > 1 ? String(heights[index]) : nil)
                }
                if known.cell.columns != entry.cell.columns {
                    open = HTMLPage.tag(open, "colspan", entry.cell.columns > 1 ? String(entry.cell.columns) : nil)
                }
                let own = name(entry, node.name)
                if own != node.name { open = "<" + own + open.dropFirst(1 + node.name.count) }
                result +=
                    space(before: node.open.lowerBound) + open
                    + page.text(node.open.upperBound..<max(node.close.lowerBound, node.open.upperBound)) + "</\(own)>"
            } else {
                result += fresh(entry, heights[index], likeRow: change.rows[row] == nil ? model : row, change, name: name(entry, nil))
            }
        }
        return result + (tag.map { space(before: $0.close.lowerBound) } ?? "") + "</tr>"
    }

    /// The row next to a new one that shows how it looks
    private func model(of row: Int, _ change: Change) -> Int? {
        func isUsual(_ row: Int) -> Bool { change.grid.entries.contains { $0.cell.row == row && !$0.cell.isHeader } }
        let known = change.rows.indices.filter { change.rows[$0] != nil }.sorted { (abs($0 - row), $0) < (abs($1 - row), $1) }
        return known.first(where: isUsual) ?? known.first
    }

    /// An empty cell with the tags of the one next to it
    private func fresh(_ entry: TableGrid.Entry, _ height: Int, likeRow row: Int?, _ change: Change, name: String) -> String {
        let empty =
            "<\(name)" + (height > 1 ? " rowspan=\"\(height)\"" : "") + (entry.cell.columns > 1 ? " colspan=\"\(entry.cell.columns)\"" : "")
            + ">"
        // The nearest known cell of that row
        let near = change.grid.entries.indices.filter { index in
            change.cells[index] != nil && row.map { change.grid.entries[index].cell.rowRange.contains($0) } == true
        }
        .min { abs(change.grid.entries[$0].cell.column - entry.cell.column) < abs(change.grid.entries[$1].cell.column - entry.cell.column) }
        guard let near, let known = change.cells[near].flatMap({ change.source.cells[$0] }), let index = known.paragraphs.first else {
            return empty + "</\(name)>"
        }
        let node = page.nodes[known.node]
        var open = HTMLPage.tag(
            HTMLPage.tag(Self.clean(page.text(node.open)), "rowspan", height > 1 ? String(height) : nil),
            "colspan",
            entry.cell.columns > 1 ? String(entry.cell.columns) : nil
        )
        if entry.cell.fill == nil {
            open = HTMLPage.tag(HTMLPage.tag(open, "bgcolor", nil), "data-highlight-colour", nil)
            if open.range(of: "background", options: .caseInsensitive) != nil || open.contains("mso-") {
                open = HTMLPage.tag(open, css: [(["background-color", "background", "mso-shading", "mso-pattern"], nil)])
            }
        }
        open = "<" + name + open.dropFirst(1 + node.name.count)
        // Its paragraph gives the font to what will be typed.
        let paragraph = page.paragraphs[first + index]
        let inner = page.origins[first + index].first?.node ?? paragraph.origin.inner
        let chain = page.chain(inner, upTo: known.node)
        guard shown[index].kind == .body, paragraph.marker == nil, paragraph.level == 0, paragraph.quote == 0, paragraph.box == nil,
            chain.allSatisfy({ !page.nodes[$0].isBlock || ["p", "div"].contains(page.nodes[$0].name) })
        else { return open + "</\(name)>" }
        let blocks = chain.drop { !page.nodes[$0].isBlock }
        let isPlain = page.nodes[inner].style == FormattedText.Style()
        let tags = isPlain ? chain : Array(blocks)
        guard !tags.isEmpty else { return open + "</\(name)>" }
        return open + Self.clean(page.opens(tags)) + "<br>" + page.closes(tags) + "</\(name)>"
    }

    /// These name one place of the page.
    private static func clean(_ tags: String) -> String {
        HTMLPage.tags(in: tags) { tag, _ in
            ["id", "data-local-id", "local-id", "ac:local-id", "data-uuid", "data-cell-id"].reduce(tag) {
                $0.contains($1) ? HTMLPage.tag($0, $1, nil) : $0
            }
        }
    }

    // MARK: Widths

    /// The widths of columns stand before the rows, one tag for several columns or one for each.
    private func columns(_ head: String, _ change: Change) -> String {
        guard change.columns != (0..<change.source.columns).map(Optional.some) else { return head }
        let found = head.matches(of: /(?i)<col(?:\s(?:"[^"]*"|'[^']*'|[^"'>])*)?\/?>(?:\s*<\/col>)?/)
        guard let first = found.first, let last = found.last else { return head }
        var old: [String] = []
        for match in found {
            let tag = String(match.0)
            let count = tag.firstMatch(of: /(?i)\sspan\s*=\s*["']?(\d+)/).flatMap { Int($0.1) } ?? 1
            for _ in 0..<min(max(count, 1), 100) { old.append(HTMLPage.tag(tag, "span", nil)) }
        }
        var new: [String] = []
        for (index, column) in change.columns.enumerated() {
            let known =
                column
                ?? change.columns.enumerated().filter { $0.element != nil }.min { abs($0.offset - index) < abs($1.offset - index) }?.element
            if let known, old.indices.contains(known) { new.append(old[known]) }
        }
        return head[..<first.range.lowerBound] + new.joined() + head[last.range.upperBound...]
    }
}
