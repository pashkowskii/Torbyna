import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// "Find and Replace", the found word, content of other items and the number of words. All texts are made up, and only named pasteboards are used.
@MainActor @Suite(.serialized)
struct TextSearchTests {
    @MainActor private final class Panel {
        let model: PanelModel, repository: DatabaseClipRepository, ids: [UUID]
        var formats: [ClipFormats] = [], texts: [ClipCapture.Payload] = [], saved: [ClipCapture] = []
        private let window: NSWindow

        /// The first item is the newest one.
        init(_ items: [ClipItem], html: [Int: String] = [:]) async throws {
            ids = items.map(\.id)
            repository = try DatabaseClipRepository.temporary(items)
            for (index, html) in html {
                try await repository.setFormats(
                    try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]])),
                    id: items[index].id
                )
            }
            model = PanelModel(repository: repository, recording: .on)
            model.pasteboard = NSPasteboard.withUniqueName()
            window = NSWindow(
                contentRect: NSRect(x: -3000, y: 0, width: 880, height: 560),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            model.onWrite = { [weak self] in
                self?.texts.append($0)
                return .written
            }
            model.onWriteFormats = { [weak self] in
                self?.formats.append($0)
                return .written
            }
            model.onSaveEdited = { [weak self] in
                self?.saved.append($0)
                return try? await self?.repository.add($0, limits: .unlimited)
            }
            await model.prepareForOpening(targetIsTerminal: false)
            let host = NSHostingView(rootView: PanelView(model: model))
            host.sizingOptions = []
            window.contentView = host
            window.orderFrontRegardless()
            await rest()
        }

        convenience init(html: String) async throws {
            let formats = try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]]))
            guard case .formatted(let text) = FormattedText.read(formats, text: "") else { throw CocoaError(.featureUnsupported) }
            try await self.init([TextSearchTests.item(text.plainString)], html: [0: html])
        }

        func rest() async {
            try? await settle(.milliseconds(350))
            window.contentView?.layoutSubtreeIfNeeded()
        }

        /// Many tests at once make the app slower than any fixed pause.
        func wait(_ condition: () throws -> Bool) async rethrows { for _ in 0..<40 where try !condition() { await rest() } }

        func edit(_ index: Int = 0) async throws -> CodeTextView {
            await model.startEditing(ids[index])
            await rest()
            return try view
        }

        var view: CodeTextView {
            get throws {
                func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
                return try #require(window.contentView.flatMap(find))
            }
        }

        deinit { MainActor.assumeIsolated { window.close() } }
    }

    private static func item(_ text: String, _ type: ClipType = ClipType(.text), age: Double = 0, isConcealed: Bool = false) -> ClipItem {
        ClipItem(content: .text(text), type: type, sourceName: "Notes", lastCopiedAt: Date() - age, isConcealed: isConcealed)
    }

    private func selected(_ view: CodeTextView) -> String { (view.string as NSString).substring(with: view.selectedRange()) }

    // MARK: Finding

    /// A selection is as high as its line, so beside a picture it would be a tall bar.
    @Test func foundWordHasOnlyItsMark() async throws {
        let panel = try await Panel(html: "<p>A <b>tulip</b> and a rose</p>")
        let view = try await panel.edit()
        func back() -> NSColor? { view.selectedTextAttributes[.backgroundColor] as? NSColor }
        let usual = back()
        await panel.model.perform(.openFind)
        panel.model.search.type("tulip")
        #expect(selected(view) == "tulip" && back() == .clear)
        view.setSelectedRange(NSRange(location: 0, length: 4))
        #expect(back() == usual && usual != .clear)
        panel.model.search.type("rose")
        #expect(selected(view) == "rose" && back() == .clear)
        panel.model.search.close()
        #expect(selected(view) == "rose" && back() == usual)
    }

    /// The test window has no focus, so the system would use its gray.
    @Test func foundWordHasNoBarBesideAPicture() async throws {
        let picture = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 60,
            pixelsHigh: 60,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        let data = try #require(picture?.representation(using: .png, properties: [:])).base64EncodedString()
        let panel = try await Panel(html: "<p><b>tulip</b> <img src=\"data:image/png;base64,\(data)\" width=\"60\" height=\"60\"></p>")
        let view = try await panel.edit()
        func colorAboveTheWord() throws -> NSColor {
            let layout = try #require(view.layoutManager)
            let line = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
            #expect(line.height > 50)
            let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / view.bounds.width
            return try #require(
                image.colorAt(
                    x: Int((view.textContainerOrigin.x + 14) * scale),
                    y: Int((view.textContainerOrigin.y + line.minY + 12) * scale)
                )
            )
        }
        let empty = try colorAboveTheWord()
        view.setSelectedRange(NSRange(location: 0, length: 5))
        #expect(try colorAboveTheWord() != empty)
        await panel.model.perform(.openFind)
        panel.model.search.type("tulip")
        #expect(try selected(view) == "tulip" && colorAboveTheWord() == empty)
    }

    /// The lines and the fills of cells are drawn like a selection, and only the selection is hidden.
    @Test func tableKeepsItsLinesBesideAFoundWord() async throws {
        let panel = try await Panel(html: "<table><tr><th>Plant</th><th>Bed</th></tr><tr><td>tulip</td><td>South</td></tr></table>")
        let view = try await panel.edit()
        /// The column without the word, with its lines
        func column() throws -> Data {
            let area = NSRect(x: (view.bounds.width / 2).rounded(), y: 0, width: (view.bounds.width / 2).rounded(.down), height: 70)
            let image = try #require(view.bitmapImageRepForCachingDisplay(in: area))
            view.cacheDisplay(in: area, to: image)
            return try #require(image.tiffRepresentation)
        }
        view.setSelectedRange(NSRange(location: 0, length: 0))
        await panel.model.perform(.openFind)
        await panel.rest()
        let usual = try column()
        panel.model.search.type("tulip")
        #expect(try selected(view) == "tulip" && column() == usual)
    }

    @Test func findsAndGoesAroundTheText() async throws {
        let panel = try await Panel(html: "<p>A tulip and a <b>Tulip</b></p><ul><li>tulips</li></ul>")
        let view = try await panel.edit()
        let search = panel.model.search
        await panel.model.perform(.openFind)
        #expect(search.isOpen && panel.model.focus == .find && panel.model.isEditing && panel.model.keyPlace == .find(isWholePanel: false))
        search.type("tulip")
        #expect(search.count == 3 && search.current == 1 && selected(view) == "tulip" && view.marks.count == 3)
        await panel.model.perform(.confirmFind)
        #expect(search.current == 2 && selected(view) == "Tulip")
        await panel.model.perform(.stepFind(1))
        await panel.model.perform(.stepFind(1))
        #expect(search.current == 1)
        await panel.model.perform(.stepFind(-1))
        #expect(search.current == 3)
        // Nothing is changed by looking.
        #expect(!panel.model.isEdited(panel.ids[0]))
        search.type("roses")
        #expect(search.count == 0 && search.current == nil && view.marks.isEmpty)
        // The sign of a list is not a letter of the text.
        search.type("•")
        #expect(search.count == 0)
        // Esc closes the field first, then leaves the text.
        await panel.model.perform(.escape)
        #expect(!search.isOpen && panel.model.focus == .text && view.marks.isEmpty)
        await panel.model.perform(.escape)
        #expect(panel.model.focus == .list)
    }

    @Test func theSelectedWordIsLookedFor() async throws {
        let panel = try await Panel([Self.item("one two one two")])
        let view = try await panel.edit()
        view.setSelectedRange(NSRange(location: 12, length: 3))
        await panel.model.perform(.openFind)
        #expect(panel.model.search.query == "two" && panel.model.search.current == 2 && panel.model.search.count == 2)
        // The cursor in the text belongs to no place.
        view.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(panel.model.search.current == nil && panel.model.search.count == 2)
        // The search of the history ends all of it.
        await panel.model.perform(.focusSearch)
        #expect(!panel.model.search.isOpen && panel.model.focus == .search)
    }

    @Test func blurredPasswordsAreNotLookedInto() async throws {
        let text = "Garden key\nPassword: Tulip-9284-rose!\nrose garden"
        for html in [nil, "<p>Garden <b>key</b></p><p>Password: Tulip-9284-rose!</p><p>rose garden</p>"] {
            let panel = try await Panel([Self.item(text)], html: html.map { [0: $0] } ?? [:])
            let view = try await panel.edit()
            let search = panel.model.search
            await panel.model.perform(.openFind)
            search.type("rose")
            #expect(search.count == 1 && !view.hiddenRanges.isEmpty)
            search.typeReplacement("lily")
            search.replaceAll()
            #expect(view.string.contains("Tulip-9284-rose!") && view.string.contains("lily garden"))
            await panel.rest()
            #expect(view.hiddenRanges.map { (view.string as NSString).substring(with: $0) } == ["Tulip-9284-rose!"])
            // When the user shows them, they are letters like all others.
            panel.model.showsSecrets = true
            await panel.rest()
            #expect(search.count == 1 && view.hiddenRanges.isEmpty)
        }
    }

    // MARK: Replacing

    @Test func replacingAllIsOneStep() async throws {
        let html =
            "<p>A tulip and a <b>tulip</b>.</p><table><tr><td>tulip</td><td>x</td></tr></table><p>Password: Rose-9284-abcd!</p><p>tulip</p>"
        let panel = try await Panel(html: html)
        let view = try #require(try await panel.edit() as? FormattedTextView)
        let search = panel.model.search
        let old = view.edited
        let hidden = view.hiddenRanges.count
        #expect(hidden == 1)
        await panel.model.perform(.openFind)
        search.type("TULIP")
        search.typeReplacement("white rose")
        search.replaceAll()
        #expect(search.replaced == 4 && search.count == 0 && view.edited.plainText.components(separatedBy: "white rose").count == 5)
        #expect(view.edited.paragraphs[0].content.runs.contains { $0.text == "white rose" && $0.style.isBold })
        // A password between the changed places is not seen for a moment.
        #expect(view.hiddenRanges.map { (view.string as NSString).substring(with: $0) } == ["Rose-9284-abcd!"])
        panel.model.styles.undo()
        #expect(view.edited == old && view.hiddenRanges.count == 1)
        panel.model.styles.redo()
        #expect(view.edited.plainText.contains("white rose") && view.hiddenRanges.count == 1)
    }

    @Test func replacesOneByOne() async throws {
        for type in [ClipType(.text), .code(.go)] {
            let panel = try await Panel([Self.item("tulip := tulip + tulips", type)])
            let view = try await panel.edit()
            let search = panel.model.search
            await panel.model.perform(.openFind)
            search.type("tulip")
            await panel.model.perform(.switchFindField)
            #expect(panel.model.focus == .replace)
            // The new letters are not looked into again.
            search.typeReplacement("tulip2")
            await panel.model.perform(.confirmFind)
            #expect(view.string == "tulip2 := tulip + tulips" && search.current == 2 && search.count == 3)
            // Every press of a key is a step of its own.
            await panel.rest()
            await panel.model.perform(.confirmFind)
            await panel.rest()
            await panel.model.perform(.confirmFind)
            await panel.rest()
            #expect(view.string == "tulip2 := tulip2 + tulip2s")
            view.undoManager?.undo()
            #expect(view.string == "tulip2 := tulip2 + tulips")
            await panel.rest()
            search.typeReplacement("")
            search.replaceAll()
            #expect(view.string == "2 := 2 + s")
            view.undoManager?.undo()
            #expect(view.string == "tulip2 := tulip2 + tulips")
        }
    }

    @Test func theSameLettersAreReplacedToo() async throws {
        let panel = try await Panel(html: "<p>tulip, <b>tulip</b> and tulip</p>")
        let view = try await panel.edit()
        let search = panel.model.search
        await panel.model.perform(.openFind)
        search.type("tulip")
        search.typeReplacement("tulip")
        for next in [2, 3, 1] {
            search.replace()
            #expect(search.current == next && view.string.hasPrefix("tulip, tulip and tulip"))
        }
        search.replaceAll()
        #expect(search.replaced == 3 && search.count == 3)
    }

    @Test func aFoldedBlockOpensAtAFoundPlace() async throws {
        let panel = try await Panel(html: "<p>a <b>b</b></p><details><summary>More</summary><p>a hidden tulip</p></details><p>end</p>")
        let view = try #require(try await panel.edit() as? FormattedTextView)
        view.toggleFold(1)
        #expect(view.folds == [1])
        await panel.model.perform(.openFind)
        panel.model.search.type("tulip")
        #expect(view.folds.isEmpty && selected(view) == "tulip")
    }

    @Test func keysOfTheSearchInAText() {
        func command(_ code: UInt16, _ character: String, _ modifiers: NSEvent.ModifierFlags, _ place: PanelKeyMap.Place) -> PanelCommand? {
            PanelKeyMap.command(keyCode: code, character: character, modifiers: modifiers, place: place)
        }
        for place in [
            PanelKeyMap.Place.history(.text, hasQuery: false), .history(.text, hasQuery: false, canStyle: true), .wholePanel(),
            .find(isWholePanel: false), .find(isWholePanel: true)
        ] {
            #expect(
                command(3, "f", [.command, .option], place) == .openFind && command(5, "g", .command, place) == .stepFind(1)
                    && command(5, "g", [.command, .shift], place) == .stepFind(-1)
            )
        }
        #expect(command(3, "f", .command, .wholePanel()) == .openFind && command(3, "f", .command, .find(isWholePanel: true)) == .openFind)
        #expect(
            command(3, "f", .command, .history(.text, hasQuery: false, canStyle: true)) == .focusSearch
                && command(3, "f", .command, .find(isWholePanel: false)) == .focusSearch
        )
        #expect(command(3, "f", [.command, .option], .history(.list, hasQuery: false)) == nil)
        let field = PanelKeyMap.Place.find(isWholePanel: false)
        // Enter in a field never pastes the item.
        #expect(
            command(36, "\r", [], field) == .confirmFind && command(36, "\r", .shift, field) == .stepFind(-1)
                && command(36, "\r", .command, field) == .nothing
        )
        #expect(
            command(48, "\t", [], field) == .switchFindField && command(53, "\u{1B}", [], field) == .escape
                && command(8, "c", .command, field) == nil && command(0, "a", [], field) == nil
        )
        let shortcut = Shortcut(keyCode: 3, modifiers: [.command, .option])
        #expect(shortcut.problem(isTaken: { _ in false }) == .usedInPanel(shortcut))
        #expect(PanelKeyMap.latinCharacter("п", keyCode: 5) == "g")
    }

    // MARK: The found word

    @Test func editingBeginsAtTheFoundWord() async throws {
        for html in [nil, "<p>Water the <b>garden</b></p><p>and the tulips</p>"] {
            let panel = try await Panel([Self.item("Water the garden\nand the tulips")], html: html.map { [0: $0] } ?? [:])
            await panel.model.search("tul")
            await panel.rest()
            let view = try await panel.edit()
            #expect(selected(view) == "tul")
            // After that the cursor is where the user left it.
            view.setSelectedRange(NSRange(location: 2, length: 0))
            await panel.model.perform(.escape)
            await panel.rest()
            await panel.model.perform(.edit)
            await panel.rest()
            #expect(view.selectedRange() == NSRange(location: 2, length: 0))
        }
    }

    // MARK: Content of another item

    private static func png(_ color: NSColor = .systemGreen) throws -> Data {
        let image = NSImage(size: NSSize(width: 40, height: 30), flipped: false) {
            color.setFill()
            $0.fill()
            return true
        }
        let data = try #require(image.tiffRepresentation)
        return try #require(NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]))
    }

    @Test func anotherItemComesToTheCursor() async throws {
        let panel = try await Panel(
            [Self.item("one two"), Self.item("red tulips", age: 10), Self.item("plain", age: 20)],
            html: [0: "<p>one <b>two</b></p>", 1: "<p>red <i>tulips</i></p>"]
        )
        let image = try #require(
            try await panel.repository.add(
                ClipCapture(.image(try Self.png()), sourceBundleID: nil, sourceName: "Preview"),
                limits: .unlimited
            )
        )
        // The files themselves are not there.
        let files = try #require(
            try await panel.repository.add(
                ClipCapture(
                    .files([URL(filePath: "/nowhere/plan.txt"), URL(filePath: "/nowhere/roses.png")]),
                    sourceBundleID: nil,
                    sourceName: "Finder"
                ),
                limits: .unlimited
            )
        )
        await panel.model.historyChanged()
        let view = try #require(try await panel.edit() as? FormattedTextView)
        let row = try #require(panel.model.list.items.first { $0.id == panel.ids[1] })
        let own = try #require(panel.model.list.items.first { $0.id == panel.ids[0] })
        #expect(panel.model.canInsert(row) && !panel.model.canInsert(own))
        view.setSelectedRange(NSRange(location: 4, length: 0))
        await panel.model.insertIntoText(panel.ids[1])
        #expect(
            view.edited.plainText == "one red tulipstwo"
                && view.edited.paragraphs[0].content.runs.contains { $0.text == "tulips" && $0.style.isItalic }
                && panel.model.focus == .text
        )
        panel.model.styles.undo()
        #expect(view.edited.plainText == "one two")
        view.setSelectedRange(NSRange(location: 7, length: 0))
        await panel.model.insertIntoText(files)
        #expect(view.edited.plainText == "one two" + "plan.txt\nroses.png")
        await panel.model.insertIntoText(image)
        #expect(view.edited.formatted.pictures.count == 1 && view.edited.embedded.count == 1)
        await panel.model.perform(.primary)
        #expect(
            panel.saved.count == 1 && panel.saved[0].isConcealed == false && panel.saved[0].edit?.sources.first == panel.ids[0]
                && panel.saved[0].edit?.sources.contains(image) == true
        )
        // Without a text that is edited there is nothing to insert into.
        await panel.model.perform(.escape)
        #expect(!panel.model.canInsert(row))
    }

    @Test func aConfidentialPartMakesTheResultConfidential() async throws {
        for html in [nil, "<p>my <b>note</b></p>"] {
            let panel = try await Panel(
                [Self.item("my note"), Self.item("quiet garden word", age: 10, isConcealed: true)],
                html: html.map { [0: $0] } ?? [:]
            )
            let view = try await panel.edit()
            await panel.model.insertIntoText(panel.ids[1])
            await panel.rest()
            #expect(view.string.contains("quiet garden word"))
            let hidden = view.hiddenRanges.map { (view.string as NSString).substring(with: $0) }.joined(separator: " ")
            #expect(hidden.contains("quiet garden word"), "\(html ?? "plain") \(hidden) of \(view.string)")
            // It stays so after the app was closed.
            await panel.model.saveDrafts()
            let saved = try #require(try await panel.repository.drafts()[panel.ids[0]])
            #expect(saved.inserted == .init([panel.ids[1]], isConcealed: true))
            await panel.model.perform(.primary)
            #expect(panel.saved.map(\.isConcealed) == [true])
        }
    }

    @Test func codeTakesOnlyLetters() async throws {
        let panel = try await Panel(
            [Self.item("let garden = 1", .code(.swift)), Self.item("red tulips", age: 10)],
            html: [1: "<p>red <b>tulips</b></p>"]
        )
        let image = try #require(
            try await panel.repository.add(
                ClipCapture(.image(try Self.png()), sourceBundleID: nil, sourceName: "Preview"),
                limits: .unlimited
            )
        )
        await panel.model.historyChanged()
        let view = try await panel.edit()
        #expect(!(view is FormattedTextView))
        view.setSelectedRange(NSRange(location: 14, length: 0))
        await panel.model.insertIntoText(panel.ids[1])
        #expect(view.string == "let garden = 1red tulips")
        let row = try #require(panel.model.list.items.first { $0.id == image })
        #expect(!panel.model.canInsert(row))
        await panel.model.insertIntoText(image)
        #expect(view.string == "let garden = 1red tulips")
    }

    // MARK: The number of words

    @Test func countsWords() async throws {
        let panel = try await Panel(html: "<p>Three <b>little</b> tulips</p><ol><li>one more</li></ol>")
        let view = try await panel.edit()
        let styles = panel.model.styles
        #expect(styles.countNow() == .init(text: .init("Three little tulips\none more"), selected: nil))
        await panel.model.perform(.toggleWholePanel)
        await panel.wait { styles.lengths != nil }
        #expect(styles.lengths?.text.words == 5 && styles.lengths?.text.letters == 27)
        view.setSelectedRange((view.string as NSString).range(of: "little tulips"))
        await panel.wait { styles.lengths?.selected != nil }
        #expect(styles.lengths?.selected?.words == 2)
        let lengths = try #require(styles.lengths)
        #expect(L10n(.english).lengths(lengths) == "2 of 5 words" && L10n(.ukrainian).lengths(lengths) == "2 з 5 слів")
        func words(_ words: Int, _ letters: Int) -> StyleControls.Lengths {
            var length = TextLength()
            (length.words, length.letters) = (words, letters)
            return .init(text: length, selected: nil)
        }
        #expect(
            L10n(.english).lengths(words(1, 1)) == "1 word · 1 character" && L10n(.ukrainian).lengths(words(2, 5)) == "2 слова · 5 символів"
        )
        #expect(L10n(.ukrainian).lengths(words(21, 21)) == "21 слово · 21 символ")
    }
}
