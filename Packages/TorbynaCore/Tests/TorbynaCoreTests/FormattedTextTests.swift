import AppKit
import Testing

@testable import TorbynaCore

/// Made-up markup in the manner of real apps.
struct FormattedTextTests {
    /// One line for a paragraph: where it is, how it looks, its text.
    private func lines(_ html: String) throws -> [String] { try HTMLReader.paragraphs(html).map(line) }

    private func line(_ paragraph: FormattedText.Paragraph) -> String {
        var place: [String] = []
        switch paragraph.kind {
        case .body: break
        case .heading(let level): place.append("h\(level)")
        case .code: place.append("code")
        case .line: place.append("line")
        }
        if let cell = paragraph.cell {
            place.append(
                "t\(cell.table).\(cell.row).\(cell.column)" + (cell.rows > 1 ? "↓\(cell.rows)" : "")
                    + (cell.columns > 1 ? "→\(cell.columns)" : "") + (cell.isHeader ? "!" : "")
            )
        }
        if paragraph.level > 0 { place.append("l\(paragraph.level)") }
        if paragraph.quote > 0 { place.append("q\(paragraph.quote)") }
        if let marker = paragraph.marker { place.append(marker) }
        let text = paragraph.runs.map { run in
            let style = run.style
            let flags: [(Bool, String)] = [
                (style.isBold, "b"), (style.isItalic, "i"), (style.isUnderlined, "u"), (style.isStruck, "s"), (style.isCode, "c"),
                (style.color != nil, "*"), (style.highlight != nil, "=")
            ]
            let baseline: String = style.baseline > 0 ? "^" : style.baseline < 0 ? "_" : ""
            let link: String = style.link.map { "@" + $0 } ?? ""
            let signs: String = flags.filter(\.0).map(\.1).joined() + baseline + link
            let text = run.picture.map { "img(\($0.host ?? "-"),\($0.name ?? "-"))" } ?? run.text
            return signs.isEmpty ? text : "[\(signs):\(text)]"
        }.joined()
        return (place + [text]).joined(separator: " ")
    }

    private func read(_ html: String, text: String) throws -> FormattedText.Reading {
        FormattedText.read(try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])), text: text)
    }

    // MARK: Apps

    @Test func googleDocs() throws {
        #expect(
            try lines(
                #"""
                <meta charset='utf-8'><b style="font-weight:normal;" id="docs-internal-guid-1"><h1 dir="ltr"><span style="font-size:20pt;color:#000000;font-weight:400;">План релізу</span></h1><p dir="ltr" style="line-height:1.38;margin-top:0pt;margin-bottom:0pt;"><span style="font-weight:700;">Жирний</span><span style="font-weight:400;"> і </span><a href="https://example.org" style="text-decoration:none;"><span style="color:#1155cc;text-decoration:underline;">сайт</span></a></p><br><ul><li dir="ltr" aria-level="1"><p role="presentation"><span>one</span></p></li><ul><li dir="ltr" aria-level="2"><p><span>nested</span></p></li></ul></ul></b><br class="Apple-interchange-newline">
                """#
            ) == ["h1 План релізу", "[b:Жирний] і [u*@https://example.org:сайт]", "", "l1 • one", "l2 ◦ nested"]
        )
    }

    @Test func slack() throws {
        #expect(
            try lines(
                #"""
                <meta charset='utf-8'><b data-stringify-type="bold">Deploy</b><span> at </span><code data-stringify-type="code">18:00</code> <img data-stringify-emoji=":tada:" alt="🎉" src="https://example.org/a.png"><pre data-stringify-type="pre">make build<br aria-hidden="true">make   test</pre><blockquote type="cite">quote</blockquote><ol data-stringify-type="ordered-list"><li>one</li><li>two</li></ol>
                """#
            ) == ["[b:Deploy] at [c:18:00] 🎉", "code make build", "code make   test", "q1 quote", "l1 1. one", "l1 2. two"]
        )
    }

    @Test func word() throws {
        #expect(
            try lines(
                #"""
                <html xmlns:o="urn:schemas-microsoft-com:office:office"><head><style><!-- p.MsoNormal {margin:0cm;} span.Warm {color:#C00000;} --></style><!--[if gte mso 9]><xml><o:x>1</o:x></xml><![endif]--></head><body><!--StartFragment--><p class=MsoNormal><b>Звіт<o:p></o:p></b></p><p class=MsoListParagraph style='text-indent:-18.0pt;mso-list:l0 level1 lfo1'><![if !supportLists]><span style='mso-list:Ignore'>1.<span style='font:7.0pt "Times New Roman"'>&nbsp;&nbsp; </span></span><![endif]>First <span class=Warm>red</span></p><p class=MsoListParagraph style='mso-list:l0 level2 lfo1'><span style='mso-list:Ignore'>o<span>&nbsp; </span></span>Second</p><!--EndFragment--></body></html>
                """#
            ) == ["[b:Звіт]", "l1 1. First [*:red]", "l2 • Second"]
        )
    }

    @Test func excel() throws {
        #expect(
            try lines(
                #"""
                <html><head><style>td {color:black;} .xl65 {font-weight:700;background:yellow;}</style></head><body><table border=0><col width=64><tr height=20><td class=xl65>Місто</td><td align=right>12,5</td><td></td></tr><tr><td colspan=2>&lt;b&gt; &amp; x</td><td rowspan=9>tall</td></tr><tr><td>last</td></tr></table></body></html>
                """#
            ) == ["t0.0.0 [b:Місто]", "t0.0.1 12,5", "t0.0.2 ", "t0.1.0→2 <b> & x", "t0.1.2↓2 tall", "t0.2.0 last"]
        )
        let first = try #require(try HTMLReader.paragraphs("<table><tr><td bgcolor=yellow align=right>1</table>").first)
        #expect(first.cell?.fill == .init(1, 1, 0) && first.alignment == .right)
    }

    /// The code of Jira and Confluence is made of `span` tags, and its styles are full of `unset`.
    @Test func atlassian() throws {
        #expect(
            try lines(
                #"""
                <h2 style="color: rgb(23, 43, 77);">Steps</h2><p style="color: rgb(41, 42, 46);">Run <span style="font-family: ui-monospace, Menlo; background-color: rgba(5, 21, 36, 0.06); white-space: pre-wrap;">make</span></p><div style="display: block; white-space: pre-wrap;"><div style="display: flex;"><button aria-label="Copy"></button></div><span style="display: flex; font: 0.875em / 1.5 ui-monospace, Menlo; white-space: pre;"><code style="color: unset; display: unset; white-space: pre-wrap;"><span style="display: flex;"><span>query("</span><span style="white-space-collapse: unset; color: rgb(33, 110, 78);">
                </span></span><span style="display: flex; color: rgb(33, 110, 78);">    SELECT
                </span><span style="display: flex;">
                </span><span style="display: flex;">)</span></code></span></div><p>After</p>
                """#.replacingOccurrences(of: "\n        ", with: "\n")
            ) == ["h2 Steps", "Run [c:make]", "code query(\"", "code [*:    SELECT]", "code ", "code )", "After"]
        )
    }

    @Test func tableInACellKeepsItsRows() throws {
        #expect(
            try lines(
                "<table><tr><th>versions</th><td><table><tr><th>one</th><th>two</th></tr><tr><td>1</td><td>2</td></tr></table></td></tr></table>"
            ) == ["t0.0.0! versions", "t0.0.1 one   two", "t0.0.1 1   2"]
        )
    }

    /// A dark page gives its code a gray background.
    @Test func backgroundOfCodeIsNotAMark() throws {
        #expect(
            try lines(
                "<p><code style='background-color: rgba(101, 108, 118, 0.2)'>a</code> <code style='background-color: #ffff00'>b</code> <span style='color: #42526e'>c</span> <span style='color: #000080'>d</span></p>"
            ) == ["[c:a] [c=:b] c [*:d]"]
        )
    }

    @Test func documentsAndCodeFromEditors() throws {
        func isDocument(_ html: String) throws -> Bool? {
            if case .formatted(let text) = try read(html, text: "") { text.isDocument } else { nil }
        }
        #expect(try isDocument("<h1>Install</h1><p>Use the package manager of your system</p><pre>brew install tool</pre>") == true)
        #expect(try isDocument("<p>Call <code>open()</code> before anything else in the program</p>") == true)
        #expect(
            try isDocument(
                "<div style='font-family: Fira Code, Menlo, monospace; white-space: pre'><div><span style='color: #0000ff'>let</span> value = makeSomethingVeryLong()</div></div>"
            ) == false
        )
        #expect(
            try isDocument(
                "<pre style='font-family: JetBrains Mono, monospace'><span style='color: #cf8e6d'>func</span> makeSomethingVeryLong() {}</pre>"
            ) == false
        )
        #expect(try isDocument("<div>let value = makeSomething<b>VeryLong</b>()</div>") == false)
    }

    /// Notes and TextEdit
    @Test func applePrograms() throws {
        #expect(
            try lines(
                #"""
                <style type="text/css">p.p1 {margin: 0.0px 0.0px 12.0px 0.0px; font: 14.0px Helvetica} p.p2 {margin: 0.0px 0.0px 0.0px 0.0px; font: 13.0px Menlo} span.s1 {font: bold 14.0px Helvetica}</style><p class="p1">one <span class="s1">two</span></p><p class="p2">code</p>
                """#
            ) == ["one [b:two]", "[c:code]"]
        )
    }

    @Test func listsAndTablesOfRTF() throws {
        let list = NSTextList(markerFormat: .decimal, options: 0)
        let table = NSTextTable()
        let source = NSMutableAttributedString()
        for text in ["one", "two"] {
            let style = NSMutableParagraphStyle()
            style.textLists = [list]
            source.append(NSAttributedString(string: text + "\n", attributes: [.paragraphStyle: style]))
        }
        for column in 0...1 {
            let style = NSMutableParagraphStyle()
            style.textBlocks = [NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: column, columnSpan: 1)]
            source.append(NSAttributedString(string: "cell\n", attributes: [.paragraphStyle: style]))
        }
        let written = NSMutableParagraphStyle()
        written.headIndent = 72
        source.append(NSAttributedString(string: "\t◦\tWord\n\t12.\tWord", attributes: [.paragraphStyle: written]))
        #expect(
            try RTFReader.paragraphs(source).map(line) == [
                "l1 1. one", "l1 2. two", "t0.0.0 cell", "t0.0.1 cell", "l2 ◦ Word", "l2 12. Word"
            ]
        )
    }

    private func opened(_ rtf: String, isPacked: Bool) -> String? {
        let file = Data(rtf.utf8)
        let data =
            isPacked
            ? FileWrapper(directoryWithFileWrappers: [
                "TXT.rtf": FileWrapper(regularFileWithContents: file), "a.png": FileWrapper(regularFileWithContents: Data([1, 2]))
            ]).serializedRepresentation! : file
        return finished { RTFReader.open(data, isPacked: isPacked)?.string ?? "refused" }
    }

    /// The system alone reads these files forever.
    @Test func damagedRTFIsRead() {
        let start = #"{\rtf1\ansi{\fonttbl\f0 Helvetica;}{\colortbl;\red255\green0\blue0;}"#
        let end = #"\f0 one {\listtext\'95}two}"#
        for table in [
            #"\*\expandedcolortbl;;\cssrgb\c0\c0\c0"#, #"\expandedcolortbl;;\cssrgb\c0"#, #"\*\expandedcolortbl;{\cssrgb\c0;}"#,
            #"\*\expandedcolortbl;\cssrgb\c0\;"#, "\\*\\expandedcolortbl;\t", #"\*\expandedcolortbl;  "#
        ] {
            for isPacked in [false, true] { #expect(opened(start + "{" + table + "}" + end, isPacked: isPacked) == "one two", "\(table)") }
        }
        for rest in [
            #"{\*\expandedcolortbl;\cssrgb\c0"#, #"{\*\expandedcolortbl"#, #"\f0 one {\listtext a"#, #"\f0 one {\listtext a{b}\}"#,
            #"\f0 one {\listtext\'9}"#
        ] {
            for isPacked in [false, true] { #expect(opened(start + rest, isPacked: isPacked) == "refused", "\(rest)") }
        }
    }

    @Test func soundRTFGoesToTheSystemAsItIs() {
        for sample in SampleRTF.allCases where !sample.isPacked { #expect(RTFReader.disarmed(sample.data) == sample.data) }
        let words = Data(
            #"{\rtf1\ansi{\*\expandedcolortbl;;\cssrgb\c0\c0\c0\cname textColor;}{\listtext a}\\expandedcolortbl \\listtext}"#.utf8
        )
        #expect(RTFReader.disarmed(words) == words)
    }

    @Test func editorKeepsSpaces() throws {
        #expect(
            try lines(
                #"""
                <meta charset='utf-8'><div style="color: #cccccc;background-color: #1f1f1f;font-family: Menlo, Monaco, 'Courier New', monospace;white-space: pre;"><div><span style="color: #569cd6;">func</span><span style="color: #cccccc;"> main() {</span></div><br><div><span>    run()</span></div></div>
                """#
            ) == ["code [*:func] main() {", "code ", "code     run()"]
        )
    }

    @Test func browserPage() throws {
        #expect(
            try lines(
                #"""
                <div><h2>Title</h2>
                  <p>One   two<br>three <sup>2</sup> <mark>here</mark> <del>old</del></p>
                  <dl><dt>Term</dt><dd>Meaning</dd></dl><hr>
                  <ul><li><input type="checkbox" checked> done</li><li><input type=checkbox> later</ul>
                  <ol start=3 type=a><li>c<li value=27>far</ol><ol type=I><li>x</ol>
                  <table><thead><tr><th>A</th></tr></thead><tbody><tr><td>1</td></tr></tbody></table>
                  <a href="javascript:run()">bad</a> <a href=mailto:a@example.org>mail</a></div>
                """#
            ) == [
                "h2 Title", "One two", "three [^:2] [=:here] [s:old]", "Term", "l1 Meaning", "line ", "l1 ☑ done", "l1 ☐ later", "l1 c. c",
                "l1 aa. far", "l1 I. x", "t0.0.0! A", "t0.1.0 1",
                "[@:bad] [@mailto:a@example.org:mail]"
            ]
        )
    }

    @Test func picturesAreOnlyNamed() throws {
        #expect(
            try lines(
                #"""
                <p>a <img src="https://img.example.org/x.png?id=1" alt="Our
                office" width=300><img src="data:image/png;base64,AAAA"><img src="https://count.example.org/p.gif" width=1 height=1><img src="//cdn.example.org/y.png"><img src="https://example.org/s.svg" width=16 alt="new"></p>
                """#
            ) == ["a img(img.example.org,Our office)img(-,-)img(cdn.example.org,-)new"]
        )
    }

    // MARK: Broken, hidden and huge

    @Test func brokenMarkup() throws {
        #expect(try lines("<p>a <b>b <i>c</b> d</i> e") == ["a [b:b ][bi:c][i: d] e"])
        #expect(try lines("x < y && z <3 &unknown; &#x1F600;&#150;&#0;") == ["x < y && z <3 &unknown; 😀–"])
        #expect(try lines("caf&eacute; &Uuml;ber &alpha;&Omega; 5&permil; &sum; &lang;x&rang; &spades;") == ["café Über αΩ 5‰ ∑ ⟨x⟩ ♠"])
        #expect(try lines("</td></p></table>text<td>cell</td><li>item") == ["text", "cell", "l1 • item"])
        #expect(try lines("<table><tr><td>x<p>y</table> tail") == ["t0.0.0 x", "t0.0.0 y", "tail"])
        #expect(
            try lines("<table><tr><td>a<table><tr><td>b<td>c</table>d<td>e</table>") == ["t0.0.0 a", "t0.0.0 b   c", "t0.0.0 d", "t0.0.1 e"]
        )
        #expect(try lines("a <!-- open <b>b</b>") == ["a"])
        #expect(try lines("a <a href=\"open>b</a>") == ["a"])
        #expect(try lines("<!-->a<!--->b<!---->c<!-- > -->d") == ["abcd"])
        for html in [
            "", "<", "<>", "</", "<a", "<a =", "<a b", "<a b=", "&", "&#;", "<!", "<p/>", "<b/ / x>", "\0", "<style>", "<ul></li></ul><li>"
        ] { _ = try lines(html) }
    }

    @Test func hiddenTextStaysHidden() throws {
        #expect(
            try lines(
                #"""
                a<script>if (a<b) { run() }</script><STYLE>p{}</Style><div style="display:none">one <b style="display:block">two</b><br><img src="https://example.org/a.png"></div><span style="font-size:0">three</span><span hidden>four</span><i style="visibility: hidden">five</i><title>six</title> b
                """#
            ) == ["a", "b"]
        )
        // White letters on white would not be seen on the page, but the panel has its own colors.
        #expect(try lines(#"<span style="color:white;background:#fff">seen</span>"#) == ["seen"])
    }

    @Test func rulesForPrintersAreNotUsed() throws {
        let css = "@media print { a {color:red} p {display:none} } b {color:red} @media (max-width: 9px) { i {display:none} }"
        #expect(try lines("<style>\(css)</style><p>a <b>b</b> <i>c</i></p>") == ["a [b*:b] [i:c]"])
        #expect(try lines("<style>i {color:red} @media print { p {display:none} </style><p>a <i>b</i></p>") == ["a [i*:b]"])
    }

    /// Offices end a table with a row that only holds the widths.
    @Test func hiddenRowsAreNotShown() throws {
        let last = "<![if supportMisalignedColumns]><tr height=0 style='display:none'><td width=87></td><td width=90></td></tr><![endif]>"
        #expect(try lines("<table><tr><td>a</td><td>b</td></tr>\(last)</table>") == ["t0.0.0 a", "t0.0.1 b"])
        #expect(
            try lines("<table><tr><td rowspan=3>a</td><td>b</td></tr><tr style='display:none'><td>c</td></tr><tr><td>d</td></tr></table>")
                == ["t0.0.0↓2 a", "t0.0.1 b", "t0.1.1 d"]
        )
        // A hidden cell still has its column.
        #expect(
            try lines("<table><tr><td>a</td><td style='display:none'>b</td><td>c</td></tr></table>") == ["t0.0.0 a", "t0.0.1 ", "t0.0.2 c"]
        )
    }

    /// The paragraphs must be the same with places and without them.
    @Test func accentAfterALineBreak() throws {
        let html = "<pre>a\r\n\u{301}b</pre>"
        #expect(try HTMLReader.traced(html).0 == HTMLReader.paragraphs(html))
    }

    @Test(arguments: [
        "javascript:run()", " JavaScript:run()", "java\nscript:run()", "\u{1}javascript:run()", "vbscript:run", "data:text/html,x"
    ]) func addressesThatRunSomething(_ address: String) throws {
        #expect(LinkAddress.isRefused(address))
        let rtf = NSAttributedString(string: "Made up", attributes: [.link: address]).rtf(
            from: NSRange(location: 0, length: 7),
            documentAttributes: [:]
        )
        #expect(
            try RTFReader.paragraphs(try #require(rtf), isPacked: false)?.flatMap(\.runs).allSatisfy { ($0.style.link ?? "").isEmpty }
                == true
        )
    }

    @Test func otherAddressesStay() throws {
        for address in ["https://example.com/javascript:x", "file:///tmp/a", "notes://a", "/javascript", "mailto:a@example.com", ""] {
            #expect(!LinkAddress.isRefused(address))
        }
        let rtf = NSAttributedString(string: "Made up", attributes: [.link: "notes://a"]).rtf(
            from: NSRange(location: 0, length: 7),
            documentAttributes: [:]
        )
        #expect(try RTFReader.paragraphs(try #require(rtf), isPacked: false)?.first?.runs.first?.style.link == "notes://a")
    }

    @Test func otherEncodings() throws {
        let cyrillic = try #require("<meta charset=windows-1251><b>Їжак</b>".data(using: .windowsCP1251))
        #expect(HTMLReader.text(of: cyrillic).contains("Їжак"))
        #expect(HTMLReader.text(of: Data("<b>Їжак</b>".utf8)).contains("Їжак"))
        #expect(HTMLReader.text(of: try #require("<b>Їжак</b>".data(using: .utf16))).contains("Їжак"))
        #expect(!HTMLReader.text(of: Data([0xFF, 0x3C, 0x62, 0x3E])).isEmpty)
    }

    @Test func largeCopiesStopEarly() throws {
        func big(_ count: Int, _ text: String) -> String { String(repeating: text, count: count) }
        let clock = ContinuousClock()
        for html in [
            big(200_000, "<p><b>word</b></p>"), "<table>" + big(5_000, "<tr><td>a</td><td>b</td></tr>") + "</table>",
            "<table><tr>" + big(100, "<td>a</td>") + "</table>", "<b>" + big(1_000_000, "a"),
            big(1_100_000, "<b></b>")
        ] {
            var result = FormattedText.Reading.plain
            let time = try clock.measure { result = try read(html, text: "a") }
            #expect(result == .tooLarge)
            #expect(time < allowed(.seconds(5)))
        }
        // Deep, endless and crossed tags
        for html in [
            big(200_000, "<div>") + "x", big(100_000, "<b><i>x"), "<b>" + big(120, "<i>") + big(200_000, "</b><b>") + "x",
            big(50_000, "<!--"), big(50_000, "<script>"), big(100_000, "<a b=\""),
            big(300_000, "<"), "<b style='" + big(300_000, "a:b;") + "'>x", "<style>" + big(100_000, "a{b:c}") + "</style>x"
        ] {
            let time = clock.measure { _ = try? HTMLReader.paragraphs(html) }
            #expect(time < allowed(.seconds(5)))
        }
        #expect(try read("<b>a</b>", text: big(500_000, "a")) == .tooLarge)
    }

    // MARK: What is worth showing

    @Test func plainCopyHasNothingToShow() throws {
        #expect(
            try read(
                "<meta charset='utf-8'><span style=\"color: rgb(31, 35, 40); font-size: 14px; background-color: rgb(255, 255, 255);\">made-up text</span>",
                text: "made-up text"
            ) == .plain
        )
        #expect(try read("<div>one</div><div>two</div>", text: "one\ntwo") == .plain)
        // Another text than the plain one
        #expect(try read("<b>one</b>", text: "one and a lot of other words") == .plain)
        #expect(try read("<table><tr><td>only</td></tr></table>", text: "only") == .plain)
        #expect(FormattedText.read(try #require(ClipFormats([[.init(type: "com.example.private", data: Data([1]))]])), text: "x") == .plain)
        guard case .formatted = try read("<b>one</b> two", text: "one two") else {
            Issue.record("not formatted")
            return
        }
    }

    @Test func largeTextIsAHeading() throws {
        guard
            case .formatted(let text) = try read(
                #"<p><span style="font-size:26pt">Big</span></p><p><span style="font-size:11pt">usual text of the letter</span></p><p><b style="font-size:14px">Bold line</b></p>"#,
                text: "Big usual text of the letter Bold line"
            )
        else {
            Issue.record("not formatted")
            return
        }
        #expect(text.paragraphs.map(\.kind) == [.heading(1), .body, .body])
    }

    @Test func rtf() throws {
        let data = Data(
            #"{\rtf1\ansi\ansicpg1252{\fonttbl\f0\fswiss Helvetica;\f1\fmodern Menlo-Regular;}{\colortbl;\red200\green0\blue0;}\f0\fs24 usual \b bold\b0  \i slanted\i0  \cf1 red\cf0\par \f1 code line\par {\field{\*\fldinst HYPERLINK "https://example.org"}{\fldrslt \f0 site}}}"#
                .utf8
        )
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.rtf", data: data)]])),
                text: "usual bold slanted red code line site"
            )
        else {
            Issue.record("not formatted")
            return
        }
        #expect(
            text.paragraphs.map(line) == ["usual [b:bold] [i:slanted] [*:red]", "code code line", "[@https://example.org/:site]"]
                || text.paragraphs.map(line) == ["usual [b:bold] [i:slanted] [*:red]", "code code line", "[@https://example.org:site]"]
        )
        for broken in [#"{\rtf1 \b"#, "{", "not rtf", #"{\rtf1{{{{\u-9999999 }"#] {
            _ = FormattedText.read(try #require(ClipFormats([[.init(type: "public.rtf", data: Data(broken.utf8))]])), text: "x")
        }
    }

    // MARK: Text and passwords

    @Test func partsOfACopyGoTogether() throws {
        let part = [ClipFormats.Entry(type: "public.html", data: Data("<table><tr><td>a<td>b</table>".utf8))]
        guard case .formatted(let text) = FormattedText.read(try #require(ClipFormats([part, part])), text: "a b a b") else {
            Issue.record("not formatted")
            return
        }
        #expect(text.paragraphs.compactMap(\.cell?.table) == [0, 0, 1, 1])
        #expect(text.string == "a\nb\na\nb\n" && text.plainString == "a\tb\na\tb\n")
    }

    @Test func passwordsAreFoundInFormattedText() throws {
        let html =
            "<ul><li>Password: <b>tulip</b>-Garden7</li></ul><table><tr><td>Token:</td><td>xK4tulip9Zq81mmA</td></tr></table><p>again tulip-Garden7</p>"
        let plain = "Password: tulip-Garden7\nToken:\txK4tulip9Zq81mmA\nagain tulip-Garden7"
        guard case .formatted(let text) = try read(html, text: plain) else {
            Issue.record("not formatted")
            return
        }
        let known = SecretFinder.ranges(in: plain)
        let hidden = text.secrets(knownIn: plain, at: known, isConcealed: false).map((text.string as NSString).substring)
        #expect(hidden == ["tulip-Garden7", "xK4tulip9Zq81mmA", "tulip-Garden7"])
        #expect(text.secrets(knownIn: plain, at: [], isConcealed: true).count == 1)
    }

    @Test func colorsAreRead() {
        for value in [
            "#f00", "#ff0000", "#FF0000FF".lowercased(), "rgb(255, 0, 0)", "rgb(100% 0% 0% / 1)", "rgba(255,0,0,1)", "hsl(0, 100%, 50%)",
            "red", "color(srgb 1 0 0)"
        ] {
            #expect(HTMLStyle.color(value) == .init(1, 0, 0), "\(value)")
        }
        let modern = HTMLStyle.color("oklch(0.628 0.2577 29.23)")
        #expect((modern?.red ?? 0) > 0.98 && (modern?.green ?? 1) < 0.05)
        for value in [
            "black", "#333", "rgb(31,35,40)", "rgba(255,0,0,0)", "transparent", "", "rgb(", "rgb(a,b,c)", "#zz", "hsl(1)", "var(--x)",
            "oklch(1 1e200 30)"
        ] { #expect(HTMLStyle.color(value) == nil, "\(value)") }
    }
}
