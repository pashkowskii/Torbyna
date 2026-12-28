import AppKit
import Testing
import TorbynaCore

@testable import Torbyna

/// Pictures, panels, folding blocks and statuses in the edited text. All texts are made up.
@MainActor @Suite(.serialized)
struct PictureEditingTests {
    private typealias Field = FormattedEditorTests.Field

    private static let link = "https://example.org/a.png"
    private static func picture(_ name: String = "a") -> String { #"<img src="https://example.org/\#(name).png" alt="\#(name)">"# }
    private func field(_ html: String) throws -> Field { try Field(FormattedEditorTests.read(html)) }
    private func letter(_ field: Field, _ number: Int = 0) -> Int {
        var place = -1
        var text = field.view.string as NSString
        for _ in 0...number {
            place = text.range(of: "\u{FFFC}", range: NSRange(location: place + 1, length: text.length - place - 1)).location
        }
        _ = text
        text = ""
        return place
    }
    private func choose(_ field: Field, _ number: Int = 0) {
        field.view.setSelectedRange(NSRange(location: letter(field, number), length: 1))
    }
    private func count(_ field: Field) -> Int { field.view.edited.formatted.pictures.count }

    // MARK: Pictures

    @Test func aChosenPictureIsNotTypedOver() throws {
        let field = try field("<p>one <b>two</b></p><p>\(Self.picture())</p><p>end</p>")
        choose(field)
        let old = field.view.edited
        #expect(field.view.selectedPicture != nil && field.view.styleState.kind == .image && !field.view.styleState.hasStyles)
        field.type("x")
        field.type(" ")
        field.press(#selector(NSResponder.insertTab(_:)))
        field.press(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        for command in [TextCommand.mark(.bold), .heading(1), .list(.dots), .highlight(StylePalette.highlight), .clear, .status(.green)] {
            field.step { field.view.perform(command) }
        }
        #expect(field.view.edited == old && field.view.selectedPicture != nil)
        // The arrows leave it, ⇧Enter makes a paragraph after it.
        field.press(#selector(NSResponder.moveRight(_:)))
        #expect(field.view.selectedRange() == NSRange(location: letter(field) + 1, length: 0))
        choose(field)
        field.press(#selector(NSResponder.moveLeft(_:)))
        #expect(field.view.selectedRange() == NSRange(location: letter(field), length: 0))
        choose(field)
        field.press(#selector(NSResponder.insertNewline(_:)))
        field.type("new")
        #expect(
            field.view.edited.paragraphs.count == old.paragraphs.count + 1
                && field.view.edited.paragraphs[2].content.runs.map(\.text).joined() == "new" && count(field) == 1
        )
    }

    @Test func deletingAndBringingBack() throws {
        for html in [
            "<p>one <b>two</b></p><p>\(Self.picture())</p><p>end</p>", "<ul><li>a <b>b</b></li><li>c \(Self.picture()) d</li></ul>",
            "<table><tr><td><b>x</b></td><td>\(Self.picture())</td></tr><tr><td>y</td><td>z</td></tr></table>",
            #"<p>see <a href="https://example.org/"><b>this</b> \#(Self.picture())</a></p>"#
        ] {
            let field = try field(html)
            let old = field.view.edited
            #expect(count(field) == 1)
            choose(field)
            field.press(#selector(NSResponder.deleteBackward(_:)))
            #expect(
                count(field) == 0
                    && old.paragraphs.count { $0.content.cell != nil } == field.view.edited.paragraphs.count { $0.content.cell != nil }
            )
            field.view.takeBack()
            #expect(field.view.edited == old, "\(html)")
            field.view.repeatAgain()
            #expect(count(field) == 0)
        }
    }

    /// Nobody loses a picture by one key too many.
    @Test func backspaceAfterAPictureChoosesIt() throws {
        let field = try field("<p><b>one</b></p><p>\(Self.picture())</p><p>end</p>")
        field.view.setSelectedRange(NSRange(location: letter(field) + 1, length: 0))
        field.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(count(field) == 1 && field.view.selectedPicture != nil)
        field.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(count(field) == 0)
        field.view.takeBack()
        // From the beginning of the next paragraph too
        field.view.setSelectedRange(NSRange(location: (field.view.string as NSString).range(of: "end").location, length: 0))
        field.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(count(field) == 1 && field.view.selectedPicture != nil)
    }

    @Test func movesOverParagraphs() throws {
        let field = try field("<p>one <b>two</b></p><p>\(Self.picture())</p><p>end</p>")
        let old = field.view.edited
        choose(field)
        field.step { field.view.perform(.moveUp) }
        #expect(field.view.edited.formatted.paragraphs[0].runs.first?.picture != nil && field.view.selectedPicture != nil)
        field.step { field.view.perform(.moveDown) }
        #expect(field.view.edited.plainText == old.plainText)
        field.step { field.view.perform(.moveDown) }
        #expect(field.view.edited.formatted.paragraphs[2].runs.first?.picture != nil)
        while field.view.canUndo { field.view.takeBack() }
        #expect(field.view.edited == old)
    }

    @Test func itsMenuIsAboutThePicture() throws {
        let field = try field("<p>one <b>two</b></p><p>\(Self.picture())</p>")
        choose(field)
        let menu = ActionMenu()
        menu.addPicture(canEnlarge: false, L10n(.ukrainian)) {
        } delete: {
        } perform: { _ in
        }
        #expect(
            menu.items.filter { !$0.isSeparatorItem }.map(\.title) == [
                "Збільшити", "Перемістити вище", "Перемістити нижче", "Видалити зображення"
            ]
        )
        let first = try #require(menu.items.first)
        #expect((first.target as? any NSMenuItemValidation)?.validateMenuItem(first) == false)
        // A mark of a missing picture is chosen and deleted the same way, but there is nothing to enlarge.
        #expect(field.view.selectedPicture.map(field.view.canEnlarge) == false)
    }

    // MARK: Panels, folding blocks, statuses

    @Test func aFoldedBlockHidesOnlyWhatIsSeen() throws {
        let field = try field("<p>a <b>b</b></p><details><summary>More</summary><p>one</p><p>two</p></details><p>end</p>")
        let view = field.view
        let old = view.edited
        guard let manager = view.layoutManager, let container = view.textContainer else { return }
        func height() -> CGFloat {
            manager.ensureLayout(for: container)
            return manager.usedRect(for: container).height
        }
        let open = height()
        view.toggleFold(1)
        #expect(view.folds == [1] && height() < open - 50 && view.edited == old && field.reported == nil && !view.canUndo)
        // From the title to the text under the block, as with the open one
        let title = manager.lineFragmentUsedRect(
            forGlyphAt: manager.glyphIndexForCharacter(at: (view.string as NSString).range(of: "More").location),
            effectiveRange: nil
        )
        let end = manager.lineFragmentUsedRect(
            forGlyphAt: manager.glyphIndexForCharacter(at: (view.string as NSString).range(of: "end").location),
            effectiveRange: nil
        )
        #expect(abs(end.minY - title.maxY - FormattedLayout.spaceUnderBox) < 2)
        // The cursor never stands in what is not seen.
        field.put(after: "one")
        #expect(view.folds.isEmpty && abs(height() - open) < 1)
        // The changes before it move the number of its title.
        view.toggleFold(1)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        field.type("x")
        field.press(#selector(NSResponder.insertNewline(_:)))
        #expect(view.folds == [2])
    }

    @Test func stylesOfTheBlocks() throws {
        let field = try field("<p>one <b>two</b></p><p>three</p>")
        let old = field.view.edited
        field.put(after: "one")
        field.step { field.view.perform(.panel(.warning)) }
        #expect(field.view.edited.paragraphs[0].content.box == .panel(.warning) && field.view.styleState.box == .panel(.warning))
        // Enter goes on inside of it, a second one on an empty line leaves it.
        field.view.setSelectedRange(NSRange(location: 7, length: 0))
        field.press(#selector(NSResponder.insertNewline(_:)))
        #expect(field.view.edited.paragraphs[1].content.box == .panel(.warning))
        field.press(#selector(NSResponder.insertNewline(_:)))
        #expect(field.view.edited.paragraphs[1].content.box == nil)
        while field.view.canUndo { field.view.takeBack() }
        #expect(field.view.edited == old)
        field.select("three")
        field.step { field.view.perform(.status(.green)) }
        #expect(field.view.styleState.status == .green && field.view.edited.plainText.contains("three"))
        field.view.takeBack()
        #expect(field.view.edited == old)
    }
}
