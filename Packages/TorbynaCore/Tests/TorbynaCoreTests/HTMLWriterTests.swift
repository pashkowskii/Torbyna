import Foundation
import Testing

@testable import TorbynaCore

/// The same numbers on every run, so a failure can be repeated.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    /// `EDITOR_SEEDS=100` tries more of them.
    static let seeds = 1...(ProcessInfo.processInfo.environment["EDITOR_SEEDS"].flatMap(Int.init) ?? 8)

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        var value = state
        value ^= value >> 33
        value = value &* 0xFF51_AFD7_ED55_8CCD
        return value ^ value >> 33
    }
}

/// Made-up pages in the manner of real apps
enum SamplePage: String, CaseIterable, CustomTestStringConvertible {
    case word, gdocs, confluence, slack, github, broken, crlf

    var testDescription: String { rawValue }
    var html: String {
        get throws {
            try String(
                contentsOf: #require(Bundle.module.url(forResource: rawValue, withExtension: "html", subdirectory: "Samples/Pages")),
                encoding: .utf8
            )
        }
    }
}

/// What the user does with a text, without a view
struct TextEditor {
    typealias Paragraph = FormattedText.Paragraph
    typealias Run = FormattedText.Run

    let original: FormattedText
    let lists: NumberedLists
    var text: EditedText

    init(_ original: FormattedText) { (self.original, lists, text) = (original, NumberedLists(original), EditedText(original)) }

    func count(_ index: Int) -> Int { text.paragraphs[index].content.runs.reduce(0) { $0 + $1.text.unicodeScalars.count } }
    func string(_ index: Int) -> String { text.paragraphs[index].content.runs.map(\.text).joined() }
    private func letters(_ index: Int) -> [EditedLetter] { EditedLetter.all(text.paragraphs[index].content) }

    private mutating func set(_ index: Int, _ letters: some Sequence<EditedLetter>) {
        text.paragraphs[index].content = Paragraph(
            like: text.paragraphs[index].content,
            runs: letters.map { Run(String($0.sign), style: $0.style, picture: $0.picture) }
        )
    }

    /// New letters have the style of the first replaced one, or of the one before them.
    mutating func replace(_ index: Int, _ range: Range<Int>, _ new: String) {
        var letters = letters(index)
        let near = range.isEmpty ? (range.lowerBound > 0 ? letters[range.lowerBound - 1] : letters.first) : letters[range.lowerBound]
        letters.replaceSubrange(range, with: new.unicodeScalars.map { EditedLetter(sign: $0, style: near?.style ?? .init()) })
        set(index, letters)
    }

    mutating func split(_ index: Int, at place: Int) {
        let letters = letters(index)
        var second = text.paragraphs[index]
        if second.content.marker == "☑" { second.content.marker = "☐" }
        // A new line after a heading is a usual text.
        if place == letters.count, case .heading = second.content.kind { second.content = .body(in: second.content.cell) }
        text.paragraphs.insert(second, at: index + 1)
        set(index, letters[..<place])
        set(index + 1, letters[place...])
        text.countAgain(lists)
    }

    mutating func join(_ index: Int) {
        set(index, letters(index) + letters(index + 1))
        text.paragraphs.remove(at: index + 1)
        text.countAgain(lists)
    }

    mutating func delete(_ range: Range<Int>) {
        text.paragraphs.removeSubrange(range)
        text.countAgain(lists)
    }

    /// One change that the preview allows
    /// - Returns: what was done, without the text
    mutating func changeSomething(_ random: inout SeededRandom) -> String {
        for _ in 0..<50 {
            let index = Int.random(in: text.paragraphs.indices, using: &random)
            let content = text.paragraphs[index].content
            let count = count(index)
            guard content.kind != .line else { continue }
            let place = Int.random(in: 0...count, using: &random)
            let end = Int.random(in: place...min(place + 12, count), using: &random)
            let next = index + 1 < text.paragraphs.count ? text.paragraphs[index + 1].content : nil
            switch Int.random(in: 0..<10, using: &random) {
            case 0...3:
                let new = ["а", " ", "слово", "два слова ", "  ", "<b>&amp;", "🌷", ""].randomElement(using: &random)!
                if place == end, new.isEmpty { continue }
                replace(index, place..<end, new)
                return "\(index): \(place)..<\(end) with \(new.unicodeScalars.count)"
            case 4, 5:
                split(index, at: place)
                return "\(index): split at \(place) of \(count)"
            case 6:
                guard let next, next.kind != .line, next.cell == content.cell else { continue }
                join(index)
                return "\(index): join"
            case 7:
                let end = min(index + Int.random(in: 1...3, using: &random), text.paragraphs.count)
                guard text.paragraphs[index..<end].allSatisfy({ $0.content.cell == nil }), end - index < text.paragraphs.count else {
                    continue
                }
                delete(index..<end)
                return "\(index): delete \(end - index)"
            case 8 where content.marker != nil:
                makeBody(index)
                return "\(index): body"
            case 9 where content.kind == .body && place < end:
                text.paragraphs[index].content = Paragraph(
                    like: content,
                    runs: letters(index).enumerated().map { offset, letter in
                        var style = letter.style
                        if place..<end ~= offset, letter.picture == nil { style.isBold = true }
                        return Run(String(letter.sign), style: style, picture: letter.picture)
                    }
                )
                return "\(index): bold \(place)..<\(end)"
            default: continue
            }
        }
        return "nothing"
    }

    /// Backspace at the start of an item, and a new line in an empty one
    mutating func makeBody(_ index: Int) {
        text.paragraphs[index].content = Paragraph(
            like: .body(in: text.paragraphs[index].content.cell),
            runs: text.paragraphs[index].content.runs
        )
        text.countAgain(lists)
    }
}

struct HTMLWriterTests {
    private func open(_ page: SamplePage) throws -> (HTMLWriter, FormattedText, [UInt8]) {
        let html = try page.html
        guard
            case .formatted(let text) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        return (try #require(HTMLWriter(html, shown: text)), text, Array(html.utf8))
    }

    /// What of the page may change at most
    private func span(_ writer: HTMLWriter, _ index: Int, _ text: FormattedText) -> Range<Int> {
        let first = writer.page.paragraphs.count - text.paragraphs.count
        let raw =
            (0...first).first {
                writer.page.paragraphs[$0 + index].runs.map(\.text).joined() == text.paragraphs[index].runs.map(\.text).joined()
            } ?? 0
        let places = writer.page.origins[raw + index].flatMap(\.places)
        let start = writer.page.paragraphs[raw + index].origin.start
        return (places.map(\.lowerBound).min() ?? start)..<(places.map(\.upperBound).max() ?? start)
    }

    /// Every link of the page moves into the new style. No empty one is left behind.
    @Test func styleOfAWholePage() throws {
        let html =
            (0..<2_000).map { "<p>Line \($0) <b>word</b> <a href=\"https://example.com/\($0)\">site</a></p>" }.joined()
            + "<p>end<a href=\"https://example.com/empty\"></a></p>"
        guard
            case .formatted(let shown) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        let writer = try #require(HTMLWriter(html, shown: shown))
        let lists = NumberedLists(shown)
        let last = shown.paragraphs.count - 1
        var text = EditedText(shown)
        var result: HTMLWriter.Result?
        _ = text.apply(try #require(text.applying(.mark(.bold), to: TextSelection(TextPlace(0, 0), TextPlace(last, 3)), lists)), lists)
        let time = ContinuousClock().measure { result = writer.write(text) }
        #expect(result?.isWrittenAnew == false && time < allowed(.seconds(3)))
        #expect(
            result?.html.matches(of: /<a [^>]*>(?:<\/?b>)*<\/a>/).map { String($0.output) } == [
                "<a href=\"https://example.com/empty\"></a>"
            ]
        )
    }

    /// The words in a value may look like another attribute.
    @Test func attributesOfATag() {
        #expect(HTMLPage.tag("<a title=\"the id of it\" id=\"x\">", "id", nil) == "<a title=\"the id of it\">")
        #expect(HTMLPage.tag("<a title='a id=1' ID=x href=y>", "id", "2") == "<a title='a id=1' href=y id=\"2\">")
        #expect(HTMLPage.tag("<col span=2/>", "span", nil) == "<col>")
        #expect(HTMLPage.tag("<col width=\"5\"/>", "span", "2") == "<col width=\"5\" span=\"2\"/>")
        #expect(HTMLPage.tag("<img alt=\"a>b\" id=1>", "id", nil) == "<img alt=\"a>b\">")
        let css = HTMLPage.tag("<p title='a style=\"color:red\"' style=\"margin:0\">", css: [(["color"], "blue")])
        #expect(css.hasPrefix("<p title='a style=\"color:red\"' style=\"margin:0") && css.contains("blue"))
    }

    @Test(arguments: SamplePage.allCases) func placesDoNotChangeTheReading(_ page: SamplePage) throws {
        let html = try page.html
        let (traced, _) = try HTMLReader.traced(html)
        #expect(traced == (try HTMLReader.paragraphs(html)))
        #expect(traced.allSatisfy { paragraph in paragraph.runs.allSatisfy { $0.origins.all.count == $0.text.unicodeScalars.count } })
    }

    @Test(arguments: SamplePage.allCases) func nothingChanged(_ page: SamplePage) throws {
        let (writer, text, bytes) = try open(page)
        let result = writer.write(EditedText(text))
        #expect(Array(result.html.utf8) == bytes && !result.isWrittenAnew)
    }

    /// Words are counted from the first one to the last one. Everything outside the paragraph stays the same byte for byte.
    @Test(arguments: SamplePage.allCases) func oneWord(_ page: SamplePage) throws {
        let (writer, text, bytes) = try open(page)
        for index in text.paragraphs.indices where text.paragraphs[index].kind != .line {
            let editor = TextEditor(text)
            let signs = Array(editor.string(index).unicodeScalars)
            let own = span(writer, index, text)
            var words: [Range<Int>] = []
            var start: Int?
            for place in 0...signs.count {
                if place < signs.count, signs[place] != " ", signs[place] != "\u{FFFC}" {
                    start = start ?? place
                } else if let first = start {
                    words.append(first..<place)
                    start = nil
                }
            }
            for word in words {
                for (range, new) in [
                    (word, "нове <&> слово"), (word, ""), (word.upperBound..<word.upperBound, " ще 🌷"),
                    (word.lowerBound..<word.lowerBound, "а")
                ] {
                    var editor = editor
                    editor.replace(index, range, new)
                    let result = writer.write(editor.text)
                    let written = Array(result.html.utf8)
                    let tail = bytes.count - own.upperBound
                    let isOutsideSame =
                        written.count >= own.lowerBound + tail && written[..<own.lowerBound] == bytes[..<own.lowerBound]
                        && written.suffix(tail) == bytes.suffix(tail)
                    #expect(!result.isWrittenAnew && (isOutsideSame || result.level > 0), "\(page) paragraph \(index), letters \(range)")
                }
            }
        }
    }

    @Test(arguments: SamplePage.allCases) func paragraphs(_ page: SamplePage) throws {
        let (writer, text, _) = try open(page)
        func check(_ what: String, _ index: Int, _ change: (inout TextEditor) -> Void) {
            var editor = TextEditor(text)
            change(&editor)
            let result = writer.write(editor.text)
            #expect(!result.isWrittenAnew || page == .broken, "\(page), \(what) of paragraph \(index)")
        }
        for index in text.paragraphs.indices where text.paragraphs[index].kind != .line {
            let count = TextEditor(text).count(index)
            let paragraph = text.paragraphs[index]
            let next = index + 1 < text.paragraphs.count ? text.paragraphs[index + 1] : nil
            for place in Set([0, count / 2, count]) {
                check("split at \(place == 0 ? "start" : place == count ? "end" : "middle")", index) { $0.split(index, at: place) }
            }
            check("split and type", index) {
                $0.split(index, at: count)
                $0.replace(index + 1, 0..<0, "новий рядок")
            }
            if let next, next.kind != .line, next.cell == paragraph.cell { check("join", index) { $0.join(index) } }
            if paragraph.cell == nil { check("delete", index) { $0.delete(index..<(index + 1)) } }
            if paragraph.marker != nil {
                check("no sign", index) { $0.makeBody(index) }
                check("end of the list", index) {
                    $0.split(index, at: count)
                    $0.makeBody(index + 1)
                }
                check("end of the list and text", index) {
                    $0.split(index, at: count)
                    $0.makeBody(index + 1)
                    $0.replace(index + 1, 0..<0, "після списку")
                }
            }
            check("clear", index) { $0.replace(index, 0..<count, "") }
        }
    }

    /// Many changes in a row, checked after every one. A failure names the seed, so it can be repeated.
    @Test(arguments: SamplePage.allCases, SeededRandom.seeds) func randomChanges(_ page: SamplePage, _ seed: Int) throws {
        let (writer, text, _) = try open(page)
        var editor = TextEditor(text)
        var random = SeededRandom(state: UInt64(seed))
        var steps: [String] = []
        var anew = 0
        for step in 1...40 {
            steps.append(editor.changeSomething(&random))
            guard editor.text.hasLetters else { break }
            let result = writer.write(editor.text)
            if result.isWrittenAnew { anew += 1 }
            let read = try HTMLReader.paragraphs(result.html)
            let lines = read.map(Self.line)
            let wanted = editor.text.paragraphs.map { Self.line($0.content) }
            // The empty paragraphs at the ends are not shown.
            let isFound =
                lines.count >= wanted.count
                && (0...(lines.count - wanted.count)).contains { Array(lines[$0..<($0 + wanted.count)]) == wanted }
            #expect(isFound, "\(page), seed \(seed), step \(step): \(steps.suffix(4))")
            if !isFound { return }
        }
        // Whole documents are written anew only where the tags of the page are broken.
        #expect(anew == 0 || page == .broken, "\(page), seed \(seed): \(anew) times")
    }

    private static func line(_ paragraph: FormattedText.Paragraph) -> String {
        // Every level of a list has its own dot.
        "\(paragraph.markerKind == .dot ? "•" : paragraph.marker ?? "") \(paragraph.level) \(paragraph.quote) \(paragraph.cell.map { "\($0.row).\($0.column)" } ?? "") "
            + paragraph.runs.map(\.text).joined()
    }
}
