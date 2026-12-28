import Foundation
import Testing

@testable import TorbynaCore

/// Made-up tables in the manner of real apps
enum SampleTable: String, CaseIterable, CustomTestStringConvertible {
    case jira, confluence, gdocs, word, excel, github, merged, hidden, bare

    var testDescription: String { rawValue }

    var html: String {
        func row(_ cells: [String], _ open: String, _ close: String, tr: String = "<tr>") -> String {
            tr + cells.map { open + $0 + close }.joined() + "</tr>"
        }
        let rows = [["Beds", "Rows", "Plant"], ["North", "4", "tulips"], ["South", "12", "daisies"], ["East", "3", "lavender"]]
        switch self {
        case .jira:
            return
                "<p data-renderer-start-pos=\"1\">Garden</p><div class=\"pm-table-container\"><table data-number-column=\"false\" data-table-width=\"760\"><colgroup><col style=\"width: 253px;\"><col style=\"width: 120px;\"><col style=\"width: 387px;\"></colgroup><tbody>"
                + row(
                    rows[0],
                    "<th rowspan=\"1\" colspan=\"1\" class=\"pm-header\" data-colwidth=\"100\"><p data-pos=\"9\"><strong>",
                    "</strong></p></th>"
                )
                + rows.dropFirst().map { row($0, "<td rowspan=\"1\" colspan=\"1\" class=\"pm-cell\"><p data-pos=\"9\">", "</p></td>") }
                .joined() + "</tbody></table></div><p>End</p>"
        case .confluence:
            return
                "<h2 id=\"plan\">Garden</h2><div class=\"table-wrap\"><table class=\"confluenceTable\" ac:local-id=\"a1\"><colgroup><col/><col/><col/></colgroup>\n<thead>\n"
                + row(rows[0], "<th class=\"confluenceTh\" id=\"h1\">", "</th>")
                + "\n</thead>\n<tbody>\n" + rows.dropFirst().map { row($0, "<td class=\"confluenceTd\">", "</td>") }.joined(separator: "\n")
                + "\n</tbody></table></div><p>End</p>"
        case .gdocs:
            return
                "<meta charset='utf-8'><b style=\"font-weight:normal;\" id=\"docs-internal-guid-1\"><p dir=\"ltr\" style=\"line-height:1.38;margin-top:0pt;margin-bottom:0pt;\"><span style=\"font-size:11pt;font-family:Arial,sans-serif;color:#000000;\">Garden</span></p><div dir=\"ltr\" align=\"left\"><table style=\"border:none;border-collapse:collapse;table-layout:fixed;width:468pt\"><colgroup><col width=\"208\"/><col width=\"100\"/><col width=\"316\"/></colgroup><tbody>"
                + rows.enumerated().map { index, cells in
                    "<tr style=\"height:21pt\">"
                        + cells.map {
                            "<td style=\"border-left:solid #000000 1pt;vertical-align:top;\(index == 0 ? "background-color:#cfe2f3;" : "")padding:5pt;\"><p dir=\"ltr\" style=\"line-height:1.2;margin-top:0pt;margin-bottom:0pt;\"><span style=\"font-size:11pt;font-family:Georgia,serif;color:#000000;\">\($0)</span></p></td>"
                        }.joined() + "</tr>"
                }.joined()
                + "</tbody></table></div><br /><p dir=\"ltr\" style=\"margin-bottom:0pt;\"><span style=\"font-size:11pt;font-family:Arial,sans-serif;\">End</span></p></b>"
        case .word:
            return
                "<html><head><style>p.MsoNormal {margin:0cm; font-size:12.0pt; font-family:\"Aptos\",sans-serif;}</style></head><body><!--StartFragment--><p class=MsoNormal>Garden<o:p></o:p></p><table class=MsoTableGrid border=1 cellspacing=0 style='border-collapse:collapse'>"
                + rows.map {
                    " <tr style='mso-yfti-irow:1'>"
                        + $0.map {
                            "  <td width=208 valign=top style='width:155.8pt;padding:0cm 5.4pt'><p class=MsoNormal><span lang=EN-US style='font-family:\"Cambria\",serif'>\($0)<o:p></o:p></span></p></td>"
                        }.joined(separator: "\n") + "</tr>"
                }.joined(separator: "\n") + "</table><p class=MsoNormal>End<o:p></o:p></p><!--EndFragment--></body></html>"
        case .excel:
            return
                "<html xmlns:x=\"urn:schemas-microsoft-com:office:excel\"><head><style>.xl65 {text-align:right; color:red;} td {font-size:12.0pt;}</style></head><body><table border=0 cellpadding=0 width=261 style='border-collapse:collapse;width:195pt'><!--StartFragment--> <col width=87 span=2 style='width:65pt'><col width=90 style='mso-width-source:userset'>"
                + rows.map { row in
                    " <tr height=21 style='height:16.0pt'>"
                        + row.enumerated().map {
                            "<td height=21 width=87\($0.offset == 1 ? " class=xl65 align=right" : "")>\($0.element)</td>"
                        }.joined(separator: "\n  ") + " </tr>"
                }.joined(separator: "\n") + "<!--EndFragment--></table></body></html>"
        case .github:
            return
                "<p dir=\"auto\">Garden</p><markdown-accessiblity-table><table role=\"table\"><thead><tr><th>Beds</th><th align=\"right\">Rows</th><th>Plant</th></tr></thead><tbody>"
                + rows.dropFirst().map {
                    "<tr><td>\($0[0])</td><td align=\"right\">\($0[1])</td><td><code class=\"notranslate\">\($0[2])</code></td></tr>"
                }.joined() + "</tbody></table></markdown-accessiblity-table><p>End</p>"
        case .merged:
            return
                "<table><tr><td>a</td><td colspan=\"2\">b</td><td>c</td></tr><tr><td rowspan=\"2\">d</td><td>e</td><td>f</td><td>g</td></tr><tr><td>h</td><td colspan=\"2\">i</td></tr><tr><td>j</td><td>k</td><td>l</td><td>m</td></tr></table><p>End</p>"
        case .hidden:
            return
                "<table><col width=87><col width=90><tr class=out style='display:none'><td>out</td><td>out</td></tr><tr><td>Beds</td><td>Rows</td></tr><tr class=in style='display:none'><td>in</td></tr>\n<tr><td>North</td><td rowspan=3>4</td></tr><tr class=in style='display:none'><td>in</td></tr><tr><td>South</td></tr><tr><td>East</td><td>3</td></tr>"
                + "<![if supportMisalignedColumns]><tr class=end height=0 style='display:none'><td width=87></td><td width=90></td></tr><![endif]></table><p>End</p>"
        case .bare: return "Garden<br>words<table><tr><td>a<td><b>b</b><tr><td>c<td>d</table>End"
        }
    }

    func open() throws -> (EditedText, NumberedLists, HTMLWriter) {
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        return (EditedText(text), NumberedLists(text), try #require(HTMLWriter(html, shown: text)))
    }
}

struct TableEditingTests {
    /// `Beds*|Rows|2x1:a` : a star is a header, the numbers are rows and columns of a merged cell
    static func table(_ text: EditedText, _ number: Int = 0) -> [String] {
        guard let first = text.paragraphs.firstIndex(where: { $0.content.cell?.table == number }),
            let grid = TableGrid(text.paragraphs, at: first)
        else { return [] }
        return (0..<grid.rows).map { row in
            grid.entries.filter { $0.cell.row == row }.map { entry in
                (entry.cell.rows > 1 || entry.cell.columns > 1 ? "\(entry.cell.rows)x\(entry.cell.columns):" : "")
                    + entry.paragraphs.map { $0.content.runs.map(\.text).joined() }.joined(separator: "/")
                    + (entry.cell.isHeader ? "*" : "")
            }.joined(separator: "|")
        }
    }

    private func place(_ text: EditedText, _ row: Int, _ column: Int, _ letter: Int = 0) throws -> TextPlace {
        TextPlace(try #require(text.paragraphs.firstIndex { $0.content.cell?.covers(row, column) == true }), letter)
    }

    private func after(_ sample: SampleTable, _ action: TableAction, _ row: Int, _ column: Int) throws -> [String] {
        var (text, lists, writer) = try sample.open()
        if let edit = text.applying(action, at: try place(text, row, column)) {
            _ = text.apply(edit, lists)
            check(text, writer, "\(sample) \(action) \(row).\(column)")
        }
        return Self.table(text)
    }

    /// Every place of the table belongs to exactly one cell, and the page is read back as the edited text.
    @discardableResult private func check(_ text: EditedText, _ writer: HTMLWriter, _ state: String, holes: Int = 0) -> HTMLWriter.Result {
        let comment = Comment(rawValue: state)
        for start in text.paragraphs.indices
        where text.paragraphs[start].content.cell != nil
            && (start == 0 || text.paragraphs[start - 1].content.cell?.table != text.paragraphs[start].content.cell?.table)
        {
            let grid = TableGrid(text.paragraphs, at: start)!
            var taken: [[Int]: Int] = [:]
            for cell in grid.entries.map(\.cell) {
                for row in cell.rowRange { for column in cell.columnRange { taken[[row, column], default: 0] += 1 } }
            }
            #expect(taken.values.allSatisfy { $0 == 1 }, comment)
            #expect(grid.rows * grid.columns - taken.count <= holes, comment)
            #expect(
                zip(grid.entries, grid.entries.dropFirst()).allSatisfy { ($0.cell.row, $0.cell.column) < ($1.cell.row, $1.cell.column) },
                comment
            )
        }
        let result = writer.write(text)
        func words(_ paragraphs: [FormattedText.Paragraph]) -> [String] {
            paragraphs.filter { $0.cell != nil || !$0.isEmpty }.map { paragraph in
                (paragraph.cell.map {
                    "\($0.row).\($0.column) \($0.rows)x\($0.columns)\($0.isHeader ? "*" : "")\($0.fill == nil ? "" : "c") "
                } ?? "") + "\(paragraph.alignment)\(paragraph.kind == .code)"
                    + paragraph.runs.map { ($0.style.isBold ? "b" : "") + $0.text }.joined()
            }
        }
        #expect((try? HTMLReader.paragraphs(result.html)).map(words) == words(text.paragraphs.map(\.content)), comment)
        return result
    }

    // MARK: Actions

    @Test func rowsAndColumns() throws {
        #expect(try after(.jira, .rowBelow, 0, 1) == ["Beds*|Rows*|Plant*", "||", "North|4|tulips", "South|12|daisies", "East|3|lavender"])
        #expect(try after(.jira, .rowAbove, 0, 1).count == 4)
        #expect(try after(.jira, .rowAbove, 2, 0)[2] == "||")
        #expect(try after(.jira, .rowBelow, 3, 0)[4] == "||")
        #expect(
            try after(.confluence, .columnRight, 1, 1) == [
                "Beds*|Rows*|*|Plant*", "North|4||tulips", "South|12||daisies", "East|3||lavender"
            ]
        )
        #expect(try after(.word, .columnLeft, 1, 0)[1] == "|North|4|tulips")
        #expect(try after(.word, .columnRight, 1, 2)[0] == "Beds|Rows|Plant|")
        #expect(try after(.github, .deleteRow, 0, 0) == ["North|4|tulips", "South|12|daisies", "East|3|lavender"])
        #expect(try after(.github, .deleteColumn, 2, 1) == ["Beds*|Plant*", "North|tulips", "South|daisies", "East|lavender"])
        #expect(try after(.gdocs, .deleteTable, 2, 1) == [])
    }

    @Test func moving() throws {
        #expect(try after(.jira, .rowUp, 3, 0) == ["Beds*|Rows*|Plant*", "North|4|tulips", "East|3|lavender", "South|12|daisies"])
        // Nothing goes over the header.
        #expect(try after(.jira, .rowUp, 1, 0)[1] == "North|4|tulips")
        #expect(try after(.jira, .rowDown, 0, 0)[0] == "Beds*|Rows*|Plant*")
        #expect(try after(.jira, .rowDown, 3, 0)[3] == "East|3|lavender")
        #expect(try after(.excel, .moveRight, 1, 0) == ["Rows|Beds|Plant", "4|North|tulips", "12|South|daisies", "3|East|lavender"])
        #expect(try after(.excel, .moveLeft, 1, 0)[0] == "Beds|Rows|Plant")
        // Nor through a merged cell.
        #expect(try after(.merged, .rowUp, 1, 1)[1] == "2x1:d|e|f|g")
        #expect(try after(.merged, .moveRight, 1, 1)[1] == "2x1:d|e|f|g")
    }

    @Test func headerRow() throws {
        #expect(try after(.gdocs, .headerRow, 2, 0)[0] == "Beds*|Rows*|Plant*")
        #expect(try after(.jira, .headerRow, 2, 0)[0] == "Beds|Rows|Plant")
        #expect(try after(.github, .headerRow, 2, 0)[0] == "Beds|Rows|Plant")
    }

    @Test func mergedCells() throws {
        #expect(try after(.merged, .rowAbove, 2, 1) == ["a|1x2:b|c", "3x1:d|e|f|g", "||", "h|1x2:i", "j|k|l|m"])
        #expect(try after(.merged, .columnRight, 1, 1) == ["a|1x3:b|c", "2x1:d|e||f|g", "h||1x2:i", "j|k||l|m"])
        // What stood in a merged cell stays, also when its first row or column goes.
        #expect(try after(.merged, .deleteRow, 1, 1) == ["a|1x2:b|c", "d|h|1x2:i", "j|k|l|m"])
        #expect(try after(.merged, .deleteColumn, 1, 1) == ["a|b|c", "2x1:d|f|g", "1x2:i", "j|l|m"])
        #expect(try after(.merged, .rowBelow, 1, 0)[3] == "|||")
    }

    /// A row that is not shown is never lost, also when the row before it is deleted.
    @Test func hiddenRows() throws {
        #expect(Self.table(try SampleTable.hidden.open().0) == ["Beds|Rows", "North|2x1:4", "South", "East|3"])
        for action in TableAction.all where action != .deleteTable {
            var (text, lists, writer) = try SampleTable.hidden.open()
            guard let edit = text.applying(action, at: try place(text, 1, 0)) else { continue }
            _ = text.apply(edit, lists)
            let html = check(text, writer, "\(action)", holes: 2).html
            #expect(["class=out", "class=in", "class=end"].map { html.components(separatedBy: $0).count - 1 } == [1, 2, 1], "\(action)")
        }
        // A part of the table that is not shown
        let page =
            "<table><tbody><tr><td>a</td><td>b</td></tr></tbody><tbody style='display:none'><tr><td>in</td></tr></tbody><tbody><tr><td>c</td><td>d</td></tr></tbody></table>"
        guard
            case .formatted(let shown) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(page.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        let lists = NumberedLists(shown)
        var text = EditedText(shown)
        _ = text.apply(try #require(text.applying(.rowBelow, at: try place(text, 1, 0))), lists)
        let result = check(text, try #require(HTMLWriter(page, shown: shown)), "part")
        #expect(!result.isWrittenAnew && result.html.contains("<td>in</td>"))
    }

    @Test func sorting() throws {
        #expect(
            try after(.jira, .sort(isRising: true), 1, 1) == ["Beds*|Rows*|Plant*", "East|3|lavender", "North|4|tulips", "South|12|daisies"]
        )
        #expect(try after(.jira, .sort(isRising: false), 2, 0).dropFirst().map { $0.prefix(5) } == ["South", "North", "East|"])
        #expect(try after(.merged, .sort(isRising: true), 0, 0)[0] == "a|1x2:b|c")
    }

    @Test func numbersAndDates() {
        #expect(
            SortKey.number("1 234,50 ₴") == 1_234.5 && SortKey.number("$1,234.50") == 1_234.5 && SortKey.number("-12%") == -12
                && SortKey.number("1,234") == 1_234 && SortKey.number("0,125") == 0.125 && SortKey.number("3.5") == 3.5
        )
        #expect(
            SortKey.number("1.234.567") == 1_234_567 && SortKey.number("12 kg") == 12 && SortKey.number("tulips") == nil
                && SortKey.number("4-5") == nil && SortKey.number("") == nil
        )
        #expect(
            SortKey.date("24.12.2026") == SortKey.date("2026-12-24") && SortKey.date("24/12/2026") == nil
                && SortKey.date("40.12.2026") == nil
        )
    }

    @Test func cursorGoesToTheNewCells() throws {
        let (text, lists, _) = try SampleTable.jira.open()
        func cursor(_ action: TableAction, _ row: Int, _ column: Int, _ letter: Int = 0) throws -> [Int]? {
            var text = text
            guard let edit = text.applying(action, at: try place(text, row, column, letter)) else { return nil }
            _ = text.apply(edit, lists)
            return text.paragraphs[edit.cursor.paragraph].content.cell.map { [$0.row, $0.column, edit.cursor.letter] }
        }
        #expect(try cursor(.rowBelow, 1, 2) == [2, 2, 0])
        #expect(try cursor(.columnLeft, 1, 2) == [1, 2, 0])
        #expect(try cursor(.rowUp, 3, 1, 1) == [2, 1, 1])
        #expect(try cursor(.sort(isRising: true), 3, 0, 2) == [1, 0, 2])
        #expect(try cursor(.deleteRow, 3, 1) == [2, 1, 0])
        #expect(try cursor(.deleteColumn, 3, 2) == [3, 1, 0])
    }

    @Test func tabGoesThroughTheCells() throws {
        let (text, _, _) = try SampleTable.jira.open()
        let first = try place(text, 0, 0).paragraph
        #expect(text.cell(after: first)?.start.paragraph == first + 1)
        #expect(text.cell(after: first, isBack: true) == nil)
        #expect(text.cell(after: first + 11) == nil)
        #expect(text.cell(under: first + 1)?.start.paragraph == first + 4)
        #expect(text.cell(under: first + 1, isAbove: true) == nil)
        #expect(text.cell(at: first + 3) == TextSelection(TextPlace(first + 3, 0), TextPlace(first + 3, 5)))
    }

    @Test func wholeRowsAndColumns() throws {
        let (text, lists, _) = try SampleTable.jira.open()
        #expect(Self.table(try #require(text.part(.init(table: 0, isRow: true, index: 1)))) == ["North|4|tulips"])
        #expect(Self.table(try #require(text.part(.init(table: 0, isRow: false, index: 1)))) == ["Rows*", "4", "12", "3"])
        var other = text
        _ = other.apply(try #require(other.applying(.mark(.italic), to: .init(table: 0, isRow: false, index: 2), lists)), lists)
        #expect(
            other.paragraphs.filter { $0.content.runs.contains(where: \.style.isItalic) }.map { $0.content.cell?.column } == [2, 2, 2, 2]
        )
        _ = other.apply(try #require(other.applying(.mark(.italic), to: .init(table: 0, isRow: false, index: 2), lists)), lists)
        #expect(other.formatted == text.formatted)
        let line = EditedText.TableLine(table: 0, isRow: false, index: 2)
        _ = other.apply(try #require(other.applying(.deleteColumn, at: try place(other, 0, 2), line: line)), lists)
        #expect(Self.table(other)[1] == "North|4")
    }

    @Test func newTable() throws {
        func inserted(_ html: String, _ index: Int) throws -> [String] {
            guard
                case .formatted(let original) = FormattedText.read(
                    try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                    text: ""
                )
            else { throw CocoaError(.formatting) }
            var text = EditedText(original)
            let lists = NumberedLists(original)
            let cursor = TextPlace(index, 0)
            guard let edit = text.applying(.insertTable, to: TextSelection(cursor, cursor), lists) else { return [] }
            _ = text.apply(edit, lists)
            #expect(text.paragraphs[edit.cursor.paragraph].content.cell.map { [$0.row, $0.column] } == [0, 0])
            let result = check(text, try #require(HTMLWriter(html, shown: original)), "new table")
            #expect(!result.isWrittenAnew)
            return text.paragraphs.map {
                $0.content.cell.map { "\($0.row).\($0.column)\($0.isHeader ? "*" : "")" } ?? $0.content.runs.map(\.text).joined()
            }
        }
        let cells = ["0.0*", "0.1*", "0.2*", "1.0", "1.1", "1.2", "2.0", "2.1", "2.2"]
        #expect(try inserted("<p><b>one</b></p><p>two</p>", 0) == ["one"] + cells + ["two"])
        #expect(try inserted("<p><b>one</b></p><p>two</p>", 1) == ["one", "two"] + cells + [""])
        #expect(try inserted("<p><b>one</b></p><p><br></p><p>two</p>", 1) == ["one"] + cells + ["two"])
        #expect(try inserted("<table><tr><td>a<td>b</table><p>two</p>", 2).suffix(11) == ["two"] + cells + [""])
        #expect(try inserted("<table><tr><td>a<td>b</table><p>two</p>", 0) == [])
        #expect(try inserted("<ul><li>one</li><li>two</li></ul>", 0) == ["one"] + cells + ["two"])
    }

    // MARK: Pasting over cells

    @Test func pastedTableGoesCellByCell() throws {
        func pasted(_ sample: SampleTable, _ html: String, _ row: Int, _ column: Int) throws -> [String] {
            var (text, lists, writer) = try sample.open()
            guard
                case .formatted(let other) = FormattedText.read(
                    try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                    text: ""
                )
            else { throw CocoaError(.formatting) }
            let place = try place(text, row, column)
            let insertion = try #require(text.inserting(other, place, place, lists))
            _ = text.apply(insertion.edit, lists)
            check(text, writer, "pasted")
            return Self.table(text)
        }
        let small = "<table><tr><td>x</td><td><b>y</b></td></tr><tr><td>z</td><td>1</td></tr></table>"
        #expect(try pasted(.jira, small, 1, 1) == ["Beds*|Rows*|Plant*", "North|x|y", "South|z|1", "East|3|lavender"])
        #expect(try pasted(.jira, small, 3, 2) == ["Beds*|Rows*|Plant*|*", "North|4|tulips|", "South|12|daisies|", "East|3|x|y", "||z|1"])
        // A merged cell cannot take several ones.
        #expect(try pasted(.merged, small, 1, 0)[1] == "2x1:x  y/z  1d|e|f|g")
        // Something else is only a text in the cell.
        #expect(try pasted(.jira, small + "<p><b>word</b></p>", 1, 0)[1].hasSuffix("|4|tulips"))
    }

    // MARK: Writing back

    /// Only the changed rows are other ones, with the fonts and widths of their neighbors.
    @Test func restOfThePageStays() throws {
        func write(_ sample: SampleTable, _ action: TableAction, _ row: Int, _ column: Int, typed: String? = nil) throws -> String {
            var (text, lists, writer) = try sample.open()
            let edit = try #require(text.applying(action, at: try place(text, row, column)))
            _ = text.apply(edit, lists)
            if let typed { _ = text.apply(text.replacing(edit.cursor, edit.cursor, with: typed), lists) }
            let result = check(text, writer, "\(sample) \(action)")
            #expect(!result.isWrittenAnew && result.level == 0, "\(sample) \(action) level \(result.level)")
            return result.html
        }
        let docs = try write(.gdocs, .rowBelow, 2, 1, typed: "new")
        #expect(docs.contains("<span style=\"font-size:11pt;font-family:Georgia,serif;color:#000000;\">new"))
        #expect(docs.components(separatedBy: "<tr style=\"height:21pt\">").count == 6)
        #expect(docs.hasPrefix(String(SampleTable.gdocs.html.prefix(500))))
        #expect(
            try write(.gdocs, .columnRight, 0, 0).contains(
                "<colgroup><col width=\"208\"/><col width=\"208\"/><col width=\"100\"/><col width=\"316\"/></colgroup>"
            )
        )
        #expect(try write(.gdocs, .moveRight, 0, 0).contains("<col width=\"100\"/><col width=\"208\"/><col width=\"316\"/>"))
        #expect(
            try write(.excel, .deleteColumn, 0, 2).contains("<col width=87 style='width:65pt'><col width=87 style='width:65pt'><tr")
                == false
        )
        #expect(try write(.word, .rowBelow, 1, 0, typed: "new").contains("\"Cambria\",serif'>new"))
        #expect(try write(.jira, .rowBelow, 0, 0, typed: "new").contains("class=\"pm-cell\"><p data-pos=\"9\">new"))
        // A usual row never gets into the head of the table, and the names of places are not repeated.
        let wiki = try write(.confluence, .rowBelow, 0, 0, typed: "new")
        #expect(
            wiki.contains("</thead>") && wiki.range(of: "new")!.lowerBound > wiki.range(of: "<tbody>")!.lowerBound
                && wiki.components(separatedBy: "id=\"h1\"").count == 4
        )
        #expect(try write(.confluence, .headerRow, 0, 0).contains("<thead>") == false)
        for sample in SampleTable.allCases where sample != .bare { _ = try write(sample, .deleteRow, 1, 1) }
        let sorted = try write(.github, .sort(isRising: false), 1, 1)
        #expect(
            sorted.contains(
                "<tr><td>South</td><td align=\"right\">12</td><td><code class=\"notranslate\">daisies</code></td></tr><tr><td>North"
            )
        )
    }

    /// Many actions in a row. No cell is torn, the page is read back as the text, and taking everything back gives the exact original.
    @Test(arguments: SampleTable.allCases, SeededRandom.seeds) func randomActions(_ sample: SampleTable, _ seed: Int) throws {
        var (text, lists, writer) = try sample.open()
        var random = SeededRandom(state: UInt64(seed) &* 7_368_787)
        var steps: [String] = []
        var before: [EditedText] = []
        let original = text
        let small = try SampleTable.merged.open().0.formatted
        let other = try SampleTable.jira.open().0.formatted
        for step in 1...30 {
            let cells = text.paragraphs.indices.filter { text.paragraphs[$0].content.cell != nil }
            guard let index = cells.randomElement(using: &random) else { break }
            let place = TextPlace(index, Int.random(in: 0...text.paragraphs[index].content.count, using: &random))
            var edit: ParagraphEdit?
            switch Int.random(in: 0..<12, using: &random) {
            case 0...7:
                // The table does not disappear too early.
                let action = TableAction.all.filter {
                    $0 != .deleteTable && (step > 20 || ![.deleteRow, .deleteColumn].contains($0) || Bool.random(using: &random))
                }.randomElement(using: &random)!
                steps.append("\(action) at \(index)")
                edit = text.applying(action, at: place)
            case 8, 9:
                steps.append("typing at \(place)")
                edit = text.replacing(place, place, with: ["x", "два слова", "a\nb", " "].randomElement(using: &random)!)
            case 10:
                steps.append("clearing \(index)")
                edit = text.cell(at: index).map { text.replacing($0.start, $0.end, with: "") }
            default:
                steps.append("pasting at \(index)")
                edit = cells.count < 100 ? text.inserting(Bool.random(using: &random) ? other : small, place, place, lists)?.edit : nil
            }
            guard let edit else { continue }
            before.append(text)
            _ = text.apply(edit, lists)
            let state = "\(sample), seed \(seed), step \(step): \(steps.suffix(5))"
            #expect(
                text.paragraphs.indices.contains(edit.cursor.paragraph)
                    && edit.cursor.letter <= text.paragraphs[edit.cursor.paragraph].content.count,
                "\(state)"
            )
            // The change alone is enough to take it back.
            var back = text
            let old = before.last!
            back.paragraphs.replaceSubrange(
                edit.range.lowerBound..<edit.range.lowerBound + edit.new.count,
                with: old.paragraphs[edit.range]
            )
            _ = back.countAgain(lists)
            #expect(back == old, "\(state)")
            if text.hasLetters { check(text, writer, state) }
        }
        #expect(before.first ?? text == original)
    }

    @Test func thousandCells() throws {
        let html =
            "<table>" + (0..<100).map { row in "<tr>" + (0..<10).map { "<td><p>cell \(row) \($0)</p></td>" }.joined() + "</tr>" }.joined()
            + "</table>"
        guard
            case .formatted(let original) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        var text = EditedText(original)
        let lists = NumberedLists(original)
        let start = ContinuousClock.now
        #expect(text.applying(.rowBelow, at: TextPlace(0, 0)) == nil)
        for action in [TableAction.deleteRow, .rowAbove, .moveRight, .sort(isRising: false), .headerRow] {
            _ = text.apply(try #require(text.applying(action, at: TextPlace(500, 0))), lists)
        }
        #expect(ContinuousClock.now - start < allowed(.milliseconds(1_000)))
        let result = check(text, try #require(HTMLWriter(html, shown: original)), "large")
        #expect(result.level == 0)
    }

    /// The RTF of the copy cannot get other cells, so there is none.
    @Test func rtfIsLeftOut() throws {
        let rtf =
            "{\\rtf1\\ansi\\trowd\\cellx2000\\cellx4000\\pard\\intbl \\b a\\b0\\cell b\\cell\\row\\trowd\\cellx2000\\cellx4000\\pard\\intbl c\\cell d\\cell\\row\\pard end\\par}"
        let formats = try #require(ClipFormats([[.init(type: "public.rtf", data: Data(rtf.utf8))]]))
        guard case .formatted(let shown) = FormattedText.read(formats, text: "") else { throw CocoaError(.formatting) }
        var text = EditedText(shown)
        let lists = NumberedLists(shown)
        let copy = EditedCopy(formats, shown: shown)
        _ = text.apply(try #require(text.applying(.rowBelow, at: TextPlace(0, 0))), lists)
        #expect(copy.write(text).formats.items[0].map(\.type) == ["public.html", "public.utf8-plain-text"])
    }
}
