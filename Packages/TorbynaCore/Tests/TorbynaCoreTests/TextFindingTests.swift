import Foundation
import Testing

@testable import TorbynaCore

struct TextFindingTests {
    @Test func places() {
        #expect(
            TextFinding.ranges(of: "ro", in: "Rose, rose, ROSE") == [
                NSRange(location: 0, length: 2), NSRange(location: 6, length: 2), NSRange(location: 12, length: 2)
            ]
        )
        #expect(TextFinding.ranges(of: "ї", in: "Їжак і їжа").map(\.location) == [0, 7])
        #expect(TextFinding.ranges(of: "aa", in: "aaaa").count == 2)
        #expect(TextFinding.ranges(of: "", in: "a").isEmpty && TextFinding.ranges(of: "b", in: "a").isEmpty)
        // A person inside a family is a part of one letter.
        #expect(
            TextFinding.ranges(of: "👩", in: "👩‍👩‍👧 and 👩") == [NSRange(location: 13, length: 2)]
                && TextFinding.ranges(of: "👩‍👩‍👧", in: "a👩‍👩‍👧").count == 1
        )
        // A blurred place is not found, also in part.
        #expect(TextFinding.ranges(of: "rose", in: "rose rose rose", hidden: [NSRange(location: 7, length: 2)]).map(\.location) == [0, 10])
    }

    @Test func replacing() throws {
        let html = "<p>rose <b>rose</b> and rose</p><table><tr><td>Rose</td><td>x</td></tr></table><pre>rose</pre>"
        guard
            case .formatted(let original) = FormattedText.read(
                try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                text: ""
            )
        else { throw CocoaError(.formatting) }
        var text = EditedText(original)
        let lists = NumberedLists(original)
        func place(_ index: Int, _ letter: Int) -> TextSelection { TextSelection(TextPlace(index, letter), TextPlace(index, letter + 4)) }
        let edit = try #require(text.replacing([place(0, 0), place(0, 5), place(0, 14), place(1, 0)], with: "lily bud"))
        _ = text.apply(edit, lists)
        #expect(text.plainText == "lily bud lily bud and lily bud\nlily bud\tx\nrose")
        #expect(edit.cursor == TextPlace(1, 8))
        #expect(text.paragraphs[0].content.runs.filter(\.style.isBold).map(\.text) == ["lily bud"])
        #expect(
            HTMLWriter(html, shown: original)?.write(text).html.replacingOccurrences(of: "<b></b>", with: "")
                == "<p>lily bud <b>lily bud</b> and lily bud</p><table><tr><td>lily bud</td><td>x</td></tr></table><pre>rose</pre>"
        )
        let short = try #require(
            text.replacing([TextSelection(TextPlace(0, 0), TextPlace(0, 8)), TextSelection(TextPlace(0, 9), TextPlace(0, 17))], with: "")
        )
        _ = text.apply(short, lists)
        #expect(short.cursor == TextPlace(0, 1))
        #expect(text.replacing([], with: "x") == nil)
    }

    @Test func manyPlacesInOneParagraph() throws {
        let text = EditedText(.plain(String(repeating: "а б ", count: 14_000)))
        let places = TextFinding.ranges(of: "а", in: text.plainText).map {
            TextSelection(TextPlace(0, $0.location), TextPlace(0, NSMaxRange($0)))
        }
        var edit: ParagraphEdit?
        let time = ContinuousClock().measure { edit = text.replacing(places, with: "ї") }
        #expect(places.count == 10_000 && time < allowed(.seconds(1)))
        let new = try #require(edit?.new.first).content.runs.map(\.text).joined()
        #expect(new == String(repeating: "ї б ", count: 10_000) + String(repeating: "а б ", count: 4_000))
    }

    @Test func length() {
        #expect(
            TextLength("Two words.\nТа ще три")
                == {
                    var length = TextLength()
                    (length.words, length.letters) = (5, 19)
                    return length
                }()
        )
        #expect(TextLength("") == TextLength())
        #expect(TextLength("👩‍👩‍👧 rose\u{FFFC}").letters == 6)
    }
}
