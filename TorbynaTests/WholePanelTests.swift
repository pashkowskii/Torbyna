import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// The editor on the whole panel and the return to it. All texts are made up, and only named pasteboards are used.
@MainActor @Suite(.serialized)
struct WholePanelTests {
    private static let long =
        "<h2>Garden plan</h2><p>Water the <b>tulips</b> and roses.</p><ul><li>Buy seeds</li><li>Call Marta</li></ul>"
        + (1...80).map {
            "<p>Bed number \($0) needs water in the morning, a little earth and somebody who looks after it in the evening.</p>"
        }.joined()

    @MainActor private final class Panel {
        let model: PanelModel, repository: DatabaseClipRepository
        let item: ClipItem, newest: ClipItem
        var texts: [ClipCapture.Payload] = [], formats: [ClipFormats] = [], actions: [PrimaryAction] = []
        var outcome = PasteboardWriter.Outcome.written
        private(set) var window: NSWindow?

        init(_ content: String? = nil, html: String? = nil, type: ClipType = ClipType(.text), older: Int = 0) async throws {
            let now = Date()
            let formats = try html.map { try #require(ClipFormats([[.init(type: "public.html", data: Data($0.utf8))]])) }
            var text = content ?? ""
            if let formats, case .formatted(let formatted) = FormattedText.read(formats, text: "") { text = formatted.plainString }
            item = ClipItem(content: .text(text), type: type, sourceName: "Notes", lastCopiedAt: now - 5000)
            newest = ClipItem(content: .text("The newest one"), type: ClipType(.text), sourceName: "Notes", lastCopiedAt: now)
            let others = (0..<older).map {
                ClipItem(content: .text("Other \($0)"), type: ClipType(.text), sourceName: "Notes", lastCopiedAt: now - 10 - Double($0))
            }
            repository = try DatabaseClipRepository.temporary([item, newest] + others)
            if let formats { try await repository.setFormats(formats, id: item.id) }
            model = PanelModel(repository: repository, recording: .on)
            model.pasteboard = NSPasteboard.withUniqueName()
            model.onWrite = { [weak self] in
                self?.texts.append($0)
                return self?.outcome ?? .failed
            }
            model.onWriteFormats = { [weak self] in
                self?.formats.append($0)
                return self?.outcome ?? .failed
            }
            model.onChoose = { [weak self] in self?.actions.append($0) }
            await model.prepareForOpening(targetIsTerminal: false)
        }

        /// The same as the panel does: every opening has a view of its own.
        func show(width: CGFloat = 880) async {
            window?.contentView = nil
            window?.close()
            let new = NSWindow(
                contentRect: NSRect(x: -3000, y: 0, width: width, height: 560),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            new.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: PanelView(model: model))
            host.sizingOptions = []
            new.contentView = host
            new.orderFrontRegardless()
            window = new
            await rest()
        }

        func rest() async {
            try? await settle(.milliseconds(350))
            window?.contentView?.layoutSubtreeIfNeeded()
        }

        /// Many tests at once make the app slower than any fixed pause.
        func wait(_ condition: () throws -> Bool) async rethrows { for _ in 0..<40 where try !condition() { await rest() } }

        func edit() async throws -> CodeTextView {
            model.select(item.id)
            await model.waitForPreview()
            await model.perform(.edit)
            await rest()
            return try view
        }

        var view: CodeTextView {
            get throws {
                func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
                return try #require(window?.contentView.flatMap(find))
            }
        }

        /// The shortcut, a click outside or another app close the panel, and later it opens again.
        func reopen() async {
            model.panelClosed()
            await model.prepareForOpening(targetIsTerminal: false)
            await show()
        }

        /// The height of the line with the cursor over the top of the text
        func cursorHeight() throws -> CGFloat { try #require(try view.readingPlace(of: try view.selectedRange().location)).distance }

        deinit { MainActor.assumeIsolated { window?.close() } }
    }

    /// Between the edges of the block, whatever a scroller takes
    private func isInTheMiddle(_ view: CodeTextView) -> Bool {
        abs(view.textContainerOrigin.x - 113) <= 1 && view.textContainerOrigin.y == 22
            && abs((view.textContainer?.size.width ?? 0) - 630) <= 1
    }

    // MARK: Menus of the row

    /// The groups of buttons change while the panel grows and shrinks, and a menu needs a button that is still there.
    @Test func menusOpenUnderButtonsThatAreShown() async throws {
        let panel = try await Panel(html: Self.long)
        await panel.show()
        _ = try await panel.edit()
        for _ in 0..<2 {
            try await expectMenusHavePlaces(panel, count: 3)
            await panel.model.toggleWholePanel()
            await panel.rest()
            #expect(panel.model.isWholePanel)
            try await expectMenusHavePlaces(panel, count: 4)
            await panel.model.toggleWholePanel()
            await panel.rest()
        }
    }

    private func expectMenusHavePlaces(_ panel: Panel, count: Int) async throws {
        func places(_ view: NSView) -> [MenuAnchorView.PlaceView] {
            (view as? MenuAnchorView.PlaceView).map { [$0] } ?? view.subviews.flatMap(places)
        }
        let content = try #require(panel.window?.contentView)
        // A button that is fading out has no menu of its own any more.
        await panel.wait { places(content).allSatisfy { $0.anchor.view === $0 } }
        let found = places(content)
        #expect(found.count >= count)
        for place in found { #expect(place.anchor.view === place) }
    }

    // MARK: There and back

    @Test func theSameTextViewGrows() async throws {
        let panel = try await Panel(html: Self.long)
        await panel.show()
        let view = try await panel.edit()
        let string = view.string as NSString
        view.setSelectedRange(string.range(of: "tulips"))
        panel.model.styles.perform(.mark(.italic))
        view.setSelectedRange(string.range(of: "number 40"))
        view.scrollRangeToVisible(view.selectedRange())
        let height = try panel.cursorHeight()
        let columnWidth = try #require(view.enclosingScrollView?.frame.width)

        await panel.model.perform(.toggleWholePanel)
        await panel.rest()
        try await panel.wait { try panel.view.enclosingScrollView?.frame.width == 856 }
        let whole = try panel.view
        let scroll = try #require(whole.enclosingScrollView)
        #expect(panel.model.isWholePanel && whole === view && scroll.frame.width == 856 && columnWidth < 400)
        // 620 for the letters in the middle, 22 above them
        #expect(isInTheMiddle(whole) && whole.selectedRange() == string.range(of: "number 40"))
        #expect(try abs(panel.cursorHeight() - height) < 2)
        #expect(whole.undoManager?.canUndo == true && panel.model.isEdited(panel.item.id))

        await panel.model.perform(.escape)
        await panel.rest()
        #expect(try !panel.model.isWholePanel && panel.model.focus == .text && panel.view === view && view.isEditable)
        #expect(
            try view.selectedRange() == string.range(of: "number 40") && abs(panel.cursorHeight() - height) < 2
                && view.textContainerInset == NSSize(width: 9, height: 14)
        )
        panel.model.styles.undo()
        #expect(!panel.model.isEdited(panel.item.id))
        await panel.model.perform(.escape)
        #expect(panel.model.focus == .list)
    }

    /// Under a short text there is a lot of room. A click there puts the cursor to the end, and a right click has the menu.
    @Test(arguments: ["Two words", "<p>Two <b>words</b></p>"]) func shortTextTakesTheWholeBlock(_ content: String) async throws {
        let isFormatted = content.hasPrefix("<")
        let panel = try await Panel(isFormatted ? nil : content, html: isFormatted ? content : nil)
        await panel.show()
        let view = try await panel.edit()
        let scroll = try #require(view.enclosingScrollView)
        #expect(view.frame.height == scroll.contentSize.height)
        for _ in 0..<2 {
            await panel.model.perform(.toggleWholePanel)
            await panel.rest()
            #expect(view.frame.height == scroll.contentSize.height && scroll.contentView.bounds.minY == 0)
            let point = view.convert(NSPoint(x: view.frame.midX, y: view.frame.height - 20), to: nil)
            #expect(try view.window?.contentView?.hitTest(point) === panel.view)
        }
        view.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        await panel.rest()
        #expect(view.frame.height == scroll.contentSize.height)
    }

    @Test func plainTextGrowsToo() async throws {
        let text = (1...120).map { "Line \($0) of a letter that nobody has written yet, but it is long enough to break in the column" }
            .joined(separator: "\n")
        let panel = try await Panel(text)
        await panel.show()
        // Also without the cursor in the text
        panel.model.select(panel.item.id)
        await panel.model.perform(.toggleWholePanel)
        await panel.rest()
        try await panel.wait { try isInTheMiddle(panel.view) }
        let view = try panel.view
        #expect(panel.model.isWholePanel && panel.model.focus == .text && !(view is FormattedTextView) && view.isEditable)
        #expect(isInTheMiddle(view))
        view.setSelectedRange((view.string as NSString).range(of: "Line 70"))
        view.scrollRangeToVisible(view.selectedRange())
        let height = try panel.cursorHeight()
        await panel.model.perform(.toggleWholePanel)
        await panel.rest()
        #expect(
            try !panel.model.isWholePanel && view.selectedRange().location == (view.string as NSString).range(of: "Line 70").location
                && abs(panel.cursorHeight() - height) < 2
        )
        // The beginning stays the beginning.
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
        await panel.model.perform(.toggleWholePanel)
        await panel.rest()
        #expect(view.enclosingScrollView?.contentView.bounds.minY == 0 && view.selectedRange().location == 3)
    }

    /// A busy app may show the text for the first time when the panel is already whole.
    @Test func plainTextThatWasNeverInTheColumn() async throws {
        let panel = try await Panel("A letter that nobody has written yet")
        await panel.model.openWholePanel(panel.item.id)
        await panel.show()
        #expect(try panel.model.isWholePanel && isInTheMiddle(panel.view))
    }

    @Test func aWideTableTakesTheRoomBesideTheText() async throws {
        let row = "<tr>" + (1...9).map { "<td>Greenhouse\($0)</td>" }.joined() + "</tr>"
        let panel = try await Panel(html: "<p>Before</p><table>\(row)\(row)</table>")
        await panel.show()
        await panel.model.openWholePanel(panel.item.id)
        await panel.rest()
        let view = try panel.view
        #expect(view.textContainerOrigin.x < 113 && view.textContainerOrigin.x >= 9)
    }

    @Test func onlyTextsWithTheRowOfStyles() async throws {
        let panel = try await Panel("let garden = 1\nprint(garden)", type: .code(.swift))
        panel.model.select(panel.item.id)
        await panel.model.perform(.toggleWholePanel)
        #expect(!panel.model.isWholePanel && panel.model.focus == .list)
        let summaries = panel.model.list.items
        #expect(summaries.map(panel.model.offersWholePanel) == [true, false])
    }

    // MARK: Keys

    @Test func keysOfTheHiddenColumnsWait() {
        let whole = PanelKeyMap.Place.wholePanel()
        func command(_ code: UInt16, _ character: String, _ modifiers: NSEvent.ModifierFlags = [], _ place: PanelKeyMap.Place)
            -> PanelCommand?
        { PanelKeyMap.command(keyCode: code, character: character, modifiers: modifiers, place: place) }
        #expect(command(36, "\r", [], whole) == nil && command(36, "\r", .option, whole) == nil)
        #expect(
            command(36, "\r", .shift, whole) == .lineBreak && command(36, "\r", .command, whole) == .primary
                && command(76, "\r", [.command, .shift], whole) == .copy
        )
        for (code, character) in [(2, "d"), (14, "e"), (17, "t"), (35, "p"), (43, ","), (18, "1"), (25, "9")] as [(UInt16, String)] {
            #expect(command(code, character, .command, whole) == .nothing, "\(character)")
        }
        #expect(command(1, "s", [.command, .control], whole) == .nothing && command(53, "\u{1B}", [], whole) == .escape)
        #expect(
            command(38, "j", .command, whole) == .convert && command(8, "c", [.command, .shift], whole) == .copyOtherForm
                && command(9, "v", [.command, .option, .shift], whole) == .pastePlain
        )
        #expect(
            command(11, "b", .command, whole) == .style(.mark(.bold)) && command(40, "k", .command, whole) == .openLink
                && command(48, "\t", .control, whole) == .enterStyles
        )
        #expect(command(6, "z", .command, whole) == nil && command(6, "z", .command, .wholePanel(canUndoReset: true)) == .undoReset)
        // Everything else belongs to the text.
        #expect(
            command(8, "c", .command, whole) == nil && command(0, "a", .command, whole) == nil && command(125, "", [], whole) == nil
                && command(48, "\t", [], whole) == nil
        )
        for place in [
            whole, .history(.list, hasQuery: false), .history(.text, hasQuery: false, canStyle: true), .history(.search, hasQuery: true)
        ] { #expect(command(3, "f", [.command, .control], place) == .toggleWholePanel) }
        #expect(
            command(36, "\r", [], .imageOverText) == .nothing && command(36, "\r", .command, .imageOverText) == .primary
                && command(49, " ", [], .imageOverText) == .closeImage
        )
        #expect(
            Shortcut(keyCode: 3, modifiers: [.command, .control]).problem(isTaken: { _ in false })
                == .usedInPanel(Shortcut(keyCode: 3, modifiers: [.command, .control]))
        )
    }

    @Test func enterIsANewParagraphAndShiftEnterALineBreak() async throws {
        let panel = try await Panel(html: "<p>one</p><p><b>two</b></p>")
        await panel.show()
        await panel.model.openWholePanel(panel.item.id)
        await panel.rest()
        let view = try #require(try panel.view as? FormattedTextView)
        view.setSelectedRange(NSRange(location: 3, length: 0))
        await panel.model.perform(.lineBreak)
        // A paragraph without a gap under it
        #expect(view.edited.paragraphs.map(\.content.hasGap) == [false, true, true])
        view.insertNewline(nil)
        #expect(view.edited.paragraphs.map(\.content.hasGap) == [false, true, true, true] && panel.actions.isEmpty)
        await panel.model.perform(.primary)
        #expect(panel.actions == [.copy] && panel.formats.count == 1)
    }

    // MARK: The way out

    @Test func theColumnsReturnWithAnErrorOrAnotherItem() async throws {
        let panel = try await Panel(html: Self.long)
        await panel.model.openWholePanel(panel.item.id)
        panel.outcome = .failed
        await panel.model.perform(.primary)
        #expect(!panel.model.isWholePanel && panel.model.banners.contains(.copyFailed) && panel.actions.isEmpty)
        panel.model.copyProblem = nil
        await panel.model.openWholePanel(panel.item.id)
        #expect(panel.model.isWholePanel)
        panel.model.select(panel.newest.id)
        #expect(!panel.model.isWholePanel)
        await panel.model.waitForPreview()
        await panel.model.perform(.edit)
        #expect(!panel.model.isWholePanel && panel.model.showsStyleRow)
    }

    @Test func theLinkFieldStaysOnTheWholePanel() async throws {
        let panel = try await Panel(html: Self.long)
        await panel.show()
        await panel.model.openWholePanel(panel.item.id)
        await panel.rest()
        let view = try panel.view
        view.setSelectedRange((view.string as NSString).range(of: "roses"))
        await panel.model.perform(.openLink)
        #expect(panel.model.isWholePanel && panel.model.keyPlace == .link)
        await panel.model.perform(.escape)
        #expect(panel.model.isWholePanel && panel.model.keyPlace == .wholePanel())
        panel.model.ask(.clearHistory)
        #expect(panel.model.isWholePanel && panel.model.keyPlace == .question)
        await panel.model.perform(.escape)
        #expect(panel.model.keyPlace == .wholePanel())
    }

    @Test func resetStaysOnTheWholePanel() async throws {
        let panel = try await Panel(html: Self.long)
        await panel.show()
        await panel.model.openWholePanel(panel.item.id)
        await panel.rest()
        let view = try panel.view
        view.setSelectedRange((view.string as NSString).range(of: "roses"))
        panel.model.styles.perform(.mark(.bold))
        panel.model.resetEdit(of: panel.item.id)
        await panel.rest()
        #expect(panel.model.isWholePanel && !panel.model.isEdited(panel.item.id) && panel.model.keyPlace == .wholePanel(canUndoReset: true))
        await panel.model.perform(.undoReset)
        #expect(panel.model.isWholePanel && panel.model.isEdited(panel.item.id))
    }

    // MARK: The return

    @Test func theNextOpeningReturns() async throws {
        let panel = try await Panel(html: Self.long, older: 90)
        await panel.show()
        await panel.model.openWholePanel(panel.item.id)
        await panel.rest()
        var view = try panel.view
        view.setSelectedRange((view.string as NSString).range(of: "number 50"))
        view.scrollRangeToVisible(view.selectedRange())
        let selection = view.selectedRange()
        let height = try panel.cursorHeight()
        panel.model.showsSecrets = true

        // Without any changes, and the item is not even in the first part of the list.
        await panel.reopen()
        view = try panel.view
        #expect(
            panel.model.isWholePanel && panel.model.focus == .text && panel.model.selection == panel.item.id && !panel.model.showsSecrets
        )
        #expect(!panel.model.list.items.contains { $0.id == panel.item.id })
        #expect(try view.selectedRange() == selection && abs(panel.cursorHeight() - height) < 2)
        // A new copy does not take the text away.
        _ = try await panel.repository.add(ClipCapture(.text("Copied in another app")), limits: .unlimited)
        await panel.model.historyChanged()
        #expect(panel.model.isWholePanel && panel.model.selection == panel.item.id)

        // Every such closing returns once more, and what was typed is there.
        view.insertText("fifty", replacementRange: NSRange(location: NSNotFound, length: 0))
        await panel.reopen()
        #expect(try panel.model.isWholePanel && panel.view.string.contains("Bed fifty needs"))

        // Esc shows what a usual opening shows.
        await panel.model.perform(.escape)
        #expect(!panel.model.isWholePanel && panel.model.focus == .search && panel.model.isEdited(panel.item.id))
        #expect(panel.model.selection == panel.model.list.items.first?.id && panel.model.selection != panel.item.id)
        await panel.reopen()
        #expect(!panel.model.isWholePanel)
    }

    /// "To Column" and the round button keep the text in front of the user, Esc goes on to the newest item.
    @Test func buttonAfterTheReturnKeepsTheText() async throws {
        let panel = try await Panel(html: Self.long)
        await panel.show()
        await panel.model.openWholePanel(panel.item.id)
        await panel.rest()
        await panel.reopen()
        #expect(panel.model.isWholePanel && panel.model.hasReturned)
        await panel.model.toggleWholePanel()
        #expect(
            !panel.model.isWholePanel && !panel.model.hasReturned && panel.model.selection == panel.item.id && panel.model.focus == .text
        )
    }

    @Test func plainTextReturnsToItsPlace() async throws {
        let panel = try await Panel((1...120).map { "Line \($0)" }.joined(separator: "\n"))
        await panel.show()
        await panel.model.openWholePanel(panel.item.id)
        await panel.rest()
        let view = try panel.view
        view.setSelectedRange((view.string as NSString).range(of: "Line 90"))
        view.scrollRangeToVisible(view.selectedRange())
        let height = try panel.cursorHeight()
        await panel.reopen()
        #expect(try panel.view !== view && panel.view.selectedRange() == view.selectedRange() && abs(panel.cursorHeight() - height) < 2)
        // The first style makes another view, which has its own cursor.
        try panel.view.setSelectedRange((view.string as NSString).range(of: "Line 91"))
        panel.model.styles.perform(.mark(.bold))
        await panel.rest()
        let styled = try #require(try panel.view as? FormattedTextView)
        #expect(panel.model.isWholePanel && (styled.string as NSString).substring(with: styled.selectedRange()) == "Line 91")
    }

    @Test func usualOpeningAfterEverythingElse() async throws {
        let panel = try await Panel(html: Self.long)
        func opensWhole() async -> Bool {
            panel.model.panelClosed()
            await panel.model.prepareForOpening(targetIsTerminal: false)
            return panel.model.isWholePanel
        }
        // Copying, and then nothing is left for the next openings.
        await panel.model.openWholePanel(panel.item.id)
        await panel.model.perform(.copy)
        #expect(await !opensWhole() && panel.model.selection == panel.newest.id && panel.model.focus == .search)
        // From the column
        await panel.model.startEditing(panel.item.id)
        #expect(await !opensWhole())
        // Later than in ten minutes
        await panel.model.openWholePanel(panel.item.id)
        panel.model.wholePanelReturnTime = 0
        #expect(await !opensWhole())
        panel.model.wholePanelReturnTime = 600
        #expect(await !opensWhole())
        // Esc on the whole panel, then a click outside
        await panel.model.openWholePanel(panel.item.id)
        await panel.model.perform(.escape)
        #expect(await !opensWhole())
        // The item is gone.
        await panel.model.openWholePanel(panel.item.id)
        panel.model.panelClosed()
        try await panel.repository.delete(panel.item.id)
        await panel.model.prepareForOpening(targetIsTerminal: false)
        #expect(!panel.model.isWholePanel && panel.model.selection == panel.newest.id)
    }

    // MARK: Room

    @Test func whatFitsIntoTheRowsOfTheWholePanel() {
        for language in [AppLanguage.english, .ukrainian] {
            let width = StyleRow.paragraphWidth(L10n(language))
            let wide = StyleControl.wholeGroups(856, paragraphWidth: width)
            let narrow = StyleControl.wholeGroups(696, paragraphWidth: width)
            #expect(
                wide.count == 6 && wide[3] == [.table, .line, .clear] && wide[1].contains(.colors) && wide[2].contains(.alignment),
                "\(language)"
            )
            #expect(narrow == wide.filter { $0 != [.table, .line, .clear] } && narrow.last == [.whole], "\(language)")
        }
        let rooms = WholePanelLine.Room.all(conversion: .formatMarkdown)
        #expect(
            rooms.map(\.hasLengths) == [true] + Array(repeating: false, count: rooms.count - 1)
                && rooms.map(\.hasHint) == [true, true] + Array(repeating: false, count: rooms.count - 2)
        )
        #expect(rooms.map(\.conversion) == [.full, .full, .full, .name, .short, .sign, .sign, .sign, .sign])
        #expect(
            rooms.map(\.states) == [.words, .words, .words, .words, .words, .words, .resetShort, .short, .short]
                && rooms.map(\.hasKey) == Array(repeating: true, count: 8) + [false]
        )
        #expect(WholePanelLine.Room.all(conversion: nil).count == 6)
    }
}
