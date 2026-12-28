import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// Links, pasting with styles and Markdown in the preview. All texts are made up, and only named pasteboards are used.
extension FormattedEditorTests {
    private func field(_ html: String) throws -> (Field, NSPasteboard) {
        let field = try Field(Self.read(html))
        let pasteboard = NSPasteboard.withUniqueName()
        field.view.pasteboard = pasteboard
        return (field, pasteboard)
    }

    private func put(_ text: String, html: String? = nil, on pasteboard: NSPasteboard) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let html { item.setString(html, forType: .html) }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    private func links(_ field: Field) -> [String: String] { links(field.view.edited) }
    private func links(_ text: EditedText) -> [String: String] {
        text.paragraphs.flatMap(\.content.runs).reduce(into: [:]) { if let link = $1.style.link { $0[$1.text] = link } }
    }

    private func png(_ width: Int, _ height: Int) throws -> Data {
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        for x in 0..<width { for y in 0..<height { rep.setColor(.systemTeal, atX: x, y: y) } }
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    private func show(_ item: ClipItem, _ html: String? = nil, more: [ClipItem] = []) async throws -> (
        PanelModel, DatabaseClipRepository, Output, NSWindow, NSPasteboard
    ) {
        let repository = try DatabaseClipRepository.temporary([item] + more)
        let output = Output()
        let pasteboard = NSPasteboard.withUniqueName()
        if let html { try await repository.setFormats(Self.formats(html), id: item.id) }
        let model = PanelModel(repository: repository, recording: .on)
        model.pasteboard = pasteboard
        model.onWrite = {
            output.texts.append($0)
            return .written
        }
        model.onWriteFormats = {
            output.formats.append($0)
            return .written
        }
        model.onSaveEdited = {
            output.saved.append($0)
            return try? await repository.add($0, limits: .unlimited)
        }
        await model.prepareForOpening(targetIsTerminal: false)
        model.select(item.id)
        await model.waitForPreview()
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 880, height: 560),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PanelView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        try await settle()
        return (model, repository, output, window, pasteboard)
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }
    private func plainView(_ window: NSWindow) -> CodeTextView? {
        func find(_ view: NSView) -> CodeTextView? {
            (view as? CodeTextView).flatMap { $0 is FormattedTextView ? nil : $0 } ?? view.subviews.lazy.compactMap(find).first
        }
        return window.contentView.flatMap(find)
    }

    // MARK: The field

    private func link(_ address: String?, hidesSecrets: Bool = true) -> LinkField {
        LinkField(
            .init(selection: TextSelection(TextPlace(0, 0), TextPlace(0, 3)), address: address),
            line: .zero,
            hidesSecrets: hidesSecrets
        )
    }

    @Test func fieldTakesOnlyAddresses() {
        let new = link(nil)
        #expect(new.answer() == .close && new.isNew)
        for (typed, wanted) in [
            ("example.org/plan", LinkField.Answer.link("https://example.org/plan")), ("http://example.org", .link("http://example.org")),
            ("javascript:alert(1)", .wrong), ("data:text/html,x", .wrong), ("two words", .wrong), ("  ", .close)
        ] {
            new.type(typed)
            #expect(!new.isWrong && new.answer() == wanted && new.isWrong == (wanted == .wrong), "\(typed)")
        }
        let old = link("https://example.org")
        #expect(old.answer() == .close)
        old.type("")
        #expect(old.answer() == .remove)
    }

    @Test func tokenInTheFieldIsHidden() throws {
        let token = "ghp_" + String(repeating: "Ab1", count: 12)
        let address = "https://example.org/x?key=\(token)&page=1"
        let field = link(address)
        #expect(
            !field.text.contains(token) && field.text.contains("•") && field.text.utf16.count == address.utf16.count
                && field.answer() == .close
        )
        // A change of something else keeps it hidden, and it stays in the address.
        field.type(field.text.replacing("page=1", with: "page=22"))
        #expect(!field.text.contains(token) && field.answer() == .link(address.replacing("page=1", with: "page=22")))
        field.type(field.text.replacing("example.org", with: "example.com"))
        #expect(
            !field.text.contains(token)
                && field.answer() == .link(address.replacing("page=1", with: "page=22").replacing("example.org", with: "example.com"))
        )
        // Nobody can change what they do not see.
        let dot = try #require(field.text.firstIndex(of: "•"))
        field.type(field.text.replacingCharacters(in: dot...dot, with: ""))
        #expect(field.text.contains(token) && field.text.hasSuffix("page=22") && !field.text.contains("•"))
        let other = link(address)
        other.type("https://example.com")
        #expect(other.text == "https://example.com" && other.answer() == .link("https://example.com"))
        #expect(link(address, hidesSecrets: false).text == address)
    }

    @Test func arrowsGoToTheOfferedLinks() {
        let field = link(nil)
        let recent = (0..<3).map { LinkField.Recent(id: UUID(), address: "https://example.org/\($0)", copiedAt: Date()) }
        field.move(by: 1)
        #expect(field.cursor == nil && !field.isReady)
        field.offer(recent)
        for _ in 0..<5 { field.move(by: 1) }
        #expect(field.cursor == 2 && field.answer() == .link("https://example.org/2"))
        for _ in 0..<5 { field.move(by: -1) }
        #expect(field.cursor == nil && field.isReady)
    }

    @Test func onlySafeLinksAreOffered() async throws {
        let now = Date()
        let secret = "https://example.org/?token=ghp_" + String(repeating: "Ab1", count: 12)
        func item(_ text: String, _ age: Double, type: ClipKind = .url, isConcealed: Bool = false) -> ClipItem {
            ClipItem(content: .text(text), type: ClipType(type), lastCopiedAt: now - age, isConcealed: isConcealed)
        }
        let repository = try DatabaseClipRepository.temporary([
            item(secret, 1), item("https://hidden.example.org", 2, isConcealed: true), item("https://one.example.org", 3),
            item("a note", 4, type: .text), item("https://two.example.org", 5),
            item("https://three.example.org", 6), item("https://four.example.org", 7)
        ])
        #expect(
            await LinkField.recent(in: repository).map(\.address) == [
                "https://one.example.org", "https://two.example.org", "https://three.example.org"
            ]
        )
    }

    @Test func fieldStaysInThePanel() {
        #expect(LinkFieldView.top(for: CGRect(x: 0, y: 100, width: 10, height: 20), height: 100, panelHeight: 560) == 126)
        #expect(LinkFieldView.top(for: CGRect(x: 0, y: 480, width: 10, height: 20), height: 100, panelHeight: 560) == 374)
        #expect(LinkFieldView.top(for: CGRect(x: 0, y: 60, width: 10, height: 20), height: 100, panelHeight: 180) == 72)
    }

    @Test func keysOfTheField() {
        func command(_ code: UInt16, _ character: String, _ modifiers: NSEvent.ModifierFlags) -> PanelCommand? {
            PanelKeyMap.command(keyCode: code, character: character, modifiers: modifiers, place: .link)
        }
        #expect(command(36, "\r", []) == .confirmLink && command(36, "\r", .shift) == .nothing && command(36, "\r", .command) == .nothing)
        #expect(command(53, "", []) == .escape && command(40, "k", .command) == .escape)
        #expect(
            command(125, "", [.numericPad, .function]) == .moveLink(1) && command(126, "", [.numericPad, .function]) == .moveLink(-1)
                && command(48, "\t", []) == .moveLink(1) && command(48, "\t", .shift) == .moveLink(-1)
        )
        for (code, letter) in [(UInt16(0), "a"), (9, "v"), (8, "c"), (6, "z")] {
            #expect(command(code, letter, .command) == nil && command(code, letter, []) == nil)
        }
        func text(_ code: UInt16, _ character: String, _ modifiers: NSEvent.ModifierFlags, canStyle: Bool = true) -> PanelCommand? {
            PanelKeyMap.command(
                keyCode: code,
                character: character,
                modifiers: modifiers,
                place: .history(.text, hasQuery: false, canStyle: canStyle)
            )
        }
        #expect(
            text(40, "k", .command) == .openLink && text(40, "k", .command, canStyle: false) == nil
                && text(9, "v", [.command, .option, .shift]) == .pastePlain
                && text(9, "v", [.command, .option, .shift], canStyle: false) == .pastePlain
        )
        #expect(PanelKeyMap.latinCharacter("л", keyCode: 40) == "k" && PanelKeyMap.latinCharacter("м", keyCode: 9) == "v")
        #expect(
            EscapeAction.resolve(hasLink: true, hasPicker: true, queryText: "") == .closeLink
                && EscapeAction.resolve(hasSettings: true, hasLink: true, queryText: "") == .closeSettings
        )
    }

    // MARK: In the panel

    @Test func linkIsAddedChangedAndRemoved() async throws {
        let item = ClipItem(content: .text("read the plan"), type: ClipType(.text), lastCopiedAt: Date())
        let offered = ClipItem(content: .text("https://example.org/new"), type: ClipType(.url), lastCopiedAt: Date() - 60)
        let (model, _, _, window, _) = try await show(item, "<p>read the <b>plan</b></p>", more: [offered])
        defer { window.close() }
        await model.perform(.edit)
        await wait { find(window)?.isEditable == true }
        let view = try await found { find(window) }
        view.setSelectedRange(NSRange(location: 11, length: 0))
        await model.perform(.openLink)
        await wait { model.styles.link?.isReady == true }
        #expect(model.focus == .link && model.showsStyleRow && model.keyPlace == .link && model.styles.link?.recent.count == 1)
        #expect((view.string as NSString).substring(with: view.selectedRange()) == "plan")
        // Esc gives the cursor back and closes nothing else.
        await model.perform(.escape)
        #expect(
            model.focus == .text && model.styles.link == nil && view.selectedRange() == NSRange(location: 11, length: 0)
                && !model.isEdited(item.id)
        )
        await model.perform(.openLink)
        model.styles.link?.type("nothing at all")
        await model.perform(.confirmLink)
        #expect(model.styles.link?.isWrong == true && model.focus == .link)
        model.styles.link?.type("example.org")
        await model.perform(.confirmLink)
        #expect(
            links(view.edited) == ["plan": "https://example.org"] && model.focus == .text && model.styles.state.isLink
                && view.selectedRange().length == 0
        )
        await model.perform(.openLink)
        #expect(model.styles.link?.isNew == false && model.styles.link?.text == "https://example.org")
        model.styles.link?.type("https://example.com")
        await model.perform(.confirmLink)
        #expect(links(view.edited) == ["plan": "https://example.com"])
        await model.perform(.openLink)
        model.styles.link?.type("")
        await model.perform(.confirmLink)
        #expect(links(view.edited).isEmpty)
        for wanted in [["plan": "https://example.com"], ["plan": "https://example.org"], [:]] {
            view.takeBack()
            #expect(links(view.edited) == wanted)
        }
        #expect(!view.canUndo && !model.isEdited(item.id))
        // The newest link of the history
        await model.perform(.openLink)
        await wait { model.styles.link?.isReady == true }
        await model.perform(.moveLink(1))
        await model.perform(.confirmLink)
        #expect(links(view.edited) == ["plan": "https://example.org/new"])
        await model.perform(.openLink)
        model.leaveText()
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.styles.link == nil && model.focus == .search)
    }

    @Test func plainTextGetsALinkAndPastedStyles() async throws {
        let item = ClipItem(content: .text("read the plan"), type: ClipType(.text), lastCopiedAt: Date())
        for way in ["field", "address", "styles", "plain"] {
            let (model, _, _, window, pasteboard) = try await show(item)
            defer {
                window.close()
                pasteboard.releaseGlobally()
            }
            await model.perform(.edit)
            try await settle()
            let plain = try #require(plainView(window))
            #expect(plain.pasteboard === pasteboard)
            plain.setSelectedRange(NSRange(location: 9, length: 4))
            switch way {
            case "field":
                await model.perform(.openLink)
                await wait { model.styles.link != nil }
                model.styles.link?.type("example.org")
                await model.perform(.confirmLink)
            case "address":
                put("https://example.org", on: pasteboard)
                plain.paste(nil)
            case "styles":
                put("big plan", html: "<b>big</b> plan", on: pasteboard)
                plain.paste(nil)
            default:
                put("map", on: pasteboard)
                plain.paste(nil)
            }
            await wait { model.isEdited(item.id) }
            if way == "plain" {
                #expect(find(window) == nil && model.drafts[item.id] == "read the map")
                continue
            }
            let text = try #require(model.styledDraft?.text)
            #expect(text.plainText == (way == "styles" ? "read the big plan" : "read the plan"), "\(way)")
            #expect(
                way == "styles"
                    ? text.paragraphs[0].content.runs.contains { $0.text == "big" && $0.style.isBold }
                    : links(text) == ["plan": "https://example.org"],
                "\(way)"
            )
            let view = try await found { find(window) }
            view.takeBack()
            #expect(!model.isEdited(item.id) && view.string == "read the plan\n", "\(way)")
        }
    }

    // MARK: Pasting

    @Test func addressOverWordsMakesALink() throws {
        let (field, pasteboard) = try field(
            "<p>one <b>two</b> three</p><p><a href=\"https://old.example.org\">https://old.example.org</a></p>"
        )
        let view = field.view
        defer { pasteboard.releaseGlobally() }
        put("https://example.org/a", on: pasteboard)
        field.select("two")
        field.step { field.view.paste(nil) }
        #expect(
            links(field)["two"] == "https://example.org/a" && field.lines[0] == "one two three"
                && view.selectedRange() == NSRange(location: 7, length: 0) && Self.check(field, "link")
        )
        view.takeBack()
        #expect(links(field)["two"] == nil)
        // Without a selection it is a text, and an address in the place of another one is not a link with old words.
        view.setSelectedRange(NSRange(location: 0, length: 0))
        field.step { field.view.paste(nil) }
        #expect(field.lines[0] == "https://example.org/aone two three")
        view.takeBack()
        field.select("https://old.example.org")
        field.step { field.view.paste(nil) }
        #expect(
            field.lines[1] == "https://example.org/a" && links(field) == ["https://example.org/a": "https://example.org/a"]
                && Self.check(field, "address")
        )
        view.takeBack()
        field.select("two")
        field.step { field.view.pasteAsPlainText(nil) }
        #expect(field.lines[0] == "one https://example.org/a three" && links(field).count == 1)
    }

    @Test func pastedStylesAreOneStep() throws {
        let page = "<p>start</p><ul><li>one</li><li><b>two</b></li></ul><table><tr><td>a</td><td>b</td></tr></table>"
        let (field, pasteboard) = try field("<p>first <b>x</b></p><p>last</p><pre>code</pre>")
        let view = field.view
        let before = view.edited
        defer { pasteboard.releaseGlobally() }
        put("start\none\ntwo\na\tb", html: page, on: pasteboard)
        field.put(after: "first")
        field.step { field.view.paste(nil) }
        #expect(
            view.edited.paragraphs.contains { $0.content.cell != nil } && field.lines.contains("•\tone") && run("two", view)?.isBold == true
                && Self.check(field, "paste")
        )
        view.takeBack()
        #expect(view.edited == before && !view.canUndo)
        view.repeatAgain()
        view.takeBack()
        field.put(after: "first")
        field.step { field.view.pasteAsPlainText(nil) }
        #expect(
            field.lines[0] == "firststart" && run("two", view)?.isBold == false
                && !view.edited.paragraphs.contains { $0.content.cell != nil }
        )
        view.takeBack()
        field.put(after: "code")
        field.step { field.view.paste(nil) }
        #expect(
            view.edited.paragraphs.allSatisfy { $0.content.cell == nil } && view.string.contains("codestart") && Self.check(field, "code")
        )
    }

    private func run(_ text: String, _ view: FormattedTextView) -> FormattedText.Style? {
        view.edited.paragraphs.lazy.flatMap(\.content.runs).first { $0.text.contains(text) }?.style
    }

    @Test func copiedPartKeepsItsStyles() throws {
        let (field, pasteboard) = try field("<p>one <b>bold</b> two</p><ul><li>first</li><li>second</li></ul>")
        let view = field.view
        defer { pasteboard.releaseGlobally() }
        for isReading in [false, true] {
            view.setEditing(!isReading, cursor: nil)
            field.select("one bold")
            pasteboard.clearContents()
            view.copy(nil)
            let html = try #require(pasteboard.string(forType: .html))
            #expect(
                html.contains("<strong>bold</strong>") && !html.contains("two") && pasteboard.string(forType: .string) == "one bold"
                    && pasteboard.data(forType: .rtf) == nil && !PasteboardReader.isConcealed(pasteboard),
                "\(html) \(pasteboard.types ?? [])"
            )
        }
        view.setEditing(true, cursor: nil)
        field.select("one bold")
        field.step { field.view.cut(nil) }
        #expect(field.lines[0] == " two" && Self.check(field, "cut"))
        view.setSelectedRange(NSRange(location: 4, length: 0))
        field.step { field.view.paste(nil) }
        #expect(field.lines[0] == " twoone bold" && run("bold", view)?.isBold == true && Self.check(field, "paste"))
        view.takeBack()
        view.takeBack()
        #expect(field.lines[0] == "one bold two" && !view.canUndo)
        // A plain part is only a text. A part of something confidential stays marked.
        view.isConcealed = true
        field.select("two")
        view.copy(nil)
        #expect(
            pasteboard.string(forType: .html) == nil && pasteboard.string(forType: .string) == "two"
                && PasteboardReader.isConcealed(pasteboard)
        )
    }

    @Test func filesAndImagesArePasted() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = folder.appending(path: "leaf.png")
        let note = folder.appending(path: "note.txt")
        let data = try png(30, 20)
        try data.write(to: picture)
        try Data("made up".utf8).write(to: note)
        let (field, pasteboard) = try field("<p>one <b>two</b></p><pre>code</pre>")
        let view = field.view
        let before = view.edited
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([picture as NSURL, note as NSURL])
        field.put(after: "one ")
        field.step { field.view.paste(nil) }
        let pictures = view.edited.formatted.pictures
        #expect(
            pictures.count == 1 && pictures.first?.name == "leaf.png" && view.string.contains("note.txt")
                && view.edited.embedded.values.first?.data == data && Self.check(field, "files")
        )
        #expect(view.pictures.shown.facts.values.first.map { [$0.width, $0.height] } == [30, 20])
        view.takeBack()
        #expect(view.edited == before)
        field.step { field.view.pasteAsPlainText(nil) }
        #expect(field.lines[0].contains("leaf.png") && view.edited.formatted.pictures.isEmpty)
        view.takeBack()
        // An image without a file. TIFF becomes PNG.
        pasteboard.clearContents()
        pasteboard.setData(try #require(NSBitmapImageRep(data: data)?.tiffRepresentation), forType: .tiff)
        field.put(after: "one ")
        field.step { field.view.paste(nil) }
        #expect(view.edited.formatted.pictures.count == 1 && view.edited.embedded.values.contains { $0.data.starts(with: [0x89, 0x50]) })
        view.takeBack()
        // There is no place for it in code and without styles.
        field.put(after: "code")
        field.step { field.view.paste(nil) }
        field.step { field.view.pasteAsPlainText(nil) }
        #expect(view.edited == before)
    }

    /// The source answers only after several seconds.
    @Test func slowAppGivesOnlyTheText() throws {
        let source = SlowStyles()
        let item = NSPasteboardItem()
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        item.setString("made-up", forType: .string)
        item.setDataProvider(source, forTypes: [.html])
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        let start = ContinuousClock.now
        #expect(PastedContent.read(pasteboard, isPlain: false, limit: .milliseconds(400)) == .plain("made-up"))
        #expect(ContinuousClock.now - start < .seconds(3))
        #expect(PastedContent.read(pasteboard, isPlain: true) == .plain("made-up"))
    }

    @Test func tooMuchIsNotPasted() throws {
        let (field, pasteboard) = try field("<p>one <b>two</b></p>")
        let before = field.view.edited
        defer { pasteboard.releaseGlobally() }
        let words = String(repeating: "word ", count: FormattedText.mostLetters / 5 + 10)
        put(words, html: "<p><b>\(words)</b></p>", on: pasteboard)
        field.put(after: "one")
        field.step { field.view.paste(nil) }
        #expect(field.view.edited == before)
    }

    // MARK: Markdown

    private static let source = "# Garden\n\n- water **daily**\n- see [the plan](https://example.org)\n"

    @Test func markdownIsFormattedAndTakenBack() async throws {
        for (type, isEditing) in [(ClipType(.text), false), (ClipType(.text), true), (.code(.markdown), false), (.code(.markdown), true)] {
            let item = ClipItem(content: .text(Self.source), type: type, lastCopiedAt: Date())
            let state = "\(type) \(isEditing)"
            let (model, repository, output, window, _) = try await show(item)
            defer { window.close() }
            if isEditing {
                await model.perform(.edit)
                try await settle()
            }
            await wait { model.offeredConversion == .formatMarkdown }
            #expect(model.offeredConversion == .formatMarkdown, "\(state)")
            await model.perform(.convert)
            await wait { find(window) != nil }
            let view = try await found { find(window) }
            let draft = try #require(model.styledDraft, "\(state)")
            #expect(
                draft.text.paragraphs[0].content.kind == .heading(1) && links(draft.text) == ["the plan": "https://example.org"]
                    && view.string.contains("•\twater daily"),
                "\(state)"
            )
            #expect(model.offeredConversion == nil && model.isStyled, "\(state)")
            if isEditing {
                await wait { view.isEditable }
                view.takeBack()
                await wait { !model.isEdited(item.id) }
                #expect(!model.isEdited(item.id) && model.editedText(item.id) == nil, "\(state)")
                await wait { model.offeredConversion == .formatMarkdown }
                #expect(model.offeredConversion == .formatMarkdown, "\(state)")
                if type == .code(.markdown) { #expect(plainView(window)?.string == Self.source, "\(state)") }
            } else {
                await model.choose(item.id, .copy)
                let page = try #require(html(output.formats.last))
                #expect(page.contains("<h1>") && page.contains("<li>") && output.saved.count == 1, "\(state)")
                #expect(try await repository.item(item.id).text == Self.source, "\(state)")
            }
        }
    }

    @Test func markdownInAFormattedViewIsOneStep() async throws {
        let item = ClipItem(content: .text(Self.source), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, _, window, _) = try await show(item)
        defer { window.close() }
        await model.perform(.edit)
        try await settle()
        await model.perform(.style(.mark(.bold)))
        await wait { find(window)?.isEditable == true }
        let view = try await found { find(window) }
        view.takeBack()
        await wait { model.offeredConversion == .formatMarkdown }
        #expect(model.offeredConversion == .formatMarkdown)
        await model.perform(.convert)
        #expect(find(window) === view && view.edited.paragraphs[0].content.kind == .heading(1) && view.selectedRange().location == 0)
        view.takeBack()
        #expect(view.string == Self.source + "\n" && !model.isEdited(item.id))
    }

    @Test func copyAsMarkdownMakesNoNewItem() async throws {
        let item = ClipItem(content: .text("Garden\nwater daily"), type: ClipType(.text), lastCopiedAt: Date())
        let (model, repository, output, window, _) = try await show(item, "<h1>Garden</h1><p>water <b>daily</b></p>")
        defer { window.close() }
        var hints: [PanelModel.CopyHint] = []
        model.onChoose = { _ in hints.append(model.hint) }
        await model.perform(.copyOtherForm)
        #expect(output.texts == [.text("# Garden\n\nwater **daily**")] && hints == [.markdown] && model.hint == .copied)
        #expect(output.saved.isEmpty && output.formats.isEmpty)
        #expect(try await repository.list(ClipQuery(), after: nil, limit: 9).total == 1)
        // Only the selected part, and the panel stays.
        await model.perform(.edit)
        await wait { find(window)?.isEditable == true }
        let view = try await found { find(window) }
        view.setSelectedRange((view.string as NSString).range(of: "daily"))
        await model.perform(.copyOtherForm)
        #expect(output.texts.last == .text("**daily**") && hints.count == 1)
        // Nothing else on the screen says that it worked.
        #expect(model.copiedPart != nil && model.focus == .text)
        await wait { model.copiedPart == nil }
        #expect(model.copiedPart == nil)
        // The changes too
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.insertText("My ", replacementRange: NSRange(location: NSNotFound, length: 0))
        await model.perform(.copyOtherForm)
        #expect(output.texts.last == .text("# My Garden\n\nwater **daily**") && hints.count == 2)
        await model.choose(item.id, .copy)
        #expect(hints.last == .copied)
    }

    /// The whole result in the order of choosing. What has no styles stays as it is.
    @Test func severalItemsBecomeOneMarkdown() async throws {
        let first = ClipItem(content: .text("Garden\nwater daily"), type: ClipType(.text), lastCopiedAt: Date())
        let second = ClipItem(content: .text("a *note*"), type: ClipType(.text), lastCopiedAt: Date().addingTimeInterval(-9))
        let (model, repository, output, window, _) = try await show(first, "<h1>Garden</h1><p>water <b>daily</b></p>", more: [second])
        defer { window.close() }
        await model.perform(.extendChoice(1))
        await wait { model.shownGroup?.ids == [first.id, second.id] }
        #expect(model.isStyled)
        await model.perform(.copyOtherForm)
        let text = try #require(output.texts.first)
        guard case .text(let written) = text else {
            Issue.record("not a text")
            return
        }
        #expect(written.hasPrefix("# Garden\n\nwater **daily**\n") && written.contains("note") && output.texts.count == 1)
        #expect(output.saved.isEmpty && output.formats.isEmpty)
        #expect(try await repository.list(ClipQuery(), after: nil, limit: 9).total == 2)
    }

    /// A text that is too long for styles takes the address as letters.
    @Test func addressIsPastedIntoALongPlainText() async throws {
        let item = ClipItem(content: .text("plan" + String(repeating: "\nline", count: 3_500)), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, _, window, pasteboard) = try await show(item)
        defer {
            window.close()
            pasteboard.releaseGlobally()
        }
        await model.perform(.edit)
        try await settle()
        let plain = try #require(plainView(window))
        plain.setSelectedRange(NSRange(location: 0, length: 4))
        put("https://example.org", on: pasteboard)
        plain.paste(nil)
        #expect(plain.string.hasPrefix("https://example.org\nline"))
    }

    @Test func pastedPictureIsThereAfterARestart() async throws {
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let data = try png(30, 20)
        let (model, repository, _, window, pasteboard) = try await show(item, "<p>one <b>bold</b></p>")
        defer {
            window.close()
            pasteboard.releaseGlobally()
        }
        await model.perform(.edit)
        await wait { find(window)?.isEditable == true }
        let view = try await found { find(window) }
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.paste(nil)
        #expect(view.edited.formatted.pictures.count == 1)
        await model.saveDrafts()
        let next = PanelModel(repository: nil, recording: .on)
        await next.replaceRepository(repository)
        await next.prepareForOpening(targetIsTerminal: false)
        next.select(item.id)
        await next.waitForPreview()
        let draft = try #require(next.styledDrafts[item.id])
        #expect(draft.text == view.edited && draft.text.embedded.values.map(\.data) == [data])
        #expect(draft.pictures.values.map { [$0.width, $0.height] } == [[30, 20]])
    }

    @Test func plainTextsAndCodeHaveNoMarkdown() async throws {
        for (text, type) in [("a note", ClipType(.text)), ("func a()", .code(.go)), ("{\"a\":1}", ClipType(.json))] {
            let (model, _, output, window, _) = try await show(ClipItem(content: .text(text), type: type, lastCopiedAt: Date()))
            defer { window.close() }
            await model.perform(.copyOtherForm)
            #expect(output.texts.isEmpty, "\(type)")
        }
    }
}

/// An app that makes its styles only when somebody asks, and slowly
private final class SlowStyles: NSObject, NSPasteboardItemDataProvider, Sendable {
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        Thread.sleep(forTimeInterval: 3)
        item.setData(Data("<b>made-up</b>".utf8), forType: type)
    }
}
