import Foundation
import Testing

@testable import TorbynaCore

/// Panels, folding blocks and statuses
struct TextBoxesTests {
    private static func read(_ html: String) throws -> FormattedText {
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        return text
    }

    /// `[info]` a panel, `[+]` a title, `[-]` under it, `{green:DONE}` a status
    private static func lines(_ paragraphs: [FormattedText.Paragraph], isRough: Bool = false) -> [String] {
        paragraphs.map { content in
            let box =
                switch content.box {
                case .panel(let panel)?: "[\(panel.rawValue)]"
                case .title?: "[+]"
                case .inside?: "[-]"
                case nil: ""
                }
            var kind = (isRough && content.markerKind == .dot ? "•" : content.marker).map { $0 + " " } ?? ""
            if case .heading = content.kind { kind += "#" }
            if content.kind == .code { kind += "=" }
            if content.kind == .line { kind += "---" }
            return (content.cell.map { "\($0.row).\($0.column):" } ?? "") + box + String(repeating: ">", count: content.quote) + kind
                + content.runs.map { run in
                    run.style.status.map { "{\($0.rawValue):\(run.text)}" } ?? (run.style.isBold && !isRough ? "*\(run.text)*" : run.text)
                }.joined()
        }
    }

    private static let confluence = """
        <h2>Plan</h2><div data-panel-type="warning" class="ak-editor-panel"><div class="ak-editor-panel__icon"></div><div class="ak-editor-panel__content"><p>Water the <strong>beds</strong></p><p>Twice</p></div></div><p>Tulips <span data-node-type="status" data-color="green" data-local-id="1">GROWS</span> here</p>
        """

    @Test func reading() throws {
        #expect(
            Self.lines(try Self.read(Self.confluence).paragraphs) == [
                "#Plan", "[warning]Water the *beds*", "[warning]Twice", "Tulips {green:GROWS} here"
            ]
        )
        let wiki =
            "<div class=\"confluence-information-macro confluence-information-macro-tip\"><span class=\"aui-icon confluence-information-macro-icon\"></span><div class=\"confluence-information-macro-body\"><p>Water</p></div></div><p><span class=\"status-macro aui-lozenge aui-lozenge-current\">WAITS</span></p>"
        #expect(Self.lines(try Self.read(wiki).paragraphs) == ["[success]Water", "{yellow:WAITS}"])
        let github =
            "<div class=\"markdown-alert markdown-alert-caution\" dir=\"auto\"><p class=\"markdown-alert-title\" dir=\"auto\"><svg></svg>Caution</p><p dir=\"auto\">Thorns</p></div><details><summary>Beds</summary><p>North</p><ul><li>tulips</li></ul></details><p>End</p>"
        #expect(
            Self.lines(try Self.read(github).paragraphs) == ["[error]Caution", "[error]Thorns", "[+]Beds", "[-]North", "[-]• tulips", "End"]
        )
        // A cell has a look of its own.
        #expect(
            Self.lines(
                try Self.read(
                    "<div data-panel-type=\"info\"><p>a</p><table><tr><td>b</td><td><span data-node-type=\"status\" data-color=\"odd\">c</span></td></tr></table></div>"
                ).paragraphs
            ) == ["[info]a", "0.0:b", "0.1:{neutral:c}"]
        )
    }

    /// Commands one after another, and what is read from the written page
    private func apply(_ html: String, _ commands: [TextCommand], _ start: (Int, Int), _ end: (Int, Int)? = nil) throws -> [String] {
        let original = try Self.read(html)
        let writer = try #require(HTMLWriter(html, shown: original))
        let lists = NumberedLists(original)
        var text = EditedText(original)
        var selection = TextSelection(TextPlace(start.0, start.1), TextPlace(end?.0 ?? start.0, end?.1 ?? start.1))
        for command in commands {
            guard let edit = text.applying(command, to: selection, lists) else { continue }
            _ = text.apply(edit, lists)
            selection = TextSelection(edit.start ?? edit.cursor, edit.cursor)
        }
        let result = Self.lines(text.paragraphs.map(\.content))
        let written = writer.write(text)
        #expect(try Self.lines(HTMLReader.paragraphs(written.html)) == result)
        #expect(try Self.lines(HTMLReader.paragraphs(HTMLWriter.whole(text).html)) == result)
        #expect(!written.isWrittenAnew)
        return result
    }

    private static let page = "<p>one two</p><p>three</p><ul><li>four</li></ul><p>five <b>six</b></p>"

    @Test func panels() throws {
        #expect(try apply(Self.page, [.panel(.info)], (0, 2)) == ["[info]one two", "three", "• four", "five *six*"])
        #expect(
            try apply(Self.page, [.panel(.info), .panel(.error)], (0, 2), (2, 1)) == [
                "[error]one two", "[error]three", "[error]• four", "five *six*"
            ]
        )
        #expect(try apply(Self.page, [.panel(.info), .panel(.info)], (0, 2), (2, 1)) == ["one two", "three", "• four", "five *six*"])
        #expect(try apply(Self.page, [.panel(.note), .heading(2)], (1, 0)) == ["one two", "[note]#three", "• four", "five *six*"])
        #expect(
            try apply(Self.confluence, [.panel(.info)], (1, 0)) == [
                "#Plan", "[info]Water the *beds*", "[warning]Twice", "Tulips {green:GROWS} here"
            ]
        )
        #expect(
            try apply(Self.confluence, [.panel(.warning)], (1, 0)) == ["#Plan", "Water the *beds*", "Twice", "Tulips {green:GROWS} here"]
        )
        #expect(try apply(Self.confluence, [.mark(.bold)], (2, 0), (2, 5))[2] == "[warning]*Twice*")
        #expect(try apply(Self.confluence, [.clear], (1, 0), (2, 5)) == ["#Plan", "Water the beds", "Twice", "Tulips {green:GROWS} here"])
        #expect(try apply(Self.confluence, [.clear], (1, 0))[1] == "[warning]Water the beds")
    }

    @Test func folding() throws {
        #expect(try apply(Self.page, [.fold], (0, 2), (2, 1)) == ["[+]one two", "[-]three", "[-]• four", "five *six*"])
        #expect(try apply(Self.page, [.fold], (0, 2)) == ["[+]one two", "[-]", "three", "• four", "five *six*"])
        #expect(try apply(Self.page, [.fold, .fold], (0, 2), (2, 1)) == ["one two", "three", "• four", "five *six*"])
        let text = EditedText(
            try Self.read("<details><summary>a</summary><p>b</p><p>c</p></details><details><summary>d</summary></details><p>e</p>")
        )
        #expect(text.box(at: 2) == 0..<3 && text.folded(under: 0) == 1..<3 && text.folded(under: 3) == nil && text.box(at: 4) == nil)
        // One block does not stand in the other one.
        #expect(text.applying(.panel(.info), to: TextSelection(TextPlace(1, 0), TextPlace(1, 0)), NumberedLists(.empty)) == nil)
    }

    @Test func statuses() throws {
        #expect(try apply(Self.page, [.status(.green)], (0, 5)) == ["one {green:two}", "three", "• four", "five *six*"])
        #expect(try apply(Self.page, [.status(.green), .status(.red)], (0, 5))[0] == "one {red:two}")
        #expect(try apply(Self.page, [.status(.green), .status(.green)], (0, 5))[0] == "one two")
        // Nothing of the old look stays, and nothing else can be added.
        #expect(try apply(Self.page, [.status(.blue), .mark(.italic), .color(.init(1, 0, 0))], (3, 5), (3, 8))[3] == "five {blue:six}")
        #expect(try apply(Self.confluence, [.status(.purple)], (3, 9))[3] == "Tulips {purple:GROWS} here")
        #expect(try apply(Self.confluence, [.status(nil)], (3, 9))[3] == "Tulips GROWS here")
        #expect(try apply("<p><b>a</b> - b</p>", [.status(.blue)], (0, 2)) == ["*a* - b"])
        let text = EditedText(try Self.read(Self.confluence))
        #expect(
            text.style(at: TextPlace(3, 12)).status == nil && text.style(at: TextPlace(3, 7)).status == nil
                && text.style(at: TextPlace(3, 9)).status == .green
        )
        #expect(text.state(of: TextSelection(TextPlace(3, 12), TextPlace(3, 12))).status == .green)
    }

    private func press(_ html: String, _ make: (EditedText, NumberedLists) -> ParagraphEdit?) throws -> [String] {
        let original = try Self.read(html)
        let lists = NumberedLists(original)
        var text = EditedText(original)
        if let edit = make(text, lists) { _ = text.apply(edit, lists) }
        let result = Self.lines(text.paragraphs.map(\.content))
        #expect(try Self.lines(HTMLReader.paragraphs(try #require(HTMLWriter(html, shown: original)).write(text).html)) == result)
        return result
    }

    private func backspace(_ html: String, _ index: Int) throws -> [String] {
        try press(html) { if case .edit(let edit) = $0.deletingBackward(at: TextPlace(index, 0), $1) { edit } else { nil } }
    }

    @Test func keys() throws {
        let panel = "<p>x</p><div data-panel-type=\"info\"><p>a</p><p>b</p></div><p>c</p>"
        let fold = "<details><summary>a</summary><p>b</p></details><p>c</p>"
        #expect(try press(panel) { $0.newLine(at: TextPlace(2, 1), $1) } == ["x", "[info]a", "[info]b", "[info]", "c"])
        #expect(
            try press("<div data-panel-type=\"info\"><p>a</p><p><br></p></div><p>c</p>") { $0.newLine(at: TextPlace(1, 0), $1) } == [
                "[info]a", "", "c"
            ]
        )
        #expect(try backspace(panel, 1) == ["x", "a", "b", "c"])
        #expect(try backspace(panel, 2) == ["x", "[info]ab", "c"])
        #expect(try backspace(panel, 3) == ["x", "[info]a", "[info]bc"])
        #expect(try press(fold) { $0.newLine(at: TextPlace(0, 1), $1) } == ["[+]a", "[-]", "[-]b", "c"])
        #expect(try press(fold) { $0.newLine(at: TextPlace(0, 0), $1) } == ["[+]", "[-]a", "[-]b", "c"])
        #expect(
            try press(fold) { text, _ in text.replacing(TextPlace(0, 1), TextPlace(0, 1), with: "1\n2\n3") } == [
                "[+]a1", "[-]2", "[-]3", "[-]b", "c"
            ]
        )
        #expect(try backspace(fold, 0) == ["a", "b", "c"])
        #expect(
            try press(panel) { $0.applying(.moveUp, to: TextSelection(TextPlace(3, 0), TextPlace(3, 0)), $1) } == [
                "x", "[info]a", "[info]c", "[info]b"
            ]
        )
        #expect(
            try press(panel) { $0.applying(.moveUp, to: TextSelection(TextPlace(1, 0), TextPlace(1, 0)), $1) } == ["a", "x", "[info]b", "c"]
        )
        #expect(
            try press(panel) { $0.applying(.moveUp, to: TextSelection(TextPlace(1, 0), TextPlace(2, 1)), $1) } == [
                "[info]a", "[info]b", "x", "c"
            ]
        )
        #expect(
            try press(fold) { $0.applying(.moveDown, to: TextSelection(TextPlace(0, 0), TextPlace(0, 0)), $1) } == ["c", "[+]a", "[-]b"]
        )
        #expect(
            try press(fold) { $0.applying(.line, to: TextSelection(TextPlace(0, 0), TextPlace(0, 0)), $1) } == [
                "[+]a", "[-]---", "[-]b", "c"
            ]
        )
    }

    @Test func pasting() throws {
        let panel = "<div data-panel-type=\"info\"><p>a</p><p>b</p></div><p>c</p>"
        func paste(_ html: String, _ index: Int, _ letter: Int) throws -> [String] {
            let other = try Self.read(html)
            let place = TextPlace(index, letter)
            return try press(panel) { $0.inserting(other, place, place, $1)?.edit }
        }
        #expect(try paste("<p><b>x</b></p><p>y</p>", 0, 1) == ["[info]a*x*", "[info]y", "[info]b", "c"])
        #expect(try paste(panel, 2, 1) == ["[info]a", "[info]b", "c", "[info]a", "[info]b", "c"])
        #expect(try paste("<details><summary>x</summary><p>y</p></details>", 1, 1) == ["[info]a", "[info]bx", "[info]y", "c"])
        let part = EditedText(try Self.read("<details><summary>x</summary><p>y</p><p>z</p></details>")).part(
            TextSelection(TextPlace(1, 0), TextPlace(2, 1))
        )
        #expect(Self.lines(part.paragraphs.map(\.content)) == ["y", "z"])
    }

    @Test func markdown() throws {
        let html =
            "<p>x</p><div data-panel-type=\"warning\"><p>a <b>b</b></p><ul><li>c</li></ul></div><details><summary>d</summary><p>e</p></details>"
        let markdown = MarkdownWriter.write(try Self.read(html).paragraphs)
        #expect(markdown == "x\n\n> [!WARNING]\n> a **b**\n>\n> - c\n\nd\n\ne")
        #expect(Self.lines(try #require(MarkdownReader.read(markdown)).paragraphs) == ["x", "[warning]a *b*", "[warning]• c", "d", "e"])
        #expect(
            Self.lines(try #require(MarkdownReader.read("> [!NOTE]\n> one\n> two\n\n> [!odd] three")).paragraphs) == [
                "[info]one two", ">[!odd] three"
            ]
        )
    }

    /// Drafts from before have none of it.
    @Test func oldDraftsAreRead() throws {
        let paragraph = try Self.read("<p><b>a</b></p>").paragraphs[0]
        let data = try JSONEncoder().encode(paragraph)
        #expect(!String(decoding: data, as: UTF8.self).contains("box") && !String(decoding: data, as: UTF8.self).contains("status"))
        #expect(try JSONDecoder().decode(FormattedText.Paragraph.self, from: data) == paragraph)
        for paragraph in try Self.read(Self.confluence).paragraphs {
            #expect(try JSONDecoder().decode(FormattedText.Paragraph.self, from: JSONEncoder().encode(paragraph)).box == paragraph.box)
        }
    }

    /// Everything mixed on every page: no letter is lost, and the page is read as the text.
    @Test(arguments: SamplePage.allCases, SeededRandom.seeds) func randomBlocks(_ page: SamplePage, _ seed: Int) throws {
        let html = try page.html
        let original = try Self.read(html)
        let writer = try #require(HTMLWriter(html, shown: original))
        let lists = NumberedLists(original)
        let commands: [TextCommand] = [
            .panel(.info), .panel(.success), .panel(nil), .fold, .fold, .status(.red), .status(.green), .status(nil), .heading(2), .body,
            .quote, .code, .list(.dots), .list(.numbers), .indent, .clear, .line, .moveUp, .moveDown, .moveUp, .moveDown, .mark(.bold),
            .insertTable
        ]
        var text = EditedText(original)
        var random = SeededRandom(state: UInt64(seed) &* 32_452_843)
        var steps: [String] = []
        func letters(_ text: EditedText) -> [String: Int] {
            text.paragraphs.flatMap(\.content.runs).flatMap(\.text.unicodeScalars).filter { !["☐", "☑", " ", "\t"].contains($0) }.reduce(
                into: [:]) { $0[String($1), default: 0] += 1 }
        }
        func place(_ index: Int) -> TextPlace {
            TextPlace(
                index,
                text.paragraphs[index].content.runs.map(\.text).joined().prefix(Int.random(in: 0...60, using: &random)).utf16.count
            )
        }
        for step in 1...30 {
            let first = Int.random(in: text.paragraphs.indices, using: &random)
            let start = place(first)
            let old = text
            let selection = TextSelection(
                start,
                Bool.random(using: &random) ? start : place(min(first + Int.random(in: 0...3, using: &random), text.paragraphs.count - 1))
            )
            var edit: ParagraphEdit?
            switch Int.random(in: 0..<10, using: &random) {
            case 0:
                edit = text.newLine(at: start, lists)
                steps.append("new line at \(start)")
            case 1:
                if case .edit(let new) = text.deletingBackward(at: TextPlace(first, 0), lists) { edit = new }
                steps.append("backspace at \(first)")
            default:
                let command = commands.randomElement(using: &random)!
                edit = text.applying(command, to: selection, lists)
                steps.append("\(command) on \(selection.start)...\(selection.end)")
            }
            guard let edit else { continue }
            _ = text.apply(edit, lists)
            let state: Comment = "\(page), seed \(seed), step \(step): \(steps.suffix(4))"
            #expect(letters(text) == letters(old), state)
            #expect(
                text.paragraphs.indices.contains(edit.cursor.paragraph)
                    && edit.cursor.letter <= text.paragraphs[edit.cursor.paragraph].content.count,
                state
            )
            let result = writer.write(text)
            let wanted = Self.lines(text.paragraphs.map(\.content), isRough: true)
            let read = try Self.lines(HTMLReader.paragraphs(result.html), isRough: true)
            let isFound =
                read.count >= wanted.count && (0...(read.count - wanted.count)).contains { Array(read[$0..<($0 + wanted.count)]) == wanted }
            #expect(isFound, "\(state) \(zip(read, wanted).first { $0 != $1 }.map { "\($0)" } ?? "")")
            #expect(!result.isWrittenAnew || page == .broken, state)
            if !isFound { return }
        }
    }
}
