import Foundation
import Testing

@testable import TorbynaCore

/// Copying a part of a formatted text, pasting with styles, and links
struct FormattedPastingTests {
    private static func read(_ html: String) throws -> FormattedText {
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        return text
    }
    private static let page = "<h1>Name</h1><p>one two</p><ul><li>a</li><li>b</li></ul><p>end</p>"
    private static let table = "<table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr><tr><td>3</td><td>4</td></tr></table>"

    /// `|` in the result is the cursor.
    private func insert(_ new: String, into html: String, _ start: (Int, Int), _ end: (Int, Int)? = nil) throws -> [String] {
        let original = try Self.read(html)
        let lists = NumberedLists(original)
        var text = EditedText(original)
        let new = try Self.read(new)
        let insertion = try #require(
            text.inserting(new, TextPlace(start.0, start.1), TextPlace(end?.0 ?? start.0, end?.1 ?? start.1), lists)
        )
        _ = text.apply(insertion.edit, lists)
        let place = insertion.edit.cursor
        text.paragraphs[place.paragraph].content = .init(
            like: text.paragraphs[place.paragraph].content,
            runs: text.paragraphs[place.paragraph].runs(0..<place.letter) + [.init("|", style: .init())]
                + text.paragraphs[place.paragraph].runs(place.letter..<text.paragraphs[place.paragraph].content.count)
        )
        return FormattedStylingTests.lines(text)
    }

    @Test func words() throws {
        #expect(try insert("<p><b>x</b> y</p>", into: Self.page, (1, 3)) == ["#Name", "one*x* y| two", "• a", "• b", "end"])
        #expect(try insert("<p><b>x</b> y</p>", into: Self.page, (0, 1), (0, 3)) == ["#Nx y|e", "one two", "• a", "• b", "end"])
        // One heading or one item inside of a text is only its letters.
        #expect(try insert("<h2>x</h2>", into: Self.page, (2, 1)) == ["#Name", "one two", "• ax|", "• b", "end"])
        #expect(try insert("<ul><li>x</li></ul>", into: Self.page, (4, 0)) == ["#Name", "one two", "• a", "• b", "x|end"])
        // In an empty paragraph it keeps its look.
        #expect(try insert("<h2>x</h2>", into: "<p><b>a</b></p><p><br></p><p>b</p>", (1, 0)) == ["*a*", "##x|", "b"])
        #expect(try insert("<p><b>x</b></p>", into: Self.page, (0, 0), (4, 3)) == ["#x|"])
    }

    @Test func paragraphs() throws {
        #expect(try insert("<p>x</p><p><b>y</b></p>", into: Self.page, (1, 3)) == ["#Name", "onex", "*y*| two", "• a", "• b", "end"])
        #expect(try insert("<h2>x</h2><p>y</p>", into: Self.page, (1, 3)) == ["#Name", "one", "##x", "y| two", "• a", "• b", "end"])
        #expect(try insert("<h2>x</h2><p>y</p>", into: Self.page, (1, 0)) == ["#Name", "##x", "y|one two", "• a", "• b", "end"])
        #expect(try insert("<h2>x</h2><p>y</p>", into: Self.page, (0, 0), (4, 3)) == ["##x", "y|"])
        #expect(try insert("<h2>x</h2><p>y</p>", into: Self.page, (0, 2), (4, 1)) == ["#Na", "##x", "y|nd"])
        #expect(
            try insert("<p><b>x</b></p><pre>y\nz</pre>", into: Self.page, (1, 7)) == [
                "#Name", "one two*x*", "=y", "=z|", "• a", "• b", "end"
            ]
        )
        #expect(try insert("<p><b>x</b></p><hr>", into: Self.page, (4, 3)) == ["#Name", "one two", "• a", "• b", "end*x*", "---", "|"])
    }

    @Test func lists() throws {
        #expect(
            try insert("<ul><li>x<ul><li>y</li></ul></li></ul>", into: Self.page, (2, 1)) == [
                "#Name", "one two", "• a", "• x", "  ◦ y|", "• b", "end"
            ]
        )
        // Pasted lines are items, like without styles.
        #expect(try insert("<p><b>x</b></p><p>y</p>", into: Self.page, (2, 1)) == ["#Name", "one two", "• a*x*", "• y|", "• b", "end"])
        let numbers = "<ol><li>a</li><li>b</li></ol><p>c</p>"
        #expect(try insert("<ol start=\"7\"><li>x</li><li>y</li></ol>", into: numbers, (0, 1)) == ["1. a", "2. x", "3. y|", "4. b", "c"])
        #expect(try insert("<ol start=\"7\"><li>x</li><li>y</li></ol>", into: numbers, (2, 0)) == ["1. a", "2. b", "7. x", "8. y|c"])
        #expect(
            try insert("<ul><li>x</li><li>y</li></ul>", into: "<ul><li>a<ul><li>b</li></ul></li></ul>", (1, 1)) == [
                "• a", "  ◦ b", "  • x", "  • y|"
            ]
        )
    }

    @Test func tables() throws {
        #expect(
            try insert(Self.table, into: Self.page, (1, 3)) == [
                "#Name", "one", "0.0:A", "0.1:B", "1.0:1", "1.1:2", "2.0:3", "2.1:4|", " two", "• a", "• b", "end"
            ]
        )
        #expect(try insert(Self.table, into: Self.page, (4, 3)).suffix(2) == ["2.1:4|", ""])
        // Over cells it goes cell by cell, see `TableEditingTests`. Together with a text its rows become lines.
        #expect(
            try insert(Self.table, into: Self.table, (2, 1)) == ["0.0:A", "0.1:B", "1.0:A", "1.1:B", "2.0:1", "2.1:2", "3.0:3", "3.1:4|"]
        )
        #expect(
            try insert("<p>x</p>" + Self.table, into: Self.table, (2, 1)) == [
                "0.0:A", "0.1:B", "1.0:1x", "1.0:A  B", "1.0:1  2", "1.0:3  4|", "1.1:2", "2.0:3", "2.1:4"
            ]
        )
        #expect(
            try insert("<p><b>x</b></p><ul><li>y</li></ul>", into: Self.table, (3, 0)) == [
                "0.0:A", "0.1:B", "1.0:1", "1.1:*x*", "1.1:• y|2", "2.0:3", "2.1:4"
            ]
        )
        // Between two tables there is always a text.
        let two = Self.table + "<p>x</p>" + Self.table
        #expect(
            try insert(Self.table, into: two, (6, 0), (6, 1)).filter { $0.isEmpty || $0 == "0.0:A" } == ["0.0:A", "", "0.0:A", "", "0.0:A"]
        )
    }

    @Test func largeOnesAreRefused() throws {
        let text = EditedText(try Self.read(Self.page))
        let lists = NumberedLists(.empty)
        let place = TextPlace(1, 0)
        #expect(text.inserting(try Self.read("<p><b>" + String(repeating: "a", count: 59_995) + "</b></p>"), place, place, lists) == nil)
        #expect(text.inserting(try Self.read(String(repeating: "<p><b>a</b></p>", count: 2_999)), place, place, lists) == nil)
    }

    // MARK: Parts

    private func part(_ html: String, _ start: (Int, Int), _ end: (Int, Int)) throws -> EditedText {
        EditedText(try Self.read(html)).part(TextSelection(TextPlace(start.0, start.1), TextPlace(end.0, end.1)))
    }

    @Test func parts() throws {
        #expect(FormattedStylingTests.lines(try part(Self.page, (0, 1), (0, 3))) == ["am"])
        #expect(FormattedStylingTests.lines(try part(Self.page, (0, 1), (3, 0))) == ["#ame", "one two", "• a"])
        #expect(FormattedStylingTests.lines(try part(Self.table, (2, 0), (2, 1))) == ["1"])
        #expect(FormattedStylingTests.lines(try part(Self.table, (1, 0), (2, 1))) == ["0.0:", "0.1:B", "1.0:1", "1.1:"])
        #expect(FormattedStylingTests.lines(try part(Self.table, (2, 0), (3, 1))) == ["0.0:1", "0.1:2"])
        let formats = try part("<p>a <a href=\"https://example.com/x\"><b>b</b></a> c</p>", (0, 1), (0, 4)).formats
        let html = String(decoding: try #require(formats.formats?.items[0].first { $0.type == "public.html" }?.data), as: UTF8.self)
        #expect(
            formats.text == " b " && html.contains("<a href=\"https://example.com/x\"><strong>b</strong></a>")
                && formats.formats?.items[0].count == 2
        )
        #expect(try part(Self.page, (1, 0), (1, 3)).formats.formats == nil)
        // A tall cell from above leaves a hole, which must not move the others.
        let tall = "<table><tr><td rowspan=\"3\">A</td><td>B</td></tr><tr><td>C</td></tr><tr><td>D</td></tr></table>"
        #expect(FormattedStylingTests.lines(try part(tall, (2, 0), (3, 1))) == ["0.0:", "0.1:C", "1.0:", "1.1:D"])
    }

    /// Parts of every page are pasted into every other one. No letter is lost, and the result can be written and saved.
    @Test(arguments: SamplePage.allCases, SeededRandom.seeds) func randomPastes(_ page: SamplePage, _ seed: Int) throws {
        let html = try page.html
        let original = try Self.read(html)
        let others = try SamplePage.allCases.map { EditedText(try Self.read(try $0.html)) }
        let writer = try #require(HTMLWriter(html, shown: original))
        let lists = NumberedLists(original)
        var text = EditedText(original)
        var random = SeededRandom(state: UInt64(seed) &* 15_485_863)
        var steps: [String] = []
        func letters(_ text: some Sequence<EditedText.Paragraph>) -> String {
            text.flatMap(\.content.runs).map(\.text).joined().filter { !$0.isWhitespace }
        }
        func selection(_ text: EditedText, most: Int) -> TextSelection {
            func place(_ index: Int) -> TextPlace {
                let string = text.paragraphs[index].content.runs.map(\.text).joined()
                return TextPlace(index, string.prefix(Int.random(in: 0...string.count, using: &random)).utf16.count)
            }
            let start = Int.random(in: text.paragraphs.indices, using: &random)
            return TextSelection(place(start), place(min(start + Int.random(in: 0...most, using: &random), text.paragraphs.count - 1)))
        }
        for step in 1...10 {
            let other = others.randomElement(using: &random)!
            let part = other.part(selection(other, most: 12))
            let over = selection(text, most: Bool.random(using: &random) ? 0 : 3)
            guard !part.paragraphs.isEmpty, let insertion = text.inserting(part.formatted, over.start, over.end, lists) else { continue }
            steps.append("\(part.paragraphs.count) paragraphs over \(over.start)...\(over.end)")
            // A table over cells takes their place, see `TableEditingTests`.
            let isSpread = text.spreading(part.formatted, over, lists) != nil
            let deleted = text.replacing(over.start, over.end, with: "")
            var without = text
            if !over.isEmpty { _ = without.apply(deleted, lists) }
            _ = text.apply(insertion.edit, lists)
            text.add(insertion.embedded)
            let state: Comment = "\(page), seed \(seed), step \(step): \(steps.suffix(2))"
            #expect(isSpread || letters(text.paragraphs).count == letters(without.paragraphs).count + letters(part.paragraphs).count, state)
            let cursor = insertion.edit.cursor
            #expect(
                text.paragraphs.indices.contains(cursor.paragraph) && cursor.letter <= text.paragraphs[cursor.paragraph].content.count,
                state
            )
            for (first, second) in zip(text.paragraphs, text.paragraphs.dropFirst()) {
                if let one = first.content.cell, let two = second.content.cell {
                    #expect(one.table != two.table || (one.row, one.column) <= (two.row, two.column), state)
                }
            }
            // What is written is read as the same letters in the same cells.
            let result = writer.write(text)
            let read = try HTMLReader.paragraphs(result.html)
            #expect(letters(read.map { .init($0, origin: nil) }) == letters(text.paragraphs), state)
            #expect(
                Set(read.compactMap { $0.cell?.table }).count == Set(text.paragraphs.compactMap { $0.content.cell?.table }).count,
                state
            )
            let saved = try JSONDecoder().decode(
                SavedDraft.self,
                from: JSONEncoder().encode(SavedDraft(ItemDraft(.styled(text, original: original))))
            )
            guard case .styled(let again, _)? = saved.draft(original.embedded)?.content else {
                Issue.record(state)
                return
            }
            #expect(
                again == text
                    && Set(again.formatted.pictures.compactMap(\.key)).isSubset(of: Set(text.formatted.pictures.compactMap(\.key))),
                state
            )
        }
    }

    @Test func pastedPictures() throws {
        let file = Self.picture()
        let other = try Self.read("<p>a <img src=\"\(PictureDecoder.address(file))\" alt=\"dot\"> <b>b</b></p>")
        let html = "<p style=\"font-family:Georgia\">one <b>two</b></p>"
        let original = try Self.read(html)
        var text = EditedText(original)
        let insertion = try #require(text.inserting(other, TextPlace(0, 3), TextPlace(0, 3), .init(original)))
        _ = text.apply(insertion.edit, .init(original))
        text.add(insertion.embedded)
        let result = try #require(HTMLWriter(html, shown: original)).write(text)
        #expect(result.html.contains("Georgia") && result.html.contains(file.base64EncodedString()) && !result.isWrittenAnew)
        // A restart does not lose it.
        let saved = try JSONDecoder().decode(
            SavedDraft.self,
            from: JSONEncoder().encode(SavedDraft(ItemDraft(.styled(text, original: original))))
        )
        guard case .styled(let again, _)? = saved.draft([:])?.content else { throw CocoaError(.formatting) }
        #expect(again == text && again.embedded.values.first?.data == file)
        #expect(
            EditedText(FormattedText.picture(file, name: "dot.png")!).formats.formats?.items[0].first.map {
                String(decoding: $0.data, as: UTF8.self).contains("data:image/png")
            } == true
        )
    }

    private static func picture() -> Data {
        Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
    }

    // MARK: Links

    @Test func links() throws {
        func run(_ html: String, _ start: (Int, Int), _ end: (Int, Int)? = nil, to address: String?) throws -> [String] {
            let original = try Self.read(html)
            let lists = NumberedLists(original)
            var text = EditedText(original)
            let place = try #require(
                text.linkPlace(TextSelection(TextPlace(start.0, start.1), TextPlace(end?.0 ?? start.0, end?.1 ?? start.1)))
            )
            if let edit = text.linking(place, to: address) { _ = text.apply(edit, lists) }
            return [place.address ?? "-"]
                + text.paragraphs.map { $0.content.runs.map { ($0.style.link.map { "[\($0)]" } ?? "") + $0.text }.joined(separator: "/") }
        }
        let page =
            "<p>one <b>two</b> three</p><p>see <a href=\"https://u.co\" style=\"color:#0000ee;text-decoration:underline\">the <b>page</b></a> now</p><pre>code</pre>"
        #expect(try run(page, (0, 5), to: "x") == ["-", "one /[x]two/ three", "see /[https://u.co]the /[https://u.co]page/ now", "code"])
        #expect(try run(page, (0, 2), (0, 5), to: "x")[1] == "on/[x]e /[x]t/wo/ three")
        // The whole link, wherever in it the cursor is
        for letter in [4, 6, 12] { #expect(try run(page, (1, letter), to: "x")[2] == "see /[x]the /[x]page/ now") }
        #expect(try run(page, (1, 6), to: "x")[0] == "https://u.co")
        #expect(try run(page, (1, 5), (1, 7), to: nil)[2] == "see the /page/ now")
        #expect(
            try run(page, (0, 0), (2, 4), to: "x") == [
                "https://u.co", "[x]one /[x]two/[x] three", "[x]see /[x]the /[x]page/[x] now", "code"
            ]
        )
        #expect(EditedText(try Self.read(page)).linkPlace(TextSelection(TextPlace(2, 1), TextPlace(2, 1))) == nil)
        // Without a word the address itself is written.
        #expect(try run("<p><b>a</b> - b</p>", (0, 2), to: "https://example.com")[1] == "a/ /[https://example.com]https://example.com/- b")
        #expect(try run("<p><b>a</b></p><p><br></p>", (0, 1), to: "x")[1] == "[x]a")
        let text = EditedText(try Self.read(page))
        #expect(
            text.takesLink(TextSelection(TextPlace(0, 0), TextPlace(0, 3)))
                && !text.takesLink(TextSelection(TextPlace(0, 1), TextPlace(0, 1)))
                && !text.takesLink(TextSelection(TextPlace(2, 0), TextPlace(2, 4)))
        )
    }

    /// The document around a new link stays as it was.
    @Test func linksInTheirPlace() throws {
        let html = "<p style=\"font-family:Georgia\">one two <a class=\"k\" href=\"https://example.com/a\">three</a></p>"
        let original = try Self.read(html)
        let writer = try #require(HTMLWriter(html, shown: original))
        var text = EditedText(original)
        for (letter, address) in [(5, "https://example.com/b" as String?), (10, "https://example.com/c"), (10, nil)] {
            let place = try #require(text.linkPlace(TextSelection(TextPlace(0, letter), TextPlace(0, letter))))
            _ = text.apply(try #require(text.linking(place, to: address)), .init(original))
            let result = writer.write(text)
            #expect(
                result.html.contains("font-family:Georgia") && !result.isWrittenAnew
                    && address.map(result.html.contains) ?? !result.html.contains("/a\"")
            )
        }
    }

    @Test func markdownIsOffered() {
        #expect(TextConversion.offered(for: "# Plan\n\n- [ ] one\n- **two**") == .formatMarkdown)
        #expect(
            TextConversion.offered(for: "just words - and more") == nil && TextConversion.offered(for: "# Plan") == nil
                && TextConversion.offered(for: "# Plan", isMarkdown: true) == .formatMarkdown
        )
        guard case .styled(let text)? = TextConversion.formatMarkdown.result(of: "# Plan\n\n- one") else {
            Issue.record("Not formatted")
            return
        }
        #expect(FormattedStylingTests.lines(EditedText(text)) == ["#Plan", "• one"])
    }
}
