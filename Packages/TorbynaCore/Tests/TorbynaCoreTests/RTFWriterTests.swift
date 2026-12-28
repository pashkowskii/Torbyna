import AppKit
import Testing

@testable import TorbynaCore

/// Made-up documents
enum SampleRTF: String, CaseIterable, CustomTestStringConvertible {
    case textEditor, word, package

    var testDescription: String { rawValue }
    var isPacked: Bool { self == .package }
    var data: Data {
        switch self {
        case .textEditor: Self.document
        case .word: Data(Self.wordDocument.utf8)
        case .package:
            FileWrapper(directoryWithFileWrappers: [
                "TXT.rtf": FileWrapper(regularFileWithContents: Self.document),
                "a.png": FileWrapper(regularFileWithContents: Data([1, 2, 3, 4]))
            ]).serializedRepresentation!
        }
    }

    private static let document: Data = {
        let t = NSMutableAttributedString()
        func add(_ s: String, _ a: [NSAttributedString.Key: Any]) { t.append(NSAttributedString(string: s, attributes: a)) }
        let gray = NSColor(srgbRed: 0.45, green: 0.45, blue: 0.45, alpha: 1)
        let st = NSMutableParagraphStyle()
        st.lineSpacing = 4
        st.firstLineHeadIndent = 12
        let g = NSFont(name: "Georgia", size: 13)!
        let gb = NSFont(name: "Georgia-Bold", size: 13)!
        add("Звіт про сад\n", [.font: NSFont(name: "Georgia", size: 28)!, .foregroundColor: gray])
        add("Посадили ", [.font: g, .paragraphStyle: st])
        add("сорок", [.font: gb, .paragraphStyle: st, .backgroundColor: NSColor(srgbRed: 1, green: 1, blue: 0.8, alpha: 1)])
        add(" троянд {і} one \\ two 🌷 — café.\n", [.font: g, .paragraphStyle: st])
        let item = NSMutableParagraphStyle()
        item.textLists = [NSTextList(markerFormat: .disc, options: 0)]
        add("\t•\tперше\n\t•\tsecond item\n", [.font: NSFont(name: "Verdana", size: 11)!, .paragraphStyle: item])
        let table = NSTextTable()
        table.numberOfColumns = 2
        for (i, s) in ["Місце", "Rows", "Північ", "4"].enumerated() {
            let p = NSMutableParagraphStyle()
            p.textBlocks = [NSTextTableBlock(table: table, startingRow: i / 2, rowSpan: 1, startingColumn: i % 2, columnSpan: 1)]
            add(s + "\n", [.font: g, .paragraphStyle: p])
        }
        add("дивись ", [.font: g])
        add("тут", [.font: g, .link: URL(string: "https://example.com/a")!])
        add(" кінець\n", [.font: g, .underlineStyle: 1])
        return t.rtf(from: NSRange(location: 0, length: t.length), documentAttributes: [:])!
    }()

    private static let wordDocument = #"""
        {\rtf1\adeflang1025\ansi\ansicpg1251\uc1\adeff0\deff0{\fonttbl{\f0\fbidi \froman\fcharset204\fprq2{\*\panose 02020603050405020304}Times New Roman;}{\f1\fswiss\fcharset0 Aptos;}{\f2\fswiss\fcharset204 Aptos Cyr;}{\f3\fnil\fcharset2 Symbol;}}{\colortbl;\red0\green0\blue0;\red192\green0\blue0;}
        {\stylesheet{\ql \f0\fs24 \snext0 Normal;}{\s1\b\fs40 heading 1;}}{\*\generator Made up;}{\info{\title Nothing}{\author Nobody}}\paperw11906\margl1440
        {\*\bkmkstart a}\pard\plain \s1\ql\sb360 \b\f2\fs40 {\rtlch\fcs1 \af0 \ltrch\fcs0 \lang1058 \'c7\'e2\'b3\'f2 \'ef\'f0\'ee \'f1\'e0\'e4}{\par }\pard\plain \ql \f1\fs24
        {\insrsid1 Plain \{braces\} and }{\b\insrsid2 bold}{\f2\'20\'f2\'e0 \'f9\'e5 }{\cf2\ul red line}{\lang1058 \u1108\'ba\u1111\'bf \u8217\'92 \endash  \u-10179\'3f\u-8249\'3f done}{\par }
        {\listtext\pard\plain\f3 \'b7\tab}\pard \ql\fi-360\li720 {\f2\'cf\'e5\'f0\'f8\'e8\'e9}{\par }{\listtext\pard\plain\f3 \'b7\tab}{second one}{\par }\pard \ql
        {\field{\*\fldinst { HYPERLINK "https://example.com/b" }}{\fldrslt {\ul\cf2 the link}}}{ after\line next line\par }\trowd\cellx3000\cellx6000 \pard\intbl {A1\cell B1\cell }\row \trowd\cellx3000\cellx6000 \pard\intbl {A2\cell B2\cell }\row \pard {The end\par }}
        """#
}

/// The system does not like to look for fonts in many threads at the same time.
@Suite(.serialized) struct RTFWriterTests {
    private func open(_ sample: SampleRTF) throws -> (RTFWriter, FormattedText) {
        let formats = try #require(ClipFormats([[.init(type: sample.isPacked ? "com.apple.flat-rtfd" : "public.rtf", data: sample.data)]]))
        guard case .formatted(let text) = FormattedText.read(formats, text: "") else { throw CocoaError(.formatting) }
        return (try #require(RTFWriter(sample.data, isPacked: sample.isPacked, shown: text)), text)
    }

    private func lines(_ data: Data, _ sample: SampleRTF) throws -> [String] {
        try #require(try RTFReader.paragraphs(data, isPacked: sample.isPacked)).map {
            ($0.marker ?? "") + " " + $0.runs.map(\.text).joined()
        }
    }

    private func lines(_ text: EditedText) -> [String] {
        text.paragraphs.map { ($0.content.marker ?? "") + " " + $0.content.runs.map(\.text).joined() }
    }

    @Test(arguments: SampleRTF.allCases) func nothingChanged(_ sample: SampleRTF) throws {
        let (writer, text) = try open(sample)
        #expect(try lines(#require(writer.write(EditedText(text))), sample) == lines(EditedText(text)))
    }

    /// Every word can be changed. The rest of the file stays: its look is compared by the writer itself.
    @Test(arguments: SampleRTF.allCases) func oneWord(_ sample: SampleRTF) throws {
        let (writer, text) = try open(sample)
        for index in text.paragraphs.indices {
            let signs = Array(TextEditor(text).string(index).unicodeScalars)
            var start = 0
            while start < signs.count {
                guard signs[start] != " " else {
                    start += 1
                    continue
                }
                var end = start
                while end < signs.count, signs[end] != " " { end += 1 }
                defer { start = end }
                for (range, new) in [(start..<end, "нове {слово} \\\\ x"), (start..<end, "12"), (end..<end, " ще🌷"), (start..<start, "а")] {
                    var editor = TextEditor(text)
                    editor.replace(index, range, new)
                    let data = try #require(writer.write(editor.text), "\(sample) paragraph \(index), letters \(range)")
                    #expect(try lines(data, sample) == lines(editor.text))
                }
            }
        }
    }

    @Test(arguments: SampleRTF.allCases) func paragraphs(_ sample: SampleRTF) throws {
        let (writer, text) = try open(sample)
        var done = 0
        for index in text.paragraphs.indices {
            let count = TextEditor(text).count(index)
            let next = index + 1 < text.paragraphs.count ? text.paragraphs[index + 1] : nil
            var changes: [(String, (inout TextEditor) -> Void)] = [
                ("split", { $0.split(index, at: count / 2) }),
                (
                    "new",
                    {
                        $0.split(index, at: count)
                        $0.replace(index + 1, 0..<0, "новий")
                    }
                )
            ]
            if text.paragraphs[index].cell == nil { changes.append(("delete", { $0.delete(index..<(index + 1)) })) }
            if let next, next.cell == text.paragraphs[index].cell { changes.append(("join", { $0.join(index) })) }
            for (name, change) in changes {
                var editor = TextEditor(text)
                change(&editor)
                guard let data = writer.write(editor.text) else { continue }
                done += 1
                #expect(try lines(data, sample) == lines(editor.text), "\(sample), \(name) of paragraph \(index)")
            }
        }
        // Only what changes the look of a paragraph has no RTF.
        #expect(done >= 22)
    }

    @Test func strangeNumbers() throws {
        let start = #"{\rtf1\ansi"#
        for number in ["-1", "0", "99999999999", ""] {
            #expect(RTFPlaces(Data((start + "\\ansicpg\(number) \\b one}").utf8))?.letters.count == 3, "\(number)")
        }
        for number in ["9223372036854775807", "-1", "3"] { _ = RTFPlaces(Data((start + "\\bin\(number) one}").utf8)) }

        let formats = try #require(
            ClipFormats([[.init(type: "public.rtf", data: Data(#"{\rtf1\ansi\ansicpg-1{\fonttbl\f0 Helvetica;}\f0 one {\b two}}"#.utf8))]])
        )
        guard case .formatted(let text) = FormattedText.read(formats, text: "one two") else { throw CocoaError(.formatting) }
        #expect(EditedCopy(formats, shown: text).write(EditedText(text)).text == "one two")
    }

    /// There may be no RTF, but never a wrong one.
    @Test(arguments: SampleRTF.allCases, SeededRandom.seeds) func randomChanges(_ sample: SampleRTF, _ seed: Int) throws {
        let (writer, text) = try open(sample)
        var editor = TextEditor(text)
        var random = SeededRandom(state: UInt64(seed))
        var steps: [String] = []
        for step in 1...8 {
            steps.append(editor.changeSomething(&random))
            guard editor.text.hasLetters, let data = writer.write(editor.text) else { continue }
            #expect(try lines(data, sample) == lines(editor.text), "\(sample), seed \(seed), step \(step): \(steps)")
        }
    }
}
