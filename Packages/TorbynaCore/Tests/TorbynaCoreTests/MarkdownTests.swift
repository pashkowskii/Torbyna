import Foundation
import Testing

@testable import TorbynaCore

/// "Format" and "Copy as Markdown"
struct MarkdownTests {
    private func lines(_ text: String) throws -> [String] {
        FormattedStylingTests.lines(EditedText(try #require(MarkdownReader.read(text))))
    }
    private func written(_ html: String) throws -> String {
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        return text.markdown
    }

    // MARK: Reading

    @Test func blocks() throws {
        let text = """
            # Plan

            First line
            goes on with **bold** text.

            - one
              - two
                1. three
            - four

            3. c
            4. d

            > quoted

            ---

            ```swift
            let a = 1

              let b = 2
            ```
            """
        #expect(
            try lines(text) == [
                "#Plan", "First line goes on with *bold* text.", "• one", "  ◦ two", "    1. three", "• four", "3. c", "4. d", ">quoted",
                "---", "=let a = 1", "=", "=  let b = 2"
            ]
        )
        #expect(try lines("one  \ntwo\\\nthree<br>four") == ["one", "two", "three", "four"])
        #expect(try lines("- one\n\n  more\n- two") == ["• one", "+ more", "• two"])
        #expect(try lines("- one\n-\n- three") == ["• one", "• ", "• three"])
    }

    @Test func tasksAndTables() throws {
        #expect(try lines("- [ ] a\n- [x] b\n- [X] **c**\n- [y] d") == ["☐ a", "☑ b", "☑ *c*", "• [y] d"])
        let text = try #require(MarkdownReader.read("| A | B |\n|:-:|--:|\n| 1 |  |\n|  | **2** |\n\nend"))
        #expect(FormattedStylingTests.lines(EditedText(text)) == ["0.0:|A", "0.1:]B", "1.0:|1", "1.1:]", "2.0:|", "2.1:]*2*", "end"])
        #expect(text.paragraphs[0].cell?.isHeader == true && text.paragraphs[2].cell?.isHeader == false)
        // Two tables stay two.
        let two = try #require(MarkdownReader.read("| A |\n|---|\n| 1 |\n\ntext\n\n| B |\n|---|\n| 2 |"))
        #expect(two.paragraphs.compactMap(\.cell?.table) == [0, 0, 1, 1])
    }

    @Test func letters() throws {
        let text = try #require(
            MarkdownReader.read("*a* **b** ~~c~~ `d` [e](https://example.com/e) https://example.com/f. ![g](https://example.com/g.png)")
        )
        let runs = text.paragraphs[0].runs
        #expect(runs.first { $0.text == "a" }?.style.isItalic == true && runs.first { $0.text == "b" }?.style.isBold == true)
        #expect(runs.first { $0.text == "c" }?.style.isStruck == true && runs.first { $0.text == "d" }?.style.isCode == true)
        #expect(runs.first { $0.text == "e" }?.style.link == "https://example.com/e")
        #expect(runs.first { $0.text == "https://example.com/f" }?.style.link == "https://example.com/f")
        let picture = try #require(runs.last?.picture)
        #expect(picture.name == "g" && picture.link?.absoluteString == "https://example.com/g.png" && picture.key != nil)
    }

    @Test func insideOfLinks() throws {
        let text = try #require(
            MarkdownReader.read(
                "[a **b** _c_ `d`](https://example.com/1 \"T\") **[e](<https://example.com/2 3>) f** [![g](https://example.com/g.png)](https://example.com/4)\n\n`[h](i)` [j](k) \\[l](m)\n\n```\n[n](o)\n```\n\n<div>[p](q)</div>\n\n- [r](https://example.com/5)"
            )
        )
        let runs = text.paragraphs[0].runs
        #expect(runs.filter { $0.style.link == "https://example.com/1" }.map(\.text) == ["a ", "b", " ", "c", " ", "d"])
        #expect(
            runs.first { $0.text == "b" }?.style.isBold == true && runs.first { $0.text == "c" }?.style.isItalic == true
                && runs.first { $0.text == "d" }?.style.isCode == true
        )
        #expect(
            runs.first { $0.text == "e" }?.style.link == "https://example.com/2%203" && runs.first { $0.text == " f" }?.style.link == nil
                && runs.first { $0.text == " f" }?.style.isBold == true
        )
        #expect(runs.last?.picture?.name == "g" && runs.last?.style.link == "https://example.com/4")
        #expect(FormattedStylingTests.lines(EditedText(text)).dropFirst() == ["[h](i) j [l](m)", "=[n](o)", "<div>[p](q)</div>", "• r"])
        #expect(
            text.paragraphs[1].runs.first { $0.text == "j" }?.style.link == "k"
                && text.paragraphs[4].runs[0].style.link == "https://example.com/5"
        )
    }

    /// Nothing of the text gets lost, also what cannot be shown with a style.
    @Test func whatHasNoStyle() throws {
        #expect(try lines("a <kbd>b</kbd> c") == ["a <kbd>b</kbd> c"])
        #expect(
            try lines("<details>\n<summary>Name</summary>\n</details>\n\ntext").joined(separator: "\n").contains("<summary>Name</summary>")
        )
        let notes = try lines("text[^1] and more\n\n[^1]: a note").joined(separator: "\n")
        #expect(notes.contains("[^1] and more") && notes.contains("[^1]: a note"))
        #expect(try #require(MarkdownReader.read("a ![](https://example.com/x.png) b")).pictures.count == 1)
        #expect(try lines("---\ntitle: A\ntags: b\n---\n# Name") == ["=title: A", "=tags: b", "#Name"])
        #expect(FormattedText.markdown("just words") == nil && FormattedText.markdown("") == nil)
        #expect(FormattedText.markdown(String(repeating: "# a\n\n", count: 3_001)) == nil)
    }

    /// Nothing of the text is lost, but there is no link that runs something.
    @Test func unsafeLinks() throws {
        for text in ["a [b](javascript:run()) c", "a [b](vbscript:run) c", "a [b](data:text/html,x) c"] {
            let read = try #require(MarkdownReader.read("# T\n\n" + text))
            #expect(read.paragraphs.last?.runs.map(\.text).joined() == text)
            #expect(read.paragraphs.flatMap(\.runs).allSatisfy { $0.style.link == nil })
        }
        for text in ["[b][x]\n\n[x]: javascript:run()", "<javascript:run()>"] {
            #expect(MarkdownReader.read("# T\n\n" + text)?.paragraphs.flatMap(\.runs).allSatisfy { $0.style.link == nil } != false)
        }
        #expect(
            MarkdownReader.read("[b](file:///tmp/a) [c](notes://a)")?.paragraphs.flatMap(\.runs).compactMap(\.style.link) == [
                "file:///tmp/a", "notes://a"
            ]
        )
    }

    // MARK: Writing

    @Test func writing() throws {
        #expect(
            try written("<h2>Name</h2><p>one <b>two</b> <i>three</i></p><p>four<br>five</p>")
                == "## Name\n\none **two** *three*\n\nfour  \nfive"
        )
        #expect(
            try written(
                "<ul><li>a<ul><li>b</li></ul></li><li>c</li></ul><ol start=\"9\"><li>d<ul><li>e</li></ul></li><li>f<ul><li>g</li></ul></li></ol>"
            ) == "- a\n  - b\n- c\n9. d\n   - e\n10. f\n    - g"
        )
        #expect(try written("<pre>a\n\n  b</pre><blockquote>c</blockquote><hr><p>d</p>") == "```\na\n\n  b\n```\n\n> c\n\n---\n\nd")
        #expect(
            try written("<table><tr><th>A</th><th>B</th></tr><tr><td>x|y</td><td>1<br>2</td></tr></table>")
                == "| A | B |\n| --- | --- |\n| x\\|y | 1<br>2 |"
        )
        // A style never begins or ends with a space.
        #expect(
            try written("<p>a<b> b </b>c <a href=\"https://example.com/a(b\"><b>d</b></a></p>")
                == "a **b** c [**d**](<https://example.com/a(b>)"
        )
        #expect(try written("<p><b>a <i>b</i></b> <code>c`d</code></p>") == "**a *b*** ``c`d``")
        #expect(
            try written("<p><b>x</b> 1. a*b*c snake_case 2 * 3 &lt;b&gt; <a href=\"https://example.com\">https://example.com</a></p>")
                == "**x** 1. a\\*b\\*c snake_case 2 * 3 \\<b> https://example.com"
        )
        #expect(try written("<p><b>x</b></p><p>1. a</p><p># b</p><p>- c</p>") == "**x**\n\n1\\. a\n\n\\# b\n\n\\- c")
        // An address has no signs of Markdown.
        #expect(
            try written("<p><b>https://example.com/a\\</b> https://example.com/b\\- c</p>")
                == "**https://example.com/a\\** https://example.com/b\\- c"
        )
    }

    /// What is written is read as the same text.
    @Test(arguments: [
        "<h1>Plan</h1><p>one <b>two</b> and <i>three</i> <s>four</s> <code>five</code></p><p>a<br>b</p>",
        "<ul><li>a<ul><li>b<ol><li>c</li><li>d</li></ol></li></ul></li><li>e</li></ul><p>f</p>",
        "<ol start=\"8\"><li>a<ul><li>b</li></ul></li><li>c</li><li>d<ul><li>e</li></ul></li></ol>",
        "<blockquote>a<br>b</blockquote><p>c</p><hr><p>d</p>",
        "<pre>if a {\n\n\t```\n}</pre><p>after</p><pre>x</pre><pre>y</pre>",
        "<table><tr><th>A</th><th>B</th></tr><tr><td><b>a|b</b></td><td></td></tr><tr><td></td><td>\\ `c`</td></tr></table><p>x</p>",
        "<p><b>1.</b> x</p><p>2) y</p><p># z</p><p>+ w</p><p>* v *</p><p>_u_ [t](s) &amp;amp; &lt;br&gt; ~~r~~ \\* ![q](p)</p>",
        "<p><a href=\"https://example.com/a_b_(c)\">one <b>two</b></a> https://example.com/x_y_z <b>end</b></p>",
        "<ul><li><b>[x] a</b></li><li>1. b</li></ul>",
        "<p><b>x</b></p><p>[1]: https://example.com/a</p><p>[a b]: c</p>",
        "<p>Wow!<a href=\"https://example.com\">link</a> no! <a href=\"https://example.com\">link</a></p>",
        "<h2>Learn C #</h2><h2>C#</h2><h2>#</h2><p>x</p>",
        "<p><b>C:\\</b> <i>D:\\</i>. E:\\<b>F</b></p>",
        "<p><a href=\"https://example.com\">C:\\</a> <a href=\"https://example.com\">t]t</a> <a href=\"https://example.com\">t[t</a></p>",
        "<p><b>x</b></p><p>| a | b |<br>| --- | --- |<br>| c | d |</p><p>a<br>:-:</p>"
    ])
    func thereAndBack(_ html: String) throws {
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        let again = try #require(MarkdownReader.read(text.markdown))
        #expect(FormattedStylingTests.lines(EditedText(again)) == FormattedStylingTests.lines(EditedText(text)))
        #expect(again.markdown == text.markdown)
    }

    @Test func longParagraphs() throws {
        for (sign, new) in [
            ("&", "&"), ("слово[ ", "слово[ "), ("a&b;[c](", "a\\&b;\\[c]("), ("ї https://example.com/a*b ", "ї https://example.com/a*b ")
        ] {
            let count = 50_000 / sign.count
            let text = FormattedText.plain(String(repeating: sign, count: count) + "x")
            var written = ""
            let time = ContinuousClock().measure { written = text.markdown }
            #expect(written.hasPrefix(new + new) && written.count == new.count * count + 1 && time < allowed(.seconds(1)), "\(sign)")
        }
    }

    // MARK: Addresses

    @Test func addresses() {
        for (text, address) in [
            "https://example.com/a?b=c#d": "https://example.com/a?b=c#d", " example.com ": "https://example.com",
            "example.com/a/b": "https://example.com/a/b", "localhost:3000/x": "https://localhost:3000/x",
            "example.org:8080": "https://example.org:8080", "10.0.0.1/a": "https://10.0.0.1/a",
            "name@example.com": "mailto:name@example.com", "mailto:name@example.com": "mailto:name@example.com",
            "приклад.укр/шлях": "https://приклад.укр/шлях", "slack://channel?id=1": "slack://channel?id=1",
            "tel:+380441234567": "tel:+380441234567", "http://intranet/wiki": "http://intranet/wiki"
        ] { #expect(LinkAddress.normalized(text) == address, "\(text)") }
        for text in [
            "", "word", "two words", "example.com and more", "javascript:alert(1)", "JavaScript:alert(1)", "data:text/html,a", "vbscript:a",
            "https://", "https:///a", "http:a", "a..b", ".com", "1.5", "3.14", "a@b", "<b>", "https://exa mple.com",
            "https://example.com/a\nb"
        ] {
            #expect(LinkAddress.normalized(text) == nil, "\(text)")
        }
        #expect(
            LinkAddress.pasted("https://example.com/a\n") == "https://example.com/a"
                && LinkAddress.pasted("www.example.com") == "https://www.example.com"
        )
        #expect(
            LinkAddress.pasted("example.com") == nil && LinkAddress.pasted("https://example.com and") == nil
                && LinkAddress.pasted("javascript://a.b/c") == nil
        )
    }
}
