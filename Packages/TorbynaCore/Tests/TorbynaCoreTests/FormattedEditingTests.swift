import Foundation
import Testing

@testable import TorbynaCore

/// What keys, selections and pasting do with a formatted text
struct FormattedEditingTests {
    private func open(_ html: String) throws -> (EditedText, NumberedLists) {
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        return (EditedText(text), NumberedLists(text))
    }

    /// Every paragraph in a short form: `1.1:` is a cell, `#` a heading, `>` a quote, `=` code
    private static func lines(_ text: EditedText) -> [String] {
        text.paragraphs.map { paragraph in
            let content = paragraph.content
            var sign = content.cell.map { "\($0.row).\($0.column):" } ?? ""
            if case .heading = content.kind { sign += "#" }
            if content.kind == .code { sign += "=" }
            if content.kind == .line { sign += "---" }
            sign += String(repeating: ">", count: content.quote) + (content.marker.map { $0 + " " } ?? "")
            return sign + content.runs.map(\.text).joined()
        }
    }

    private func change(_ html: String, _ make: (EditedText, NumberedLists) -> ParagraphEdit?) throws -> [String] {
        var (text, lists) = try open(html)
        if let edit = make(text, lists) {
            _ = text.apply(edit, lists)
            #expect(
                edit.cursor.paragraph < text.paragraphs.count && edit.cursor.letter <= text.paragraphs[edit.cursor.paragraph].content.count
            )
        }
        return Self.lines(text)
    }

    private func newLine(_ html: String, _ paragraph: Int, _ letter: Int) throws -> [String] {
        try change(html) { $0.newLine(at: TextPlace(paragraph, letter), $1) }
    }
    private func backspace(_ html: String, _ paragraph: Int) throws -> [String] {
        try change(html) { if case .edit(let edit) = $0.deletingBackward(at: TextPlace(paragraph, 0), $1) { edit } else { nil } }
    }

    private let list = "<ol><li>red</li><li>blue</li><li><br></li></ol><p>after</p>"

    @Test func newLines() throws {
        #expect(try newLine(list, 0, 3) == ["1. red", "2. ", "3. blue", "4. ", "after"])
        #expect(try newLine(list, 0, 1) == ["1. r", "2. ed", "3. blue", "4. ", "after"])
        // An empty item ends the list.
        #expect(try newLine(list, 2, 0) == ["1. red", "2. blue", "", "after"])
        #expect(try newLine("<h1>Name</h1><p>text</p>", 0, 4) == ["#Name", "", "text"])
        #expect(try newLine("<h1>Name</h1><p>text</p>", 0, 2) == ["#Na", "#me", "text"])
        #expect(try newLine("<h1>Name</h1><p>text</p>", 0, 0) == ["", "#Name", "text"])
        #expect(try newLine("<blockquote>one</blockquote><p>text</p>", 0, 3) == [">one", "", "text"])
        #expect(try newLine("<pre>  one\ntwo</pre><p>text</p>", 0, 5) == ["=  one", "=  ", "=two", "text"])
        #expect(try newLine("<table><tr><td>a</td><td>b</td></tr></table>", 0, 1) == ["0.0:a", "0.0:", "0.1:b"])
        #expect(try newLine("<p>one</p><hr><p>two</p>", 1, 0) == ["one", "---", "", "two"])
    }

    @Test func newTaskIsNotDone() throws {
        #expect(try newLine("<ul><li><input type=checkbox checked> done</li></ul>", 0, 4).last?.hasPrefix("☐") == true)
    }

    @Test func backspaceAtTheStart() throws {
        #expect(try backspace(list, 1) == ["1. red", "blue", "2. ", "after"])
        #expect(try backspace("<h1>Name</h1><p>text</p>", 0) == ["Name", "text"])
        #expect(try backspace("<h1>Name</h1><p>text</p>", 1) == ["#Nametext"])
        #expect(try backspace("<p>a</p><blockquote>one<br>two</blockquote>", 1) == ["a", "one", ">two"])
        #expect(try backspace("<p>a</p><blockquote>one<br>two</blockquote>", 2) == ["a", ">onetwo"])
        #expect(try backspace("<p>a</p><pre>one\ntwo</pre>", 2) == ["a", "=onetwo"])
        #expect(try backspace("<p>one</p><hr><p>two</p>", 2) == ["one", "two"])
        #expect(try backspace("<p>one</p><hr><p>two</p>", 1) == ["one", "", "two"])
        // The edges of cells stay.
        let (table, lists) = try open("<p>a</p><table><tr><td>b</td><td>c</td></tr></table><p>d</p>")
        #expect(
            table.deletingBackward(at: TextPlace(2, 0), lists) == .nothing && table.deletingBackward(at: TextPlace(1, 0), lists) == .nothing
        )
        #expect(table.deletingBackward(at: TextPlace(3, 0), lists) == .move(TextPlace(2, 1)))
        #expect(
            table.deletingForward(at: TextPlace(0, 1)) == .nothing && table.deletingForward(at: TextPlace(1, 1)) == .nothing
                && table.deletingForward(at: TextPlace(2, 1)) == .nothing
        )
        #expect(
            table.deletingBackward(at: TextPlace(0, 1), lists) == .usual && table.deletingBackward(at: TextPlace(0, 0), lists) == .nothing
                && table.deletingForward(at: TextPlace(0, 0)) == .usual
        )
    }

    @Test func selections() throws {
        let page = "<h1>Name</h1><p>one</p><table><tr><td>a1</td><td>b1</td></tr><tr><td>a2</td><td>b2</td></tr></table><p>two</p>"
        func replace(_ start: (Int, Int), _ end: (Int, Int), _ text: String = "") throws -> [String] {
            try change(page) { old, _ in old.replacing(TextPlace(start.0, start.1), TextPlace(end.0, end.1), with: text) }
        }
        #expect(try replace((0, 2), (1, 1)) == ["#Nane", "0.0:a1", "0.1:b1", "1.0:a2", "1.1:b2", "two"])
        // What stays of the second paragraph keeps its look.
        #expect(try replace((0, 0), (1, 1)) == ["ne", "0.0:a1", "0.1:b1", "1.0:a2", "1.1:b2", "two"])
        // A triple click takes the whole paragraph.
        #expect(try replace((0, 0), (1, 0)) == ["one", "0.0:a1", "0.1:b1", "1.0:a2", "1.1:b2", "two"])
        #expect(try replace((0, 0), (1, 0), "x") == ["#x", "one", "0.0:a1", "0.1:b1", "1.0:a2", "1.1:b2", "two"])
        #expect(try replace((1, 1), (6, 1)) == ["#Name", "owo"])
        #expect(try replace((1, 1), (3, 1), "x") == ["#Name", "ox", "0.0:", "0.1:1", "1.0:a2", "1.1:b2", "two"])
        #expect(try replace((2, 1), (6, 1)) == ["#Name", "one", "0.0:a", "0.1:", "1.0:", "1.1:", "wo"])
        #expect(try replace((2, 1), (5, 2), "x") == ["#Name", "one", "0.0:ax", "0.1:", "1.0:", "1.1:"] + ["two"])
        // Every letter of the table is selected, so it goes.
        #expect(try replace((2, 0), (5, 2)) == ["#Name", "one", "two"])
        #expect(try replace((2, 0), (5, 2), "x") == ["#Name", "one", "x", "two"])
        #expect(try replace((0, 0), (6, 3)) == ["#"])
        #expect(try replace((1, 1), (1, 2), "x\ny\nz") == ["#Name", "ox", "y", "ze", "0.0:a1", "0.1:b1", "1.0:a2", "1.1:b2", "two"])
    }

    @Test func selectionFromALine() throws {
        let page = "<p>one</p><hr><p>two</p><p>three</p>"
        func replace(_ end: (Int, Int), _ text: String) throws -> [String] {
            try change(page) { old, _ in old.replacing(TextPlace(1, 0), TextPlace(end.0, end.1), with: text) }
        }
        #expect(try replace((2, 0), "x") == ["one", "x", "two", "three"] && replace((2, 1), "x") == ["one", "xwo", "three"])
        #expect(try replace((2, 0), "") == ["one", "two", "three"] && replace((2, 3), "") == ["one", "", "three"])
    }

    @Test func textStaysBetweenTwoTables() throws {
        let table = "<table><tr><td>a</td><td>b</td></tr></table>"
        #expect(
            try change(table + "<p>x</p><p>y</p>" + table) { old, _ in old.replacing(TextPlace(2, 0), TextPlace(4, 0), with: "") } == [
                "0.0:a", "0.1:b", "", "0.0:a", "0.1:b"
            ]
        )
    }

    /// The table at the end was selected as a whole.
    @Test func cursorAfterTheLastTable() throws {
        let (text, _) = try open("<p>one</p><table><tr><td>a</td><td>b</td></tr></table>")
        let edit = text.replacing(TextPlace(1, 0), TextPlace(2, 1), with: "")
        #expect(edit.new.isEmpty && edit.cursor == TextPlace(0, 3))
    }

    @Test func typedLettersLookLikeTheirNeighbors() throws {
        let (text, _) = try open("<p>a<b>bold</b><a href=\"https://example.com/x\">link</a> z</p>")
        #expect(
            !text.style(at: TextPlace(0, 0)).isBold && !text.style(at: TextPlace(0, 1)).isBold && text.style(at: TextPlace(0, 3)).isBold
                && text.style(at: TextPlace(0, 5)).isBold
        )
        #expect(text.style(at: TextPlace(0, 7)).link != nil && text.style(at: TextPlace(0, 9)).link == nil)
        #expect(text.style(at: TextPlace(0, 1), to: TextPlace(0, 3)).isBold)
    }

    /// Many changes in a row on every page. Letters outside the selection stay, no table is torn, and the result can be written.
    @Test(arguments: SamplePage.allCases, SeededRandom.seeds) func randomKeys(_ page: SamplePage, _ seed: Int) throws {
        let html = try page.html
        guard
            case .formatted(let original) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        let writer = try #require(HTMLWriter(html, shown: original))
        let lists = NumberedLists(original)
        var text = EditedText(original)
        var random = SeededRandom(state: UInt64(seed) &* 104_729)
        var steps: [String] = []
        func letters(_ paragraphs: some Sequence<EditedText.Paragraph>) -> String {
            paragraphs.flatMap(\.content.runs).map(\.text).joined()
        }
        func place() -> TextPlace {
            let index = Int.random(in: text.paragraphs.indices, using: &random)
            // Never in the middle of a sign
            let string = letters([text.paragraphs[index]])
            let letter = Int.random(in: 0...string.count, using: &random)
            return TextPlace(index, string.prefix(letter).utf16.count)
        }
        for step in 1...30 {
            let start = place()
            let other = place()
            let old = text
            let isFar = Int.random(in: 0..<4, using: &random) == 0
            var edit: ParagraphEdit?
            var expected: String?
            switch Int.random(in: 0..<4, using: &random) {
            case 0:
                edit = text.newLine(at: start, lists)
                steps.append("new line at \(start)")
            case 1:
                if case .edit(let new) = text.deletingBackward(at: TextPlace(start.paragraph, 0), lists) { edit = new }
                steps.append("backspace at \(start.paragraph)")
            case 2:
                if case .edit(let new) = text.deletingForward(
                    at: TextPlace(start.paragraph, text.paragraphs[start.paragraph].content.count)
                ) {
                    edit = new
                }
                steps.append("delete at \(start.paragraph)")
            default:
                var (first, last) = (min(start, other), max(start, other))
                if !isFar, last.paragraph > first.paragraph + 2 { last = TextPlace(first.paragraph + 1, 0) }
                let new = ["", "", "x", "слово", "a\nb", "\n"].randomElement(using: &random)!
                edit = text.replacing(first, last, with: new)
                steps.append("\(first)...\(last) with \(new.count)")
                let before =
                    letters(text.paragraphs[..<first.paragraph])
                    + (letters([text.paragraphs[first.paragraph]]) as NSString).substring(to: first.letter)
                let after =
                    (letters([text.paragraphs[last.paragraph]]) as NSString).substring(from: last.letter)
                    + letters(text.paragraphs[(last.paragraph + 1)...])
                expected = before + new.filter { $0 != "\n" } + after
            }
            guard let edit else { continue }
            _ = text.apply(edit, lists)
            let state: Comment = "\(page), seed \(seed), step \(step): \(steps.suffix(4))"
            if let expected { #expect(letters(text.paragraphs) == expected, state) }
            #expect(
                text.paragraphs.indices.contains(edit.cursor.paragraph)
                    && edit.cursor.letter <= text.paragraphs[edit.cursor.paragraph].content.count,
                state
            )
            // A table is either there with all its cells in their order or gone.
            func cells(_ text: EditedText) -> [Int: [[Int]]] {
                var result: [Int: [[Int]]] = [:]
                for cell in text.paragraphs.compactMap(\.content.cell) where result[cell.table]?.last != [cell.row, cell.column] {
                    result[cell.table, default: []].append([cell.row, cell.column])
                }
                return result
            }
            let now = cells(text)
            let was = cells(old)
            #expect(now.allSatisfy { was[$0.key] == $0.value }, state)
            guard text.hasLetters else { break }
            let read = try HTMLReader.paragraphs(writer.write(text).html).map(\.runs).map { $0.map(\.text).joined() }.joined()
            #expect(read.filter { !$0.isWhitespace } == letters(text.paragraphs).filter { !$0.isWhitespace }, state)
        }
    }
}
