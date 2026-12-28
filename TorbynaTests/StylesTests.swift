import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// Styles given in the preview: the row, the keys, the signs of Markdown and unfinished changes. All texts are made up.
extension FormattedEditorTests {
    /// Every action is a step of undo of its own, as when the user does one thing after another.
    private func open(_ html: String) throws -> Field { try Field(Self.read(html)) }
    /// Every letter is a step of its own.
    private func type(_ field: Field, _ text: String) { for letter in text { field.type(String(letter)) } }
    private func run(_ field: Field, _ text: String) -> FormattedText.Style? {
        field.view.edited.paragraphs.lazy.flatMap(\.content.runs).first { $0.text.contains(text) }?.style
    }

    // MARK: The row

    @Test func whatLeavesTheRowGoesInOrder() {
        let wide = StyleControl.fitting(518, paragraphWidth: 112)
        let usual = StyleControl.fitting(374, paragraphWidth: 112)
        let narrow = StyleControl.fitting(214, paragraphWidth: 112)
        #expect(wide.controls.contains(.highlight) && wide.controls.contains(.list(.tasks)) && wide.hasName)
        #expect(
            usual.controls == [.paragraph, .mark(.bold), .mark(.italic), .mark(.code), .link, .lists, .clear, .more, .whole]
                && usual.hasName
        )
        #expect(
            narrow.controls.first == .paragraph && narrow.controls.contains(.mark(.bold)) && narrow.controls.contains(.link)
                && narrow.controls.suffix(2) == [.more, .whole]
        )
        var last = Int.max
        for width in stride(from: 700.0, through: 160, by: -1) {
            let (controls, hasName) = StyleControl.fitting(width, paragraphWidth: 112)
            #expect(
                controls.count <= last && controls.first == .paragraph && controls.contains(.link) && controls.suffix(2) == [.more, .whole]
            )
            if width >= 200 { #expect(StyleControl.width(controls, hasName ? 112 : StyleControl.signWidth) <= width, "\(width)") }
            last = controls.count
        }
    }

    @Test func rowIsAsHighAsTheSearchField() throws {
        #expect(StyleRow.height == 34 && StyleControl.button + 2 * StyleControl.margin == StyleRow.height)
        for language in [AppLanguage.english, .ukrainian] {
            let width = StyleRow.paragraphWidth(L10n(language))
            #expect(width >= 112 && StyleControl.fitting(374, paragraphWidth: width).hasName, "\(language) \(width)")
        }
    }

    // MARK: Keys

    @Test func keysOfStylesWorkOnlyInTheText() {
        func command(
            _ code: UInt16,
            _ character: String,
            _ modifiers: NSEvent.ModifierFlags,
            _ canStyle: Bool = true,
            _ focus: PanelFocus = .text,
            isInRow: Bool = false
        ) -> PanelCommand? {
            PanelKeyMap.command(
                keyCode: code,
                character: character,
                modifiers: modifiers,
                place: .history(focus, hasQuery: false, canStyle: canStyle, isInRow: isInRow)
            )
        }
        let keys: [(UInt16, String, String, NSEvent.ModifierFlags, TextCommand)] = [
            (11, "b", "и", .command, .mark(.bold)), (34, "i", "ш", .command, .mark(.italic)), (32, "u", "г", .command, .mark(.underlined)),
            (7, "x", "ч", [.command, .shift], .mark(.struck)), (46, "m", "ь", [.command, .shift], .mark(.code)),
            (4, "h", "р", [.command, .shift], .highlight(StylePalette.highlight)),
            (32, "u", "г", [.command, .shift], .done), (29, ")", ")", [.command, .shift], .clear),
            (26, "&", "?", [.command, .shift], .list(.numbers)), (28, "*", "*", [.command, .shift], .list(.dots)),
            (25, "(", "(", [.command, .shift], .list(.tasks)), (29, "º", "º", [.command, .option], .body),
            (18, "¡", "¡", [.command, .option], .heading(1)), (19, "™", "™", [.command, .option], .heading(2)),
            (20, "£", "£", [.command, .option], .heading(3)), (21, "¢", "¢", [.command, .option], .quote),
            (23, "∞", "∞", [.command, .option], .code),
            (126, "", "", [.command, .control, .numericPad, .function], .moveUp),
            (125, "", "", [.command, .control, .numericPad, .function], .moveDown)
        ]
        for (code, latin, ukrainian, modifiers, wanted) in keys {
            #expect(
                command(code, latin, modifiers) == .style(wanted)
                    && command(code, PanelKeyMap.latinCharacter(ukrainian, keyCode: code), modifiers) == .style(wanted),
                "\(wanted)"
            )
            for (canStyle, focus) in [(false, PanelFocus.text), (false, .list), (false, .search)] {
                if case .style = command(code, latin, modifiers, canStyle, focus) { Issue.record("\(wanted) in \(focus)") }
            }
        }
        #expect(command(48, "\t", .control) == .enterStyles && command(124, "", [.numericPad, .function], isInRow: true) == .moveStyle(1))
        #expect(command(53, "", [], isInRow: true) == .leaveStyles && command(49, " ", [], isInRow: true) == .pressStyle)
        #expect(command(9, "v", .command) == nil && command(6, "z", .command) == nil && command(7, "x", .command) == nil)
    }

    // MARK: Styles

    @Test func actionsAreOneStepOfUndoAndKeepTheSelection() throws {
        let field = try open("<p>one <b>bold</b> two</p><p>next</p>")
        let view = field.view
        let commands: [TextCommand] = [
            .mark(.bold), .mark(.italic), .mark(.underlined), .mark(.struck), .mark(.code), .mark(.above),
            .color(StylePalette.colors[0].color), .highlight(StylePalette.highlight), .heading(2), .quote, .list(.dots), .list(.tasks),
            .align(.center), .moveDown
        ]
        for command in commands {
            field.select("two")
            let before = view.edited
            let state = "\(command)"
            field.step { view.perform(command) }
            #expect(view.edited != before && (view.string as NSString).substring(with: view.selectedRange()) == "two", "\(state)")
            #expect(Self.check(field, state))
            view.takeBack()
            #expect(view.edited == before, "\(state)")
            view.repeatAgain()
            #expect(view.edited != before, "\(state)")
            view.takeBack()
        }
        #expect(!view.canUndo)
        field.select("bold")
        field.step { view.perform(.clear) }
        #expect(!view.edited.isStyled)
        view.takeBack()
        #expect(run(field, "bold")?.isBold == true && !view.canUndo)
    }

    @Test func styleWithoutSelectionIsForTheNextLetters() throws {
        let field = try open("<p>one <b>bold</b></p>")
        let view = field.view
        field.put(after: "one")
        field.step { view.perform(.mark(.italic)) }
        #expect(view.styleState.marks == [.italic])
        type(field, "xy")
        #expect(run(field, "xy")?.isItalic == true && run(field, "one")?.isItalic == false)
        field.step { view.perform(.mark(.italic)) }
        type(field, "z")
        #expect(run(field, "z")?.isItalic == false)
        // Another place has its own style.
        field.step { view.perform(.mark(.italic)) }
        field.put(after: "bold")
        #expect(view.styleState.marks == [.bold])
        #expect(Self.check(field, "typing"))
    }

    @Test func tabChangesTheLevelOnlyInLists() throws {
        let field = try open("<p>text</p><ul><li>one</li><li>two</li></ul>")
        let view = field.view
        field.put(after: "two")
        field.step { view.insertTab(nil) }
        #expect(view.edited.paragraphs[2].content.level == 2 && view.selectedRange().length == 0)
        field.step { view.insertTab(nil) }
        #expect(view.edited.paragraphs[2].content.level == 2)
        field.step { view.insertBacktab(nil) }
        #expect(view.edited.paragraphs[2].content.level == 1)
        field.put(after: "text")
        field.step { view.insertTab(nil) }
        #expect(field.lines[0] == "text")
        view.takesTabs = true
        field.step { view.insertTab(nil) }
        #expect(field.lines[0] == "text\t")
    }

    @Test func optionEnterBreaksTheLine() throws {
        let field = try open("<p>one <b>two</b></p>")
        field.put(after: "one")
        field.step { field.view.insertNewlineIgnoringFieldEditor(nil) }
        #expect(field.lines == ["one", " two"] && Self.check(field, "line"))
    }

    @Test func arrowDownLeavesACodeBlockAtTheEnd() throws {
        let field = try open("<p><b>a</b></p><pre>first\nlast</pre>")
        let view = field.view
        field.put(after: "first")
        field.step { view.moveDown(nil) }
        #expect(field.lines.count == 3)
        field.put(after: "last")
        field.step { view.moveDown(nil) }
        #expect(field.lines == ["a", "first", "last", ""] && view.edited.paragraphs.last?.content.kind == .body)
    }

    // MARK: Markdown

    @Test(arguments: [
        ("# ", "Heading 1"), ("## ", "Heading 2"), ("### ", "Heading 3"), ("- ", "•\t"), ("* ", "•\t"), ("1. ", "1.\t"), ("4. ", "4.\t"),
        ("[] ", "☐\t"), ("[ ] ", "☐\t"), ("[x] ", "☑\t"), ("> ", "Quote")
    ]) func signsAtTheStart(_ sign: String, _ wanted: String) throws {
        for isBackspace in [false, true] {
            let field = try open("<p><b>a</b></p><p>x</p>")
            let view = field.view
            field.put(after: "a\n")
            type(field, sign)
            let content = view.edited.paragraphs[1].content
            switch wanted {
            case "Heading 1", "Heading 2", "Heading 3":
                #expect(view.styleState.kind == .heading(Int(wanted.suffix(1))!) && field.lines[1] == "x")
            case "Quote": #expect(content.quote == 1 && field.lines[1] == "x")
            default: #expect(field.lines[1] == wanted + "x")
            }
            #expect(Self.check(field, sign))
            if isBackspace { view.deleteBackward(nil) } else { view.takeBack() }
            #expect(
                field.lines[1] == sign + "x" && view.edited.paragraphs[1].content.kind == .body,
                "\(sign), backspace: \(isBackspace), \(field.lines)"
            )
            // The next Backspace is a usual one.
            field.press(#selector(NSResponder.deleteBackward))
            #expect(field.lines[1] == sign.dropLast() + "x")
        }
    }

    @Test(arguments: [("**bold**", TextMark.bold), ("*italic*", .italic), ("~~gone~~", .struck), ("`code`", .code)]) func signsAroundWords(
        _ typed: String,
        _ mark: TextMark
    ) throws {
        let field = try open("<p><b>a</b></p><p>x</p>")
        let view = field.view
        let word = typed.trimmingCharacters(in: CharacterSet(charactersIn: "*~`"))
        field.put(after: "x")
        type(field, " ")
        let before = field.lines[1]
        type(field, typed)
        #expect(field.lines[1] == before + word && run(field, word)?[mark] == true)
        // What is typed next is usual.
        type(field, "!")
        #expect(run(field, "!")?[mark] == false)
        view.takeBack()
        #expect(field.lines[1] == before + word)
        view.takeBack()
        #expect(field.lines[1].contains(typed), "\(field.lines)")
    }

    @Test func signsBeforeANewLine() throws {
        for (sign, kind) in [("```", FormattedText.Paragraph.Kind.code), ("---", .line)] {
            let field = try open("<p><b>a</b></p><p>x</p>")
            let view = field.view
            field.put(after: "a")
            field.step { view.insertLineBreak(nil) }
            type(field, sign)
            field.step { view.insertLineBreak(nil) }
            #expect(view.edited.paragraphs.contains { $0.content.kind == kind }, "\(sign) \(field.lines)")
            view.takeBack()
            #expect(
                !view.edited.paragraphs.contains { $0.content.kind == kind } && field.lines.contains { $0.hasPrefix(sign) },
                "\(sign) \(field.lines)"
            )
        }
    }

    @Test func signsStayLettersWhereTheyShould() throws {
        // In code, while a letter is composed, when pasted, and in a text without any style.
        let code = try open("<p><b>a</b></p><pre>x</pre>")
        code.put(after: "a\n")
        type(code, "# ")
        #expect(code.lines[1] == "# x")
        let pasted = try open("<p><b>a</b></p><p>x</p>")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("*word*", forType: .string)
        pasted.put(after: "x")
        pasted.step { _ = pasted.view.readSelection(from: pasteboard, type: .string) }
        #expect(pasted.lines[1] == "x*word*")
        let plain = try Field(FormattedText.plain("x"))
        plain.view.setSelectedRange(NSRange(location: 0, length: 0))
        type(plain, "- ")
        #expect(plain.lines == ["- x"])
    }

    // MARK: Tasks

    @Test func checkboxIsMarkedWithoutEditing() throws {
        let field = try open("<ul><li><input type=checkbox> one</li><li><input type=checkbox checked> two</li></ul>")
        let view = field.view
        #expect(field.lines == ["☐\tone", "☑\ttwo"])
        view.setEditing(false, cursor: nil)
        field.step { view.toggleTask(0) }
        #expect(field.lines == ["☑\tone", "☑\ttwo"] && field.reported == view.edited)
        field.step { view.toggleTask(1) }
        #expect(field.lines[1] == "☐\ttwo")
    }

    // MARK: A plain text

    private func openPlain(_ text: String) async throws -> (PanelModel, DatabaseClipRepository, Output, NSWindow, ClipItem) {
        let item = ClipItem(content: .text(text), type: ClipType(.text), lastCopiedAt: Date())
        let repository = try DatabaseClipRepository.temporary([item])
        let output = Output()
        let model = PanelModel(repository: repository, recording: .on)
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
        return (model, repository, output, window, item)
    }

    @Test func plainTextGetsItsFirstStyle() async throws {
        let (model, _, output, window, item) = try await openPlain("water the garden\nbuy seeds")
        defer { window.close() }
        #expect(!model.showsStyleRow && !model.offersPlain)
        await model.perform(.edit)
        try await settle()
        #expect(model.showsStyleRow && find(window) == nil)
        // Nothing that a plain text has already changes it.
        await model.perform(.style(.body))
        try await settle()
        #expect(find(window) == nil && !model.isEdited(item.id))
        await model.perform(.style(.heading(1)))
        try await settle()
        let view = try await found { find(window) }
        #expect(
            view.edited.isStyled && model.isEdited(item.id) && view.string == "water the garden\nbuy seeds\n"
                && model.styles.state.kind == .heading(1)
        )
        // Without the style it is the plain text again.
        view.perform(.body)
        try await settle()
        #expect(!model.isEdited(item.id) && find(window) === view)
        view.perform(.list(.dots))
        try await settle()
        await model.choose(item.id, .copy)
        let page = try #require(html(output.formats.last))
        #expect(page.contains("<li>") && page.contains("water the garden") && output.saved.count == 1 && output.texts.isEmpty)
        // The panel is still open and shows the new item in the same view.
        await model.historyChanged()
        try await settle()
        #expect(model.list.items.count == 2)
    }

    @Test func clearedStylesGiveThePlainTextBack() async throws {
        let html = "<p>one <b>bold</b></p>"
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let (model, repository, output) = try await make(item, html)
        guard case .text(let original, _) = model.formatting else { throw CocoaError(.formatting) }
        var text = EditedText(original)
        let edit = try #require(text.applying(.clear, to: TextSelection(TextPlace(0, 0), TextPlace(0, 8)), NumberedLists(original)))
        _ = text.apply(edit, NumberedLists(original))
        model.edit(text, of: item, original)
        #expect(!text.isStyled && model.isEdited(item.id) && !model.offersPlain)
        await model.choose(item.id, .copy)
        #expect(output.texts == [.text("one bold")] && output.formats.isEmpty)
        // It is the same text, so no new item appears and the original has its styles.
        await model.historyChanged()
        #expect(model.list.items.map(\.id) == [item.id] && !model.isEdited(item.id))
        #expect(try await repository.formats(item.id) == Self.formats(html))
    }

    // MARK: Reset

    @Test func resetCanBeTakenBack() async throws {
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, _) = try await make(item, "<p>one <b>bold</b></p>")
        try change(model, "one", "two")
        model.resetEdit(of: item.id)
        #expect(!model.isEdited(item.id) && model.resetChanges != nil)
        await model.perform(.undoReset)
        #expect(model.editedText(item.id) == "two bold" && model.resetChanges == nil && model.styledDrafts.count == 1)
        // A new change ends the time for it.
        model.resetEdit(of: item.id)
        try await settle()
        try change(model, "one", "six")
        #expect(model.resetChanges == nil && model.editedText(item.id) == "six bold")
        // The same for a plain text.
        await model.bringBackChanges()
        #expect(model.editedText(item.id) == "six bold")
    }

    /// The buttons show the text that came back, not the changes that are gone.
    @Test func rowFollowsAReset() async throws {
        let (model, _, _, window, item) = try await openPlain("water the garden\nbuy seeds")
        defer { window.close() }
        await model.perform(.edit)
        try await settle()
        await model.perform(.style(.heading(1)))
        try await settle()
        #expect(model.styles.state.kind == .heading(1))
        model.resetEdit(of: item.id)
        try await settle()
        #expect(model.styles.state.kind == .body && !model.isEdited(item.id))
        await model.perform(.undoReset)
        try await settle()
        #expect(model.styles.state.kind == .heading(1) && model.isEdited(item.id))
    }

    // MARK: After a restart

    private func reopened(_ repository: any ClipRepository) async -> PanelModel {
        let model = PanelModel(repository: nil, recording: .on)
        await model.replaceRepository(repository)
        await model.prepareForOpening(targetIsTerminal: false)
        return model
    }

    @Test func unfinishedChangesSurviveARestart() async throws {
        let styled = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let plain = ClipItem(content: .text("seeds"), type: ClipType(.text), lastCopiedAt: Date().addingTimeInterval(-60))
        let (model, repository, _) = try await make(styled, "<p>one <b>bold</b></p>")
        _ = try await repository.add(ClipCapture(.text("seeds"), sourceName: "Test"), limits: .unlimited)
        model.draftSavingTime = .milliseconds(30)
        model.rememberCursor(NSRange(location: 2, length: 0), of: styled.id)
        try change(model, "one", "two")
        try await settle(.milliseconds(400))
        #expect(try await repository.drafts().count == 1 && !model.diskError)

        let next = await reopened(repository)
        #expect(
            next.editedText(styled.id) == "two bold" && next.styledDrafts.count == 1
                && next.cursors[styled.id] == NSRange(location: 2, length: 0)
        )
        next.select(styled.id)
        await next.waitForPreview()
        // It is pasted with the styles of the copy, and after that nothing waits any more.
        let output = Output()
        next.onWriteFormats = {
            output.formats.append($0)
            return .written
        }
        next.onSaveEdited = { try? await repository.add($0, limits: .unlimited) }
        await next.choose(styled.id, .copy)
        #expect(html(output.formats.first) == "<p>two <b>bold</b></p>")
        await next.saveDrafts()
        #expect(try await repository.drafts().isEmpty && plain.text == "seeds")
    }

    @Test func changesStayInMemoryWhenTheDiskFails() async throws {
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let base = try DatabaseClipRepository.temporary([item])
        let repository = SlowRepository(base)
        try await base.setFormats(Self.formats("<p>one <b>bold</b></p>"), id: item.id)
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await repository.failToSaveDrafts(true)
        try change(model, "one", "two")
        await model.saveDrafts()
        #expect(model.diskError && model.editedText(item.id) == "two bold")
        await repository.failToSaveDrafts(false)
        await model.saveDrafts()
        #expect(try await base.drafts().count == 1)
        // Quitting takes what is not written yet.
        model.resetEdit(of: item.id)
        let left = model.takeUnsavedDrafts()
        #expect(left.count == 1 && left[item.id] == .some(nil))
    }

    /// The app may quit in the middle of the writing.
    @Test func changesAreUnsavedUntilTheyAreWritten() async throws {
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let base = try DatabaseClipRepository.temporary([item])
        let repository = SlowRepository(base)
        try await base.setFormats(Self.formats("<p>one <b>bold</b></p>"), id: item.id)
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await repository.delayDrafts(.milliseconds(300))
        try change(model, "one", "two")
        let saving = Task { await model.saveDrafts() }
        while await repository.changes.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.takeUnsavedDrafts().count == 1)
        await saving.value
        #expect(model.takeUnsavedDrafts().isEmpty)
        #expect(try await base.drafts().count == 1)
    }
}
