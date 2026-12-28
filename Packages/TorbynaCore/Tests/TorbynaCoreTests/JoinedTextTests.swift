import AppKit
import Foundation
import Testing

@testable import TorbynaCore

/// Several made-up texts as one.
struct JoinedTextTests {
    private func page(_ html: String) -> ClipFormats? { ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]]) }
    private func html(_ joined: JoinedText) throws -> String {
        let entries = try #require(joined.formats?.items.first)
        #expect(entries.map(\.type) == ["public.html", "public.utf8-plain-text"] && entries.last?.data == Data(joined.text.utf8))
        return String(decoding: try #require(entries.first).data, as: UTF8.self).replacingOccurrences(
            of: "<meta charset=\"utf-8\">",
            with: ""
        )
    }
    private func paragraphs(_ joined: JoinedText) throws -> [FormattedText.Paragraph] {
        guard case .formatted(let text) = joined.reading() else { throw CocoaError(.fileReadCorruptFile) }
        return text.paragraphs
    }

    @Test(arguments: [
        (ClipSeparator.newLine, "one\ntwo\n\nthree\r\nfour"), (.blankLine, "one\n\ntwo\n\nthree\r\n\nfour"),
        (.space, "one two\n\nthree\r\nfour"), (.comma, "one, two\n\n, three\r\n, four")
    ])
    func separators(_ separator: ClipSeparator, _ text: String) {
        let joined = JoinedText([.init("one"), .init("two\n\n"), .init("three\r\n"), .init("four")], separator: separator)
        #expect(joined.text.isExactly(text) && joined.formats == nil && joined.reading() == .plain)
        let string = joined.text as NSString
        #expect(joined.starts.map { string.substring(from: $0).prefix(2) } == ["on", "tw", "th", "fo"])
    }

    @Test func textsStayExact() {
        let texts = ["  a\t", "\tб\u{A0}", "e\u{301} 👩‍👩‍👧", "", "\r\nend\n"]
        let joined = JoinedText(texts.map { .init($0) }, separator: .comma)
        #expect(joined.text.isExactly("  a\t, \tб\u{A0}, e\u{301} 👩‍👩‍👧, \r\nend\n"))
        #expect(joined.starts[3] == joined.starts[4] - 2 || joined.starts[3] <= joined.starts[4])
        #expect(JoinedText([], separator: .newLine).text.isEmpty && JoinedText([.init(""), .init("")], separator: .newLine).text.isEmpty)
        // One text is itself.
        #expect(JoinedText([.init("a\n")], separator: .blankLine).text.isExactly("a\n"))
    }

    @Test func passwordsKeepTheirPlaces() {
        let joined = JoinedText(
            [.init("hello"), .init("password: Qx7!vB2#mK9z"), .init("first line\nsecond", isConcealed: true)],
            separator: .newLine
        )
        let string = joined.text as NSString
        #expect(joined.secrets.map(string.substring) == ["Qx7!vB2#mK9z", "first line", "second"])
    }

    @Test func formattingOfAllParts() throws {
        let joined = JoinedText(
            [
                .init(
                    "Plan\nfirst",
                    formats: page("<html><head><title>x</title></head><body><h1>Plan</h1><ul><li>first</ul></body></html>")
                ), .init("a < b & c"),
                .init("https://example.org/?a=1&b=2"), .init("if x {\n    y\n}", isCode: true),
                .init("see bold", formats: page("see <b>bold"))
            ],
            separator: .newLine
        )
        #expect(
            try html(joined) == """
                <div><h1>Plan</h1><ul><li>first</li></ul></div><div>a &lt; b &amp; c</div><div><a href="https://example.org/?a=1&amp;b=2">https://example.org/?a=1&amp;b=2</a></div>\
                <div><pre>if x {\n    y\n}</pre></div><div>see <b>bold</b></div>
                """
        )
        let shown = try paragraphs(joined)
        #expect(shown.map(\.part) == [0, nil, 1, 2, 3, nil, nil, 4])
        #expect(shown.map(\.kind) == [.heading(1), .body, .body, .body, .code, .code, .code, .body])
        // An open tag of one part does not reach the next one.
        #expect(shown.last?.runs.map(\.style.isBold) == [false, true])
        #expect(shown[1].marker == "•" && shown[3].runs.first?.style.link != nil)
    }

    @Test func blankLineAndOneLine() throws {
        let parts: [JoinedText.Part] = [
            .init("one", formats: page("<p>one</p><br class=\"Apple-interchange-newline\">")),
            .init("two", formats: page("<div><i>two</i></div>"))
        ]
        #expect(
            try html(JoinedText(parts, separator: .blankLine)) == "<div><p>one</p></div><div><br></div><div><div><i>two</i></div></div>"
        )
        #expect(try paragraphs(JoinedText(parts, separator: .blankLine)).map(\.part) == [0, nil, 1])
        #expect(try html(JoinedText(parts, separator: .comma)) == "one, <i>two</i>")
        #expect(try html(JoinedText(parts, separator: .space)) == "one <i>two</i>")
        // A table is never put into a line: its cells would grow together. The text stays.
        let table = JoinedText(
            [.init("a\tb", formats: page("<table><tr><td>a<td>b</table>")), .init("two", formats: page("<i>two</i>"))],
            separator: .comma
        )
        #expect(try html(table) == "<span style=\"white-space: pre-wrap\">a\tb</span>, <i>two</i>")
        // A text with several lines keeps its blocks.
        let lines = JoinedText(
            [.init("a\nb", formats: page("<p>a</p><p>b</p>")), .init("two", formats: page("<i>two</i>"))],
            separator: .comma
        )
        #expect(try html(lines) == "<p>a</p><p>b</p>, <i>two</i>")
    }

    /// Two documents may give one name to different styles.
    @Test func stylesDoNotMix() throws {
        let first = "<style>.x, td {color: red} p.x {font-weight: bold} a:hover {color: blue}</style><p class=x style='margin: 0'>one</p>"
        let second = "<style><!-- .x {color: green} --></style><p class=\"x y\">two</p>"
        let joined = JoinedText(
            [
                .init("one", formats: page(first)), .init("two", formats: page(second)),
                .init("three", formats: page("<b class=x>three</b>"))
            ],
            separator: .newLine
        )
        #expect(
            try html(joined) == """
                <div><p style="color: red; font-weight: bold; margin: 0">one</p></div><div><p style="color: green">two</p></div><div><b class="x">three</b></div>
                """
        )
    }

    @Test func brokenAndDangerousTags() throws {
        let source = """
            <!DOCTYPE html><!-- c --><p onclick="run()">a<p>b</i></p></p><a href="javascript:run()">c</a><script>run()</script><img src="file:///tmp/x.png"><img src="https://example.org/i.png" alt='"q"'>\
            <table><tr><td>1<td>2<tr><td>3</table><b><i>d</b>e</i>
            """
        let joined = JoinedText([.init("a b c 1 2 3 d e", formats: page(source)), .init("x")], separator: .newLine)
        #expect(
            try html(joined) == """
                <div><p>a</p><p>b</p><a>c</a><img alt="&quot;q&quot;" src="https://example.org/i.png"><table><tr><td>1</td><td>2</td></tr><tr><td>3</td></tr></table><b><i>d</i></b>e</div><div>x</div>
                """
        )
    }

    @Test func unsafeAddresses() throws {
        let source =
            "<a href=\"java\nscript:run()\">a</a><a href=\"&#1;javascript:run()\">b</a><button formaction=\"vbscript:run\">c</button><a href=\"file:///tmp/a\">d</a><img src=\"data:image/png;base64,AAAA\">"
        #expect(
            try html(JoinedText([.init("a b c d", formats: page(source)), .init("x")], separator: .newLine))
                == "<div><a>a</a><a>b</a><button>c</button><a href=\"file:///tmp/a\">d</a><img src=\"data:image/png;base64,AAAA\"></div><div>x</div>"
        )
    }

    @Test func richTextAndUselessFormats() throws {
        let text = NSMutableAttributedString(string: "Bold and plain", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        text.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 12), range: NSRange(location: 0, length: 4))
        let data = try text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        let rich = ClipFormats([[.init(type: "public.rtf", data: data)]])
        let shown = try paragraphs(JoinedText([.init("Bold and plain", formats: rich), .init("two")], separator: .newLine))
        #expect(
            shown.count == 2 && shown[0].runs.first?.style.isBold == true && shown[0].runs.last?.style.isBold == false && shown[1].part == 1
        )
        // The data of an app that nobody else can read, and a page with something else than the text
        let own = ClipFormats([[.init(type: "com.example.data", data: Data([1]))]])
        #expect(JoinedText([.init("a", formats: own), .init("b")], separator: .newLine).formats == nil)
        #expect(JoinedText([.init("a long text of the copy", formats: page("<b>x</b>")), .init("b")], separator: .newLine).formats == nil)
    }

    @Test func largeAndDeep() throws {
        let clock = ContinuousClock()
        let deep = String(repeating: "<div>", count: 200_000) + "x"
        let crossed = String(repeating: "<b><i></b>", count: 100_000) + "x"
        var joined = JoinedText([], separator: .newLine)
        var time = clock.measure {
            joined = JoinedText([.init("x", formats: page(deep)), .init("y", formats: page("<b>y</b>"))], separator: .newLine)
        }
        #expect(try html(joined) == "<div>x</div><div><b>y</b></div>" && time < allowed(.seconds(5)))
        time = clock.measure { joined = JoinedText([.init("x", formats: page(crossed)), .init("y")], separator: .newLine) }
        #expect(joined.formats != nil && time < allowed(.seconds(5)))
        let many = (0..<500).map { JoinedText.Part("text \($0)", formats: page("<b>text \($0)</b>")) }
        time = clock.measure { joined = JoinedText(many, separator: .newLine) }
        #expect(joined.starts.count == 500 && time < allowed(.seconds(5)))
    }
}

/// Changes of several items at once.
struct SeveralItemsTests {
    private func make() async throws -> (DatabaseClipRepository, [UUID]) {
        let repository = try DatabaseClipRepository.temporary(
            ["one", "two", "three", "four"].enumerated().map { makeItem($1, minutesAgo: Double($0)) }
        )
        return (repository, try await repository.list(ClipQuery(), after: nil, limit: 10).items.map(\.id))
    }
    private func texts(_ repository: DatabaseClipRepository) async throws -> [String] {
        try await repository.list(ClipQuery(), after: nil, limit: 10).items.map(\.snippet)
    }

    @Test func deletingTogether() async throws {
        let (repository, ids) = try await make()
        try await repository.deleteLater([ids[0], ids[2], UUID()])
        #expect(await repository.waitingDeletion() == [ids[0], ids[2]])
        #expect(try await texts(repository) == ["two", "four"])
        #expect(try await repository.sectionCounts(ClipQuery()).all == 2)
        await repository.undoDeletion()
        #expect(try await texts(repository).count == 4)
        try await repository.deleteLater([ids[0], ids[2]])
        // Copying one of them again brings back only this one.
        try await repository.add(capture("three", minutesAgo: -1), limits: RetentionLimits(count: 1, days: nil))
        #expect(await repository.waitingDeletion() == [ids[0]])
        #expect(try await texts(repository) == ["three"])
        try await repository.finishDeletion()
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.item(ids[0]) }
        #expect(try await repository.item(ids[2]).text == "three")
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.deleteLater([UUID()]) }
        try await repository.deleteLater([ids[2]])
        #expect(try await repository.list(ClipQuery(), after: nil, limit: 10).historyIsEmpty)
    }

    @Test func pinsAndTagsTogether() async throws {
        let (repository, ids) = try await make()
        let tag = ClipTag(name: "Work", color: .blue)
        try await repository.saveTag(tag)
        try await repository.setPinned(true, ids: [ids[1], ids[3], UUID()], at: noon)
        try await repository.setTag(tag.id, true, itemIDs: [ids[0], ids[1], UUID()])
        var items = try await repository.list(ClipQuery(), after: nil, limit: 10).items
        #expect(
            Set(items.filter(\.isPinned).map(\.id)) == [ids[1], ids[3]]
                && Set(items.filter { !$0.tags.isEmpty }.map(\.id)) == [ids[0], ids[1]]
        )
        try await repository.setPinned(false, ids: ids, at: noon)
        try await repository.setTag(tag.id, false, itemIDs: ids)
        items = try await repository.list(ClipQuery(), after: nil, limit: 10).items
        #expect(items.allSatisfy { !$0.isPinned && $0.tags.isEmpty })
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.setPinned(true, ids: [UUID()], at: noon) }
    }

    @Test func rangesAndNextItem() async throws {
        let (repository, ids) = try await make()
        let items = try await repository.list(ClipQuery(), after: nil, limit: 10).items
        #expect(
            SelectionRules.range(from: ids[1], to: ids[3], in: items) == Array(ids[1...3])
                && SelectionRules.range(from: ids[2], to: ids[0], in: items) == [ids[2], ids[1], ids[0]]
        )
        #expect(
            SelectionRules.range(from: ids[1], to: ids[1], in: items) == [ids[1]]
                && SelectionRules.range(from: nil, to: ids[1], in: items) == nil
        )
        #expect(
            SelectionRules.afterRemoving([ids[0], ids[2]], from: items) == ids[3]
                && SelectionRules.afterRemoving([ids[3], ids[2]], from: items) == ids[1]
        )
        #expect(SelectionRules.afterRemoving(Set(ids), from: items) == nil && SelectionRules.afterRemoving([UUID()], from: items) == nil)
        #expect(
            EscapeAction.resolve(hasChoice: true, queryText: "a") == .clearChoice
                && EscapeAction.resolve(hasCalendar: true, hasChoice: true, queryText: "") == .closeCalendar
        )
    }
}

struct ItemChoiceTests {
    private let items = (0..<6).map { ClipSummary(makeItem("item \($0)", minutesAgo: Double($0))) }
    private func places(_ choice: ItemChoice) -> [Int] { choice.ids.compactMap { id in items.firstIndex { $0.id == id } } }

    @Test func clicksKeepTheOrder() {
        var choice = ItemChoice()
        choice.toggle(items[3].id, with: items[1].id)
        choice.toggle(items[0].id)
        #expect(places(choice) == [1, 3, 0] && choice.numbers[items[0].id] == 3)
        choice.toggle(items[1].id)
        #expect(places(choice) == [3, 0] && choice.numbers[items[3].id] == 1 && choice.numbers[items[1].id] == nil)
        choice.reverse()
        #expect(places(choice) == [0, 3])
        choice.keep([items[3].id])
        #expect(places(choice) == [3])
        choice.toggle(items[3].id)
        #expect(choice.isEmpty && choice.numbers.isEmpty)
        // The row itself is not counted twice.
        choice.toggle(items[2].id, with: items[2].id)
        #expect(places(choice) == [2])
    }

    @Test func rangeGrowsAndShrinks() {
        var choice = ItemChoice()
        choice.extend(from: items[2].id, to: items[4].id, in: items)
        #expect(places(choice) == [2, 3, 4])
        choice.extend(from: items[4].id, to: items[3].id, in: items)
        #expect(places(choice) == [2, 3])
        // The other side of the beginning, in the other direction
        choice.extend(from: items[3].id, to: items[1].id, in: items)
        #expect(places(choice) == [2, 1])
        // What was chosen before the range stays, also if the range goes over it.
        choice.clear()
        choice.toggle(items[4].id)
        choice.toggle(items[1].id)
        choice.extend(from: items[1].id, to: items[5].id, in: items)
        #expect(places(choice) == [4, 1, 2, 3, 5])
        choice.extend(from: items[5].id, to: items[2].id, in: items)
        #expect(places(choice) == [4, 1, 2])
        // In another list the range begins anew.
        choice.extend(from: items[5].id, to: items[4].id, in: Array(items[3...]))
        #expect(places(choice) == [4, 1, 2, 5])
    }
}
