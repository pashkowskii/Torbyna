import AppKit
import Testing
import TorbynaCore

@testable import Torbyna

/// Rows, columns, handles and keys of a table in the real view. All texts are made up.
@MainActor
@Suite(.serialized)
struct TableViewTests {
    private typealias Field = FormattedEditorTests.Field
    private static let garden =
        "<p>Beds</p><table><tr><th>Bed</th><th>Plant</th><th>Rows</th></tr><tr><td>North</td><td><b>Tulips</b></td><td>4</td></tr><tr><td>South</td><td>Daisies</td><td>6</td></tr></table><p>After it</p>"

    private func field(_ html: String = garden, width: CGFloat = 374) throws -> Field {
        try Field(FormattedEditorTests.read(html), size: NSSize(width: width, height: 400))
    }
    private func selected(_ field: Field) -> String { (field.view.string as NSString).substring(with: field.view.selectedRange()) }
    private func column(_ field: Field) -> [Int] {
        field.view.edited.paragraphs[field.view.textSelection.start.paragraph].content.cell.map { [$0.row, $0.column] } ?? []
    }
    private func subview<View: NSView>(_ field: Field, where isRight: (View) -> Bool = { _ in true }) -> View? {
        field.view.subviews.compactMap { $0 as? View }.first(where: isRight)
    }

    @Test func tabGoesThroughTheCellsAndAddsARow() throws {
        let field = try field()
        field.put(after: "Nor")
        field.press(#selector(NSResponder.insertTab))
        #expect(selected(field) == "Tulips")
        field.press(#selector(NSResponder.insertBacktab))
        #expect(selected(field) == "North")
        field.put(after: "6")
        field.press(#selector(NSResponder.insertTab))
        #expect(
            field.lines == ["Beds", "Bed", "Plant", "Rows", "North", "Tulips", "4", "South", "Daisies", "6", "", "", "", "After it"]
                && column(field) == [3, 0]
        )
        #expect(FormattedEditorTests.check(field, "a new row"))
        field.type("West")
        #expect(field.lines[10] == "West")
        field.view.undoManager?.undo()
        field.view.undoManager?.undo()
        #expect(field.view.edited.isSame(as: field.original) && FormattedEditorTests.check(field, "undo"))
    }

    @Test func arrowsStayInTheColumn() throws {
        let field = try field()
        field.put(after: "Tul")
        field.press(#selector(NSResponder.moveDown))
        #expect(column(field) == [2, 1])
        field.press(#selector(NSResponder.moveDown))
        #expect(column(field) == [] && field.view.textSelection.start.paragraph == 10)
        field.put(after: "Tul")
        field.press(#selector(NSResponder.moveUp))
        #expect(column(field) == [0, 1])
        field.press(#selector(NSResponder.moveUp))
        #expect(field.view.textSelection.start.paragraph == 0)
        // Inside of a cell with several lines they go from line to line.
        field.put(after: "Tulips")
        field.press(#selector(NSResponder.insertLineBreak))
        field.type("red")
        field.press(#selector(NSResponder.moveUp))
        #expect(column(field) == [1, 1] && field.view.textSelection.start.paragraph == 5)
        field.press(#selector(NSResponder.moveDown))
        #expect(column(field) == [1, 1] && field.view.textSelection.start.paragraph == 6)
    }

    /// A text can be a table and nothing else.
    @Test func thereIsAWayOutOfATable() throws {
        let field = try field("<table><tr><td>a</td><td>b</td></tr></table>")
        field.put(after: "b")
        field.press(#selector(NSResponder.moveUp))
        #expect(field.lines == ["", "a", "b"] && field.view.selectedRange().location == 0)
        field.type("before")
        field.put(after: "b")
        field.view.setSelectedRange(
            NSRange(location: (field.view.string as NSString).range(of: "b\n", options: .backwards).location, length: 0)
        )
        field.press(#selector(NSResponder.moveDown))
        field.type("after")
        #expect(field.lines == ["before", "a", "b", "after"] && FormattedEditorTests.check(field, "around"))
    }

    @Test func aNewTable() throws {
        let field = try field("<p>one <b>two</b></p>")
        field.put(after: "two")
        field.step { field.view.perform(.insertTable) }
        #expect(field.lines == ["one two"] + Array(repeating: "", count: 10) && column(field) == [0, 0])
        #expect(field.view.styleState.table?.hasHeaderRow == true && FormattedEditorTests.check(field, "new"))
        // Its columns are there at once.
        let widths = field.view.edited.paragraphs[1...3].indices.compactMap {
            field.view.textStorage?.attribute(.paragraphStyle, at: field.view.letters(of: $0..<$0 + 1).location, effectiveRange: nil)
                as? NSParagraphStyle
        }.compactMap { $0.textBlocks.first?.contentWidth }
        #expect(widths.count == 3 && widths.allSatisfy { $0 > 60 })
        field.type("Bed")
        #expect(field.lines[1] == "Bed")
        // A table does not stand in a cell.
        field.step { field.view.perform(.insertTable) }
        #expect(field.lines.count == 11)
        field.step { field.view.perform(.table(.deleteTable)) }
        #expect(field.lines == ["one two", ""] && FormattedEditorTests.check(field, "deleted"))
    }

    @Test func handlesFollowTheCell() throws {
        let field = try field()
        let view = field.view
        field.put(after: "Tul")
        let place = try #require(view.activeCell)
        let row = try #require(subview(field) { (handle: TableHandle) in handle.isRow })
        let column = try #require(subview(field) { (handle: TableHandle) in !handle.isRow })
        #expect(place.cell.row == 1 && place.cell.column == 1 && !row.isHidden && !column.isHidden)
        #expect(
            abs(row.frame.midX - place.table.x) < 1 && abs(row.frame.midY - place.frame.midY) < 1
                && abs(column.frame.midX - place.frame.midX) < 1 && abs(column.frame.midY - place.table.y) < 1
        )
        #expect(row.accessibilityLabel() == "Row, menu" && column.accessibilityLabel() == "Column, menu")
        // The row is chosen, moved and deleted.
        row.onChoose()
        #expect(view.chosenLine == .init(table: place.cell.table, isRow: true, index: 1) && view.chosenCells.count == 3 && row.isChosen)
        field.step { view.perform(.moveDown) }
        #expect(field.lines[4...6] == ["South", "Daisies", "6"] && view.chosenLine?.index == 2)
        field.step { view.perform(.mark(.bold)) }
        #expect(view.edited.paragraphs[7...9].allSatisfy { $0.content.runs.allSatisfy(\.style.isBold) } && view.chosenLine?.index == 2)
        field.press(#selector(NSResponder.deleteBackward))
        #expect(field.lines == ["Beds", "Bed", "Plant", "Rows", "South", "Daisies", "6", "After it"] && view.chosenLine == nil)
        // The same with a column, and an arrow lets it go.
        column.onChoose()
        #expect(view.chosenLine?.isRow == false && view.chosenCells.count == 2)
        field.press(#selector(NSResponder.moveRight))
        #expect(view.chosenLine == nil && !column.isChosen)
        field.view.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(row.isHidden && column.isHidden && view.activeCell == nil)
        while view.undoManager?.canUndo == true { view.undoManager?.undo() }
        #expect(view.edited.isSame(as: field.original) && FormattedEditorTests.check(field, "undo"))
    }

    @Test func everyKeyThatDeletesTakesTheChosenLine() throws {
        for key in [
            #selector(NSResponder.deleteBackward), #selector(NSResponder.deleteWordBackward),
            #selector(NSResponder.deleteToBeginningOfLine), #selector(NSResponder.deleteForward), #selector(NSResponder.deleteWordForward)
        ] {
            let field = try field()
            let view = field.view
            field.put(after: "Tul")
            view.choose(.init(table: try #require(view.activeCell?.cell.table), isRow: true, index: 1))
            field.press(key)
            #expect(field.lines == ["Beds", "Bed", "Plant", "Rows", "South", "Daisies", "6", "After it"], "\(key)")
        }
    }

    @Test func aChosenLineIsCopiedAndCut() throws {
        let field = try field()
        let view = field.view
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        view.pasteboard = pasteboard
        field.put(after: "Tul")
        let table = try #require(view.activeCell?.cell.table)
        view.choose(.init(table: table, isRow: true, index: 1))
        view.copy(nil)
        #expect(
            pasteboard.string(forType: .string) == "North\tTulips\t4" && pasteboard.string(forType: .html)?.contains("<table") == true
                && field.lines.count == 11
        )
        view.choose(.init(table: table, isRow: false, index: 1))
        field.step { view.cut(nil) }
        #expect(
            pasteboard.string(forType: .string) == "Plant\nTulips\nDaisies"
                && field.lines == ["Beds", "Bed", "Rows", "North", "4", "South", "6", "After it"]
        )
    }

    @Test func aWideTableHasAShadow() throws {
        let row = "<tr>" + (1...12).map { "<td>Bed\($0) flowers</td>" }.joined() + "</tr>"
        let field = try field("<p>A text that is long enough to wrap in a narrow preview</p><table>\(row)\(row)</table><p>end</p>")
        let view = field.view
        let scroll = try #require(view.enclosingScrollView)
        view.layoutSubtreeIfNeeded()
        field.put(after: "Bed2")
        #expect(view.isHorizontallyResizable && view.edgeShadow.edges == (false, true))
        scroll.contentView.scroll(to: NSPoint(x: 200, y: 0))
        #expect(view.edgeShadow.edges == (true, true))
        let handle = try #require(subview(field) { (handle: TableHandle) in handle.isRow })
        #expect(abs(handle.frame.midX - 208) < 1)
        scroll.contentView.scroll(to: NSPoint(x: view.frame.width - scroll.contentSize.width, y: 0))
        #expect(view.edgeShadow.edges == (true, false))
        // When it becomes narrow again, the text around it goes on as in a usual one.
        for _ in 1...10 { field.step { view.perform(.table(.deleteColumn)) } }
        #expect(!view.isHorizontallyResizable && view.edgeShadow.isHidden && FormattedEditorTests.check(field, "narrow"))
        while view.undoManager?.canUndo == true { view.undoManager?.undo() }
        #expect(view.isHorizontallyResizable && FormattedEditorTests.check(field, "wide again"))
    }

    /// The menu is the same everywhere, only a handle has the lines of its own line.
    @Test func menusOfATable() throws {
        let field = try field()
        field.put(after: "Tul")
        let table = try #require(field.view.styleState.table)
        let l10n = L10n(.english)
        func titles(_ isRow: Bool?) -> [String] {
            let menu = ActionMenu()
            menu.addTable(table, isRow: isRow, l10n) { _ in }
            return menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
        }
        #expect(
            titles(nil) == [
                "Row Above", "Row Below", "Column on the Left", "Column on the Right", "-", "Move Up", "Move Down", "Move Left",
                "Move Right", "Header Row", "-", "Sort Ascending", "Sort Descending", "-", "Delete Row", "Delete Column", "Delete Table"
            ]
        )
        #expect(titles(true) == ["Row Above", "Row Below", "-", "Move Up", "Move Down", "Header Row", "-", "Delete Row"])
        #expect(
            titles(false) == [
                "Column on the Left", "Column on the Right", "-", "Move Left", "Move Right", "-", "Sort Ascending", "Sort Descending", "-",
                "Delete Column"
            ]
        )
        // The header stays the first row.
        #expect(!table.possible.contains(.rowUp) && table.possible.contains(.rowDown))
    }

    @Test func aThousandCellsAreFast() throws {
        let rows = (1...100).map { row in "<tr>" + (1...10).map { "<td>cell \(row) \($0)</td>" }.joined() + "</tr>" }.joined()
        let field = try field("<table>\(rows)</table>", width: 700)
        let view = field.view
        field.put(after: "cell 50 5")
        let clock = ContinuousClock()
        var times: [String: Duration] = [:]
        times["type"] = clock.measure { field.type("x") }
        times["down"] = clock.measure { field.press(#selector(NSResponder.moveDown)) }
        times["move"] = clock.measure { field.step { view.perform(.table(.rowDown)) } }
        times["delete"] = clock.measure { field.step { view.perform(.table(.deleteRow)) } }
        times["column"] = clock.measure { field.step { view.perform(.table(.moveLeft)) } }
        times["undo"] = clock.measure { view.undoManager?.undo() }
        #expect(times.values.allSatisfy { $0 < allowed(.seconds(1)) }, "\(times)")
        print("TABLE TIMES", times)
    }
}
