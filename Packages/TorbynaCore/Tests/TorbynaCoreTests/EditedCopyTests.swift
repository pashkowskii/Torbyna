import AppKit
import Testing

@testable import TorbynaCore

@Suite(.serialized) struct EditedCopyTests {
    private func formats(_ entries: [String: String]) throws -> ClipFormats {
        try #require(ClipFormats([entries.map { .init(type: $0, data: Data($1.utf8)) }]))
    }

    private func shown(_ formats: ClipFormats, _ text: String = "") throws -> FormattedText {
        guard case .formatted(let result) = FormattedText.read(formats, text: text) else { throw CocoaError(.formatting) }
        return result
    }

    private func html(_ result: EditedCopy.Result) throws -> String {
        String(decoding: try #require(FormattedText.htmlData(result.formats.items[0])), as: UTF8.self)
    }
    private func types(_ result: EditedCopy.Result) -> [String] { result.formats.items[0].map(\.type) }

    @Test func htmlAndRTFGetTheSameChange() throws {
        let rtf = #"{\rtf1\ansi{\fonttbl{\f0 Helvetica;}}\f0\fs24 A \b red\b0  bed\par }"#
        let copy = try formats(["public.html": "<p style=\"margin:0\">A <b>red</b> bed</p>", "public.rtf": rtf, "org.example.own": "x"])
        let text = try shown(copy)
        var editor = TextEditor(text)
        editor.replace(0, 2..<5, "blue")
        let result = EditedCopy(copy, shown: text).write(editor.text)
        #expect(try html(result) == "<p style=\"margin:0\">A <b>blue</b> bed</p>" && result.text == "A blue bed" && !result.isWrittenAnew)
        #expect(types(result) == ["public.html", "public.rtf", "public.utf8-plain-text"])
        // The letter that is in both words stays.
        #expect(
            String(decoding: result.formats.items[0][1].data, as: UTF8.self)
                == #"{\rtf1\ansi{\fonttbl{\f0 Helvetica;}}\f0\fs24 A \b {blu}e\b0  bed\par }"#
        )
    }

    @Test func rtfWithAnotherTextIsLeftOut() throws {
        let copy = try formats(["public.html": "<p>A <b>red</b> bed</p>", "public.rtf": #"{\rtf1\ansi Something else\par }"#])
        let text = try shown(copy)
        var editor = TextEditor(text)
        editor.replace(0, 0..<1, "The")
        #expect(types(EditedCopy(copy, shown: text).write(editor.text)) == ["public.html", "public.utf8-plain-text"])
    }

    @Test func copyWithOnlyRTFGetsHTML() throws {
        let copy = try #require(ClipFormats([[.init(type: "public.rtf", data: SampleRTF.textEditor.data)]]))
        let text = try shown(copy)
        var editor = TextEditor(text)
        editor.replace(1, 0..<8, "Полили")
        let result = EditedCopy(copy, shown: text).write(editor.text)
        let page = try html(result)
        #expect(!result.isWrittenAnew && page.contains("Полили") && page.contains("Georgia") && types(result).contains("public.rtf"))
        #expect(try shown(result.formats).paragraphs[1].runs.map(\.text).joined() == editor.string(1))
    }

    /// Word names files on the disk of the author. In the result the picture is a part of the page.
    @Test func picturesOfTheCopyStay() throws {
        let picture = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 40,
                pixelsHigh: 40,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )?.representation(using: .png, properties: [:])
        )
        let wrapper = FileWrapper(directoryWithFileWrappers: [
            "TXT.rtf": FileWrapper(
                regularFileWithContents: Data(#"{\rtf1\ansi A \b red\b0  bed {{\NeXTGraphic a.png \width800 \height800}\'ac}\par }"#.utf8)
            ), "a.png": FileWrapper(regularFileWithContents: picture)
        ])
        let package = try #require(wrapper.serializedRepresentation)
        let copy = try #require(
            ClipFormats([
                [
                    .init(type: "public.html", data: Data("<p>A <b>red</b> bed <img src=\"file:///tmp/a.png\" alt=\"bed\"></p>".utf8)),
                    .init(type: "com.apple.flat-rtfd", data: package)
                ]
            ])
        )
        let text = try shown(copy)
        #expect(text.embedded.count == 1)
        var editor = TextEditor(text)
        editor.replace(0, 0..<1, "The")
        let result = EditedCopy(copy, shown: text).write(editor.text)
        #expect(
            try html(result) == "<p>The <b>red</b> bed <img alt=\"bed\" src=\"data:image/png;base64,\(picture.base64EncodedString())\"></p>"
        )
        #expect(types(result).contains("com.apple.flat-rtfd"))
        let again = try shown(result.formats)
        #expect(again.pictures.map(\.key) == text.pictures.map(\.key))
    }

    @Test func severalItemsAreOneDocument() throws {
        let copy = try #require(
            ClipFormats(["<p>One <b>bed</b></p>", "<ul><li>two</li></ul>"].map { [.init(type: "public.html", data: Data($0.utf8))] })
        )
        let text = try shown(copy)
        var editor = TextEditor(text)
        editor.replace(1, 0..<3, "three")
        let result = EditedCopy(copy, shown: text).write(editor.text)
        #expect(!result.isWrittenAnew && result.formats.items.count == 1 && result.text == "One bed\n- three")
        #expect(try html(result).contains("<ul><li>three</li></ul>"))
    }

    @Test func otherEncodingBecomesUTF8() throws {
        let page = "<meta http-equiv=\"Content-Type\" content=\"text/html; charset=windows-1251\"><p>Червона <b>троянда</b></p>"
        let data = try #require(page.data(using: .windowsCP1251))
        let copy = try #require(ClipFormats([[.init(type: "public.html", data: data)]]))
        let text = try shown(copy)
        var editor = TextEditor(text)
        editor.replace(0, 0..<7, "Біла 🌷")
        let result = EditedCopy(copy, shown: text).write(editor.text)
        #expect(try html(result) == "<meta http-equiv=\"Content-Type\" content=\"text/html; charset=utf-8\"><p>Біла 🌷 <b>троянда</b></p>")
    }

    /// The preview may show something that none of the formats has as a whole. Then the document is written from what is shown.
    @Test func unknownDocumentIsWrittenAnew() throws {
        let text = try shown(
            formats([
                "public.html":
                    "<h2>Plan</h2><p>A <b>red</b> <a href=\"https://example.com/a\">bed</a></p><ol start=\"3\"><li>one<ul><li>deep</li></ul></li><li>two</li></ol><table><tr><th>A</th><th>B</th></tr><tr><td colspan=\"2\">C</td></tr></table>"
            ])
        )
        let result = EditedCopy(try formats(["public.html": "<p>Something else</p>"]), shown: text).write(EditedText(text))
        #expect(result.isWrittenAnew)
        #expect(EditedText(try shown(result.formats)).isSame(as: text))
    }

    // MARK: Plain text and numbers

    @Test func plainTextIsWrittenLikePeopleTypeIt() throws {
        let page =
            "<h1>Plan</h1><ul><li>dot<ul><li>deep</li></ul></li><li aria-checked=\"true\">done</li><li aria-checked=\"false\">open</li></ul><ol><li>first</li></ol><p>See <a href=\"https://example.com/a\">the page</a> <img src=\"https://example.com/a.png\" alt=\"x\">end</p><hr><table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>"
        #expect(
            EditedText(try shown(formats(["public.html": page]))).plainText
                == "Plan\n- dot\n  - deep\n[x] done\n[ ] open\n1. first\nSee the page end\n---\nA\tB\nC\tD"
        )
    }

    @Test func numbersAreCountedAgain() throws {
        let page =
            "<ol start=\"3\"><li>three<ol type=\"a\"><li>a</li><li>b</li></ol></li><li>four</li><li>five</li></ol><p>text</p><ol><li>other</li></ol>"
        var editor = TextEditor(try shown(formats(["public.html": page])))
        func markers() -> [String?] { editor.text.paragraphs.map(\.content.marker) }
        #expect(markers() == ["3.", "a.", "b.", "4.", "5.", nil, "1."])
        editor.split(3, at: 2)
        #expect(markers() == ["3.", "a.", "b.", "4.", "5.", "6.", nil, "1."])
        editor.makeBody(4)
        #expect(markers() == ["3.", "a.", "b.", "4.", nil, "5.", nil, "1."])
        editor.delete(0..<2)
        #expect(markers() == ["a.", "3.", nil, "4.", nil, "1."])
    }

    @Test func signsOfNumbers() {
        #expect(ListNumber("iv.")?.kind == .lowerRoman && ListNumber("b)")?.text(3) == "c)" && ListNumber("12")?.text(13) == "13")
        #expect(ListNumber("•") == nil && ListNumber("☐") == nil && ListNumber("a") == nil && ListNumber("1.2") == nil)
    }

    // MARK: Speed

    @Test func largestText() throws {
        var page = ""
        for number in 1...900 {
            page +=
                "<p>Paragraph <b>\(number)</b> tells about a garden, <a href=\"https://example.com/\(number)\">its beds</a> and the rain.</p>"
        }
        let copy = try formats(["public.html": page])
        let text = try shown(copy)
        var editor = TextEditor(text)
        editor.replace(450, 0..<9, "Part")
        let clock = ContinuousClock()
        var edited: EditedCopy?
        var result: EditedCopy.Result?
        let opening = clock.measure { edited = EditedCopy(copy, shown: text) }
        let writing = clock.measure { result = edited?.write(editor.text) }
        #expect(result?.isWrittenAnew == false && opening + writing < allowed(.seconds(8)))
    }

    /// One for a tag, also far from its beginning
    @Test func macrosAreCounted() {
        let image = "<img alt=\"Dad\" src=\"data:image/png;base64," + String(repeating: "QUJDREVG", count: 1_000) + "\""
        #expect(EditedCopy.macros(in: image + " data-a=\"1\"><i data-type=\"x\">a</i>") == 0)
        #expect(EditedCopy.macros(in: image + " DATA-type=\"mention\" data-member-id=\"1\">data-member-id=</a data-member-id=\"1\">") == 1)
        #expect(
            EditedCopy.macros(
                in:
                    "<p><ac:structured-macro data-macro-name=\"b\"></ac:structured-macro><b data-node-type=\"inlineCard\"<b data-node-type=\"other\""
            ) == 2
        )
    }

    /// An app that reads its macros from HTML gets the ones that were not touched.
    @Test func macrosAndPrivateData() throws {
        func open(_ html: String, _ other: [ClipFormats.Entry] = []) throws -> (EditedCopy, TextEditor) {
            let formats = try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))] + other]))
            guard case .formatted(let text) = FormattedText.read(formats, text: "") else { throw CocoaError(.formatting) }
            return (EditedCopy(formats, shown: text), TextEditor(text))
        }
        let body = "<p>Ask <span data-node-type=\"mention\" data-mention-id=\"1\">@gardener</span> about <b>it</b></p>"
        for (html, loses) in [("<div data-pm-slice=\"1 1 []\">\(body)</div>", false), (body, true), ("<p>Ask <b>me</b></p>", false)] {
            var (copy, editor) = try open(html)
            editor.replace(0, 0..<3, "Tell")
            #expect(copy.write(editor.text).losesMacros == loses && !copy.losesPrivateData)
        }
        #expect(try open(body, [.init(type: "com.example.private", data: Data([1]))]).0.losesPrivateData)
        #expect(try !open(body, [.init(type: "public.utf8-plain-text", data: Data("a".utf8))]).0.losesPrivateData)
    }
}
