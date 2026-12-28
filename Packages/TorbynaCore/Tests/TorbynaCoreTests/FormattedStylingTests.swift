import Foundation
import Testing

@testable import TorbynaCore

/// The row of styles, its menus and the signs of Markdown while typing
struct FormattedStylingTests {
    private func open(_ html: String) throws -> (EditedText, NumberedLists) {
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        return (EditedText(text), NumberedLists(text))
    }

    /// `1.1:` is a cell, `#` a heading, `>` a quote, `=` code, two spaces a level, `*b*` something bold
    static func lines(_ text: EditedText) -> [String] {
        text.paragraphs.map { paragraph in
            let content = paragraph.content
            var sign = content.cell.map { "\($0.row).\($0.column):" } ?? ""
            if case .heading(let level) = content.kind { sign += String(repeating: "#", count: level) }
            if content.kind == .code { sign += "=" }
            if content.kind == .line { sign += "---" }
            if content.alignment != .natural { sign += content.alignment == .center ? "|" : "]" }
            sign +=
                String(repeating: ">", count: content.quote) + String(repeating: "  ", count: max(content.level - 1, 0))
                + (content.marker.map { $0 + " " } ?? (content.level > 0 ? "+ " : ""))
            return sign + content.runs.map { $0.style.isBold ? "*\($0.text)*" : $0.text }.joined()
        }
    }

    private func apply(_ html: String, _ commands: [TextCommand], _ start: (Int, Int), _ end: (Int, Int)? = nil) throws -> [String] {
        var (text, lists) = try open(html)
        var selection = TextSelection(TextPlace(start.0, start.1), TextPlace(end?.0 ?? start.0, end?.1 ?? start.1))
        for command in commands {
            guard let edit = text.applying(command, to: selection, lists) else { continue }
            _ = text.apply(edit, lists)
            selection = TextSelection(edit.start ?? edit.cursor, edit.cursor)
        }
        return Self.lines(text)
    }

    private let page = "<p>one two</p><p>three</p><p>four <b>five</b></p>", list = "<ol><li>a</li><li>b</li><li>c</li><li>d</li></ol>"

    @Test func marks() throws {
        #expect(try apply(page, [.mark(.bold)], (0, 4), (0, 7)) == ["one *two*", "three", "four *five*"])
        // Only when all of the selection has it, it goes.
        #expect(try apply(page, [.mark(.bold)], (1, 0), (2, 9)) == ["one two", "*three*", "*four five*"])
        #expect(try apply(page, [.mark(.bold), .mark(.bold)], (1, 0), (2, 9)) == ["one two", "three", "four five"])
        #expect(try apply(page, [.mark(.bold)], (2, 6), (2, 8)) == ["one two", "three", "four *f*iv*e*"])
        #expect(try apply(page, [.mark(.bold)], (0, 3)) == ["one two", "three", "four *five*"])
        // Everything is bold in a heading, and code has no styles.
        #expect(try apply("<h1>Name</h1><p>text</p><pre>code</pre>", [.mark(.bold)], (0, 0), (2, 4)) == ["#Name", "*text*", "=code"])
        let (text, lists) = try open(page)
        let selection = TextSelection(TextPlace(0, 0), TextPlace(0, 3))
        let color = FormattedText.RGB(1, 0, 0)
        var other = text
        for command in [TextCommand.mark(.above), .mark(.below), .color(color), .highlight(color), .mark(.code)] {
            _ = other.apply(try #require(other.applying(command, to: selection, lists)), lists)
        }
        let state = other.state(of: selection)
        #expect(state.marks == [.below, .code] && state.color == color && state.highlight == color)
        _ = other.apply(try #require(other.applying(.clear, to: selection, lists)), lists)
        #expect(other == text)
    }

    @Test func clearing() throws {
        let page = "<h2>Name</h2><ul><li>an <b>item</b></li></ul><p>a <a href=\"https://example.com/x\"><b>link</b></a></p>"
        #expect(try apply(page, [.clear], (0, 1)) == ["Name", "• an *item*", "a *link*"])
        #expect(try apply(page, [.clear], (1, 3), (1, 5)) == ["##Name", "• an it*em*", "a *link*"])
        var (text, lists) = try open(page)
        _ = text.apply(try #require(text.applying(.clear, to: TextSelection(TextPlace(2, 0), TextPlace(2, 5)), lists)), lists)
        #expect(text.paragraphs[2].content.runs.contains { $0.style.link != nil } && text.isStyled)
        _ = text.apply(try #require(text.applying(.clear, to: TextSelection(TextPlace(0, 0), TextPlace(2, 6)), lists)), lists)
        #expect(!text.isStyled && text.plainText == "Name\nan item\na link")
    }

    @Test func paragraphs() throws {
        #expect(try apply(page, [.heading(2)], (0, 2)) == ["##one two", "three", "four *five*"])
        #expect(try apply(page, [.heading(1)], (1, 2), (2, 1)) == ["one two", "#three", "#four five"])
        // Nothing of the last paragraph is selected.
        #expect(try apply(page, [.quote], (0, 2), (2, 0)) == [">one two", ">three", "four *five*"])
        #expect(try apply(page, [.code], (0, 0), (2, 9)) == ["=one two", "=three", "=four five"])
        #expect(try apply(page, [.heading(1), .body], (0, 2)) == ["one two", "three", "four *five*"])
        #expect(try apply(page, [.align(.center)], (1, 2)) == ["one two", "|three", "four *five*"])
        #expect(try apply("<ul><li>a</li><li>b</li></ul>", [.heading(1)], (0, 1)) == ["#a", "• b"])
        #expect(
            try apply("<table><tr><td>a</td><td>b</td></tr></table>", [.heading(1), .list(.dots), .code, .quote], (0, 1)) == [
                "0.0:>a", "0.1:b"
            ]
        )
    }

    @Test func lists() throws {
        #expect(try apply(page, [.list(.dots)], (0, 0), (2, 9)) == ["• one two", "• three", "• four *five*"])
        #expect(try apply(page, [.list(.numbers)], (0, 0), (2, 9)) == ["1. one two", "2. three", "3. four *five*"])
        #expect(try apply(page, [.list(.numbers), .list(.tasks), .done], (0, 0), (1, 5)) == ["☑ one two", "☑ three", "four *five*"])
        #expect(try apply(page, [.list(.numbers), .list(.numbers)], (0, 0), (1, 5)) == ["one two", "three", "four *five*"])
        // Empty paragraphs between the texts get no sign.
        #expect(try apply("<p>a</p><p><br></p><p><b>b</b></p>", [.list(.dots)], (0, 0), (2, 1)) == ["• a", "", "• *b*"])
        // The next items count further, a new item belongs to the list next to it.
        #expect(try apply(list, [.noList], (1, 0)) == ["1. a", "b", "2. c", "3. d"])
        #expect(try apply(list, [.noList, .list(.numbers)], (1, 0)) == ["1. a", "2. b", "3. c", "4. d"])
        #expect(try apply("<p>x</p><ol start=5><li>a</li></ol>", [.list(.numbers)], (0, 0)) == ["5. x", "6. a"])
    }

    @Test func levels() throws {
        #expect(try apply(list, [.indent], (0, 0)) == ["1. a", "2. b", "3. c", "4. d"])
        #expect(try apply(list, [.indent], (1, 0)) == ["1. a", "  1. b", "2. c", "3. d"])
        #expect(try apply(list, [.indent, .indent], (1, 0)) == ["1. a", "  1. b", "2. c", "3. d"])
        #expect(try apply(list, [.indent], (1, 0), (2, 1)) == ["1. a", "  1. b", "  2. c", "2. d"])
        #expect(try apply(list, [.indent, .outdent], (1, 0), (2, 1)) == ["1. a", "2. b", "3. c", "4. d"])
        #expect(try apply(list, [.outdent], (1, 0)) == ["1. a", "2. b", "3. c", "4. d"])
        let nested = "<ul><li>a<ul><li>b<ul><li>c</li></ul></li><li>d</li></ul></li><li>e</li></ul>"
        #expect(try apply(nested, [.outdent], (1, 0)) == ["• a", "• b", "  ◦ c", "  ◦ d", "• e"])
        #expect(try apply(nested, [.noList], (0, 0)) == ["a", "• b", "  ◦ c", "• d", "• e"])
        #expect(try apply(nested, [.indent], (4, 0)) == ["• a", "  ◦ b", "    ▪ c", "  ◦ d", "  ◦ e"])
        // Under another item the numbers begin again.
        let numbered = "<ol><li>a<ol><li>b</li><li>c</li><li>d</li></ol></li></ol>"
        #expect(try apply(numbered, [.outdent], (2, 0)) == ["1. a", "  1. b", "2. c", "  1. d"])
        let deep = String(repeating: "<ul><li>a", count: 6) + "</li><li>b</li>" + String(repeating: "</ul></li>", count: 5) + "</ul>"
        #expect(try apply(deep, [.indent], (6, 0)).last == "          ▪ b")
    }

    @Test func emptyItems() throws {
        let html = "<ul><li>a<ul><li>b</li><li><br></li></ul></li></ul>"
        var (text, lists) = try open(html)
        _ = text.apply(text.newLine(at: TextPlace(2, 0), lists), lists)
        #expect(Self.lines(text) == ["• a", "  ◦ b", "• "])
        _ = text.apply(text.newLine(at: TextPlace(2, 0), lists), lists)
        #expect(Self.lines(text) == ["• a", "  ◦ b", ""])
        // A second line of an item has no sign, the next new line has one again.
        (text, lists) = try open(html)
        var edit = text.lineBreak(at: TextPlace(1, 1), lists)
        _ = text.apply(edit, lists)
        _ = text.apply(text.replacing(edit.cursor, edit.cursor, with: "x"), lists)
        edit = text.newLine(at: TextPlace(2, 1), lists)
        _ = text.apply(edit, lists)
        #expect(Self.lines(text) == ["• a", "  ◦ b", "  + x", "  ◦ ", "  ◦ "] && edit.cursor == TextPlace(3, 0))
    }

    @Test func leavingCode() throws {
        var (text, lists) = try open("<pre>a</pre><p>b</p>")
        var cursor = TextPlace(0, 1)
        for lines in [["=a", "=", "b"], ["=a", "=", "=", "b"], ["=a", "", "b"]] {
            let edit = text.newLine(at: cursor, lists)
            _ = text.apply(edit, lists)
            cursor = edit.cursor
            #expect(Self.lines(text) == lines)
        }
        (text, lists) = try open("<p>b</p><pre>a</pre>")
        _ = text.apply(try #require(text.paragraphAfterEnd()), lists)
        #expect(Self.lines(text) == ["b", "=a", ""] && text.paragraphAfterEnd() == nil)
    }

    @Test func moving() throws {
        #expect(try apply(page, [.moveUp], (1, 0)) == ["three", "one two", "four *five*"])
        #expect(try apply(page, [.moveDown], (0, 0), (1, 2)) == ["four *five*", "one two", "three"])
        #expect(try apply(page, [.moveUp], (0, 0)) == ["one two", "three", "four *five*"])
        #expect(try apply(list, [.moveUp], (2, 0)) == ["1. a", "2. c", "3. b", "4. d"])
        let nested = "<ul><li>a<ul><li>b</li></ul></li><li>c<ul><li>d</li><li>e</li></ul></li></ul><p>x</p>"
        #expect(try apply(nested, [.moveUp], (2, 0)) == ["• c", "  ◦ d", "  ◦ e", "• a", "  ◦ b", "x"])
        #expect(try apply(nested, [.moveDown], (0, 0)) == ["• c", "  ◦ d", "  ◦ e", "• a", "  ◦ b", "x"])
        #expect(try apply(nested, [.moveUp], (3, 0)) == ["• a", "  ◦ b", "  ◦ d", "• c", "  ◦ e", "x"])
        #expect(try apply(nested, [.moveUp], (5, 0)) == ["• a", "  ◦ b", "x", "• c", "  ◦ d", "  ◦ e"])
        #expect(try apply(nested, [.moveDown], (4, 0)) == ["• a", "  ◦ b", "• c", "  ◦ d", "x", "• e"])
        // A table and a code block are one thing.
        let blocks = "<p>x</p><table><tr><td>a</td><td>b</td></tr></table><pre>c\nd</pre>"
        #expect(try apply(blocks, [.moveDown], (0, 0)) == ["0.0:a", "0.1:b", "x", "=c", "=d"])
        #expect(try apply(blocks, [.moveDown, .moveDown], (0, 0)) == ["0.0:a", "0.1:b", "=c", "=d", "x"])
        #expect(try apply(blocks, [.moveUp], (4, 0)) == ["x", "0.0:a", "0.1:b", "=d", "=c"])
        // Two tables never stick together.
        let table = "<table><tr><td>a</td><td>b</td></tr></table>"
        #expect(try apply(table + "<p>x</p>" + table, [.moveUp], (2, 0)) == ["0.0:a", "0.1:b", "x", "0.0:a", "0.1:b"])
    }

    @Test func line() throws {
        #expect(try apply(page, [.line], (0, 2)) == ["one two", "---", "three", "four *five*"])
        #expect(try apply(page, [.line], (2, 2)) == ["one two", "three", "four *five*", "---", ""])
        #expect(try apply("<p><b>a</b></p><p><br></p><p>b</p>", [.line], (1, 0)) == ["*a*", "---", "b"])
    }

    // MARK: Markdown

    @Test(arguments: [
        ("# ", "#rest"), ("## ", "##rest"), ("### ", "###rest"), ("- ", "• rest"), ("* ", "• rest"), ("1. ", "1. rest"), ("7. ", "7. rest"),
        ("[] ", "☐ rest"), ("[ ] ", "☐ rest"), ("[x] ", "☑ rest"), ("> ", ">rest"),
        ("#### ", nil), ("a ", nil), ("1.5. ", nil), (" ", nil)
    ]) func signsAtTheStart(_ typed: String, _ expected: String?) throws {
        var (text, lists) = try open("<p>rest</p><p><b>x</b></p>")
        _ = text.apply(text.replacing(TextPlace(0, 0), TextPlace(0, 0), with: typed), lists)
        let found = text.sign(beforeSpaceAt: TextPlace(0, typed.count), lists)
        if let found { _ = text.apply(found.edit, lists) }
        #expect((found == nil) == (expected == nil) && Self.lines(text)[0] == expected ?? typed + "rest")
    }

    @Test func signsBeforeANewLine() throws {
        for (typed, expected) in [
            ("---", ["---", "", "*x*"]), ("```", ["=", "*x*"]), ("```swift", ["=", "*x*"]), ("``` a", nil), ("--", nil)
        ] as [(String, [String]?)] {
            var (text, lists) = try open("<p>1</p><p><b>x</b></p>")
            _ = text.apply(text.replacing(TextPlace(0, 0), TextPlace(0, 1), with: typed), lists)
            let found = text.sign(beforeNewLineAt: TextPlace(0, typed.count))
            if let found { _ = text.apply(found.edit, lists) }
            #expect(Self.lines(text) == expected ?? [typed, "*x*"])
        }
    }

    @Test func signsAroundWords() throws {
        for (typed, mark, inside) in [
            ("a **b c**", .bold, "b c"), ("*b*", .italic, "b"), ("(~~b~~", .struck, "b"), ("a `b*c`", .code, "b*c")
        ] as [(String, TextMark, String)] {
            var (text, lists) = try open("<p>1</p><p><b>x</b></p>")
            _ = text.apply(text.replacing(TextPlace(0, 0), TextPlace(0, 1), with: typed + "."), lists)
            let found = try #require(text.sign(closedAt: TextPlace(0, typed.utf16.count)))
            _ = text.apply(found.edit, lists)
            let runs = text.paragraphs[0].content.runs
            #expect(
                found.mark == mark && found.next == .init() && runs.first { $0.style[mark] }?.text == inside && runs.last?.text == "."
                    && text.paragraphs[0].content.count == typed.count - 2 * (mark == .bold || mark == .struck ? 2 : 1) + 1
            )
        }
        for typed in ["**b*", "2*3*", "a * b *", "**", "****", "~~ b~~", "`a", "x*y*"] {
            var (text, lists) = try open("<p>1</p><p><b>x</b></p>")
            _ = text.apply(text.replacing(TextPlace(0, 0), TextPlace(0, 1), with: typed), lists)
            #expect(text.sign(closedAt: TextPlace(0, typed.count)) == nil, "\(typed)")
        }
    }

    // MARK: Writing

    private func write(_ html: String, _ commands: [TextCommand], _ start: (Int, Int), _ end: (Int, Int)) throws -> (
        html: String, level: Int, isAnew: Bool
    ) {
        guard
            case .formatted(let original) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        var text = EditedText(original)
        let lists = NumberedLists(original)
        for command in commands {
            _ = text.apply(
                try #require(text.applying(command, to: TextSelection(TextPlace(start.0, start.1), TextPlace(end.0, end.1)), lists)),
                lists
            )
        }
        let result = try #require(HTMLWriter(html, shown: original)).write(text)
        return (result.html, result.level, result.isWrittenAnew)
    }

    /// The font and the size that the preview does not show stay with a word that only got another style.
    @Test func fontsStay() throws {
        let span = "<span style=\"font-family:Georgia;font-size:11pt\">"
        let page = "<p>\(span)one two</span></p><p>\(span)<b>three</b> <u>four</u></span></p>"
        var result = try write(page, [.mark(.bold)], (0, 4), (0, 7))
        #expect(
            result.level == 0 && result.html.contains("\(span)<strong>two</strong></span>") && result.html.contains("\(span)one </span>")
        )
        result = try write(page, [.mark(.bold)], (1, 0), (1, 5))
        #expect(result.level == 0 && result.html.contains("\(span)<b></b>three "))
        result = try write(page, [.mark(.underlined)], (1, 6), (1, 10))
        #expect(result.level == 0 && result.html.contains("four<u></u></span>") || result.html.contains("<u></u>four</span>"))
        result = try write(
            "<p><span style=\"font-family:Georgia;font-weight:700;color:#cc0000\">one</span></p>",
            [.mark(.bold), .color(FormattedText.RGB(0, 0, 1))],
            (0, 0),
            (0, 3)
        )
        #expect(
            result.level == 0 && result.html.contains("font-family:Georgia") && result.html.contains("color:#0000ff")
                && !result.html.contains("cc0000\">one")
        )
        result = try write(page, [.align(.right)], (0, 1), (0, 1))
        #expect(result.level == 0 && result.html.hasPrefix("<p style=\"text-align:right\">\(span)one two</span></p>"))
        result = try write(page, [.list(.dots)], (0, 0), (1, 10))
        #expect(!result.isAnew && result.html.components(separatedBy: "font-family:Georgia").count >= 3)
        result = try write(page, [.moveUp], (1, 0), (1, 0))
        #expect(!result.isAnew && result.html.components(separatedBy: "font-family:Georgia").count >= 3 && result.html.contains("three"))
        // A large text of a heading does not stay large in a usual paragraph.
        result = try write(
            "<h1><span style=\"font-family:Georgia;font-size:20pt\">Name</span></h1><p>\(span)one</span></p>",
            [.body],
            (0, 0),
            (0, 4)
        )
        #expect(!result.isAnew && result.html.contains("font-family:Georgia") && !result.html.contains("20pt"))
    }

    /// Many commands in a row on every page: no letter is lost, the levels fit each other, and the written page is read as the text.
    @Test(arguments: SamplePage.allCases, SeededRandom.seeds) func randomCommands(_ page: SamplePage, _ seed: Int) throws {
        let html = try page.html
        guard
            case .formatted(let original) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        let writer = try #require(HTMLWriter(html, shown: original))
        let lists = NumberedLists(original)
        let red = FormattedText.RGB(0.8, 0.1, 0.1)
        let yellow = FormattedText.RGB(1, 242 / 255, 161 / 255)
        let commands: [TextCommand] =
            TextMark.allCases.map { .mark($0) } + [
                .color(red), .color(nil), .highlight(yellow), .highlight(nil), .clear, .body, .heading(1), .heading(3), .quote, .code,
                .list(.dots), .list(.numbers), .list(.numbers), .list(.tasks), .noList, .indent, .indent, .outdent,
                .done, .align(.center), .align(.natural), .line, .moveUp, .moveDown
            ]
        var text = EditedText(original)
        var random = SeededRandom(state: UInt64(seed) &* 7_919)
        var steps: [String] = []
        var anew = 0
        var firstAnew = ""
        // A checkbox that was a letter may become a sign of a list.
        func letters(_ text: EditedText) -> [String: Int] {
            text.paragraphs.flatMap(\.content.runs).flatMap(\.text.unicodeScalars).filter { !["☐", "☑", " "].contains($0) }.reduce(into: [:]
            ) { $0[String($1), default: 0] += 1 }
        }
        for step in 1...30 {
            let start = Int.random(in: text.paragraphs.indices, using: &random)
            let end = min(start + [0, 0, 0, 1, 3].randomElement(using: &random)!, text.paragraphs.count - 1)
            func place(_ index: Int) -> TextPlace {
                let string = text.paragraphs[index].content.runs.map(\.text).joined()
                return TextPlace(index, string.prefix(Int.random(in: 0...string.count, using: &random)).utf16.count)
            }
            let selection = TextSelection(place(start), place(end))
            let command = commands.randomElement(using: &random)!
            let old = text
            guard let edit = text.applying(command, to: selection, lists) else { continue }
            steps.append("\(command) on \(selection.start)...\(selection.end)")
            _ = text.apply(edit, lists)
            let state: Comment = "\(page), seed \(seed), step \(step): \(steps.suffix(3))"
            #expect(letters(text) == letters(old), state)
            #expect(edit.cursor.letter <= text.paragraphs[edit.cursor.paragraph].content.count, state)
            // Nothing is changed twice, and the same place of the same letters is selected.
            if case .mark(let mark) = command {
                #expect(text.state(of: selection).marks.contains(mark) != old.state(of: selection).marks.contains(mark), state)
            }
            let result = writer.write(text)
            let wanted = text.paragraphs.map { Self.look($0.content) }
            let read = try HTMLReader.paragraphs(result.html).map(Self.look)
            if result.isWrittenAnew, anew == 0 { firstAnew = "step \(step): \(steps.suffix(1))" }
            if result.isWrittenAnew { anew += 1 }
            let isFound =
                read.count >= wanted.count && (0...(read.count - wanted.count)).contains { Array(read[$0..<($0 + wanted.count)]) == wanted }
            #expect(isFound, "\(state) \(zip(read, wanted).first { $0 != $1 }.map { "\($0)" } ?? "")")
            if !isFound { return }
        }
        #expect(anew == 0 || page == .broken, "\(page), seed \(seed): \(anew) times, \(firstAnew)")
    }

    private static func look(_ paragraph: FormattedText.Paragraph) -> String {
        "\(paragraph.markerKind == .dot ? "•" : paragraph.marker ?? "") \(paragraph.kind == .line) \(paragraph.kind == .code) \(paragraph.level) \(paragraph.quote) \(paragraph.cell.map { "\($0.row).\($0.column)" } ?? "") "
            + paragraph.runs.map(\.text).joined()
    }
}
