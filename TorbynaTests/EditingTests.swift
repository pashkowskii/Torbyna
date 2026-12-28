import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

@MainActor
struct EditingTests {
    private let original = "func total() int {\n\treturn 1\n}\n"

    private final class Output {
        var written: [ClipCapture.Payload] = []
        var saved: [ClipCapture] = []
        var chosen: [PrimaryAction] = []
        var outcome = PasteboardWriter.Outcome.written
        var isSaving = true
    }

    private func makeModel(_ recording: RecordingState = .on) async throws -> (PanelModel, DatabaseClipRepository, ClipItem, Output) {
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        let item = ClipItem(content: .text(original), type: .code(.go), sourceName: "GoLand", lastCopiedAt: old, pinnedAt: old)
        let repository = try DatabaseClipRepository.temporary([item])
        let output = Output()
        let model = PanelModel(repository: repository, recording: recording)
        model.onWrite = {
            output.written.append($0)
            return output.outcome
        }
        model.onSaveEdited = {
            output.saved.append($0)
            return output.isSaving ? UUID() : nil
        }
        model.onChoose = { output.chosen.append($0) }
        await model.prepareForOpening(targetIsTerminal: false)
        return (model, repository, item, output)
    }

    @Test func editedTextIsWrittenAndTheOldItemStays() async throws {
        let (model, repository, item, output) = try await makeModel()
        let before = try await repository.item(item.id)
        let text = "\t  func total() int { return 2 } \r\n\n їжак 🙂\t"
        model.edit(text, of: item)
        await model.perform(.copy)
        #expect(output.written == [.text(text)] && output.chosen == [.copy])
        #expect(try await repository.item(item.id) == before)
        let capture = try #require(output.saved.first)
        #expect(output.saved.count == 1 && capture.payload == .text(text) && capture.sourceName == "Torbyna")
        #expect(model.drafts.isEmpty)

        let id = try #require(await repository.add(capture, limits: .unlimited))
        let new = try await repository.item(id)
        #expect(id != item.id && new.text == text && new.type == .code(.go) && !new.isPinned && new.tags.isEmpty)
        // The same text once more raises the item, there is no second one.
        #expect(try await repository.add(capture, limits: .unlimited) == id)
    }

    @Test func unchangedTextWorksAsBefore() async throws {
        let (model, _, item, output) = try await makeModel()
        model.edit(original + "x", of: item)
        model.edit(original, of: item)
        #expect(model.drafts.isEmpty)
        await model.perform(.copy)
        #expect(output.written == [.text(original)] && output.saved.isEmpty)
    }

    /// These two look the same and are equal for `==`, but their bytes differ.
    @Test func compositionOfLettersIsAChange() async throws {
        let item = ClipItem(content: .text("\u{457}"), type: ClipType(.text), lastCopiedAt: Date())
        let model = PanelModel(repository: try DatabaseClipRepository.temporary([item]), recording: .on)
        model.edit("\u{456}\u{308}", of: item)
        #expect(model.drafts[item.id] != nil)
    }

    /// The changes are nowhere else, so they stay in the preview.
    @Test func pauseWritesButDoesNotSave() async throws {
        for state in [RecordingState.off, .paused(until: Date() + 600)] {
            let (model, _, item, output) = try await makeModel(state)
            model.edit("made up", of: item)
            await model.perform(.copy)
            #expect(output.written == [.text("made up")] && output.saved.isEmpty && model.drafts[item.id] == "made up")
        }
        let (model, _, item, output) = try await makeModel()
        output.isSaving = false
        model.edit("made up", of: item)
        await model.perform(.copy)
        #expect(output.written.count == 1 && model.drafts[item.id] == "made up")
    }

    @Test func emptyTextIsNotWritten() async throws {
        let (model, _, item, output) = try await makeModel()
        model.edit("", of: item)
        await model.perform(.primary)
        await model.perform(.copy)
        #expect(output.written.isEmpty && output.chosen.isEmpty && model.drafts[item.id]?.isEmpty == true)
    }

    @Test func draftWaitsUntilItIsUsedOrReset() async throws {
        let (model, _, item, output) = try await makeModel()
        model.edit("made up", of: item)
        await model.perform(.escape)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.drafts[item.id] == "made up")
        output.outcome = .failed
        await model.perform(.copy)
        #expect(model.drafts[item.id] == "made up" && output.saved.isEmpty && model.copyProblem == .copyFailed)
        model.resetEdit(of: item.id)
        #expect(model.drafts.isEmpty)
        model.edit("made up", of: item)
        // "Undo" would bring it back too.
        await model.delete(item.id)
        #expect(model.drafts[item.id] == "made up")
        await model.finishDeletion()
        #expect(model.drafts.isEmpty)
    }

    /// The real text view: typing, a new line, undo and reset.
    @Test func fieldTakesFocusAndEditsExactly() async throws {
        let (model, _, item, _) = try await makeModel()
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 880, height: 560),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: PanelView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        func find(_ view: NSView) -> NSTextView? {
            (view as? NSTextView).flatMap { $0.isFieldEditor ? nil : $0 } ?? view.subviews.lazy.compactMap(find).first
        }
        let field = try await found { find(host) }
        // The selection only shows the text, ⌘E puts the cursor into it.
        #expect(window.firstResponder !== field && field.isEditable && field.string == original)
        await model.perform(.edit)
        // Heavy tests next to this one can hold the main thread.
        for _ in 0..<40 where window.firstResponder !== field { try await settle() }
        #expect(window.firstResponder === field && find(host) === field)

        field.insertText("\"a\" -- (c) ", replacementRange: field.selectedRange())
        field.doCommand(by: #selector(NSResponder.insertLineBreak))
        try await settle()
        #expect(model.drafts[item.id] == "\"a\" -- (c) \n" + original)
        #expect(field.selectedRange().location == 12)

        while field.undoManager?.canUndo == true { field.undoManager?.undo() }
        try await settle()
        #expect(field.string == original)
        #expect(model.drafts[item.id] == nil)
        while field.undoManager?.canRedo == true { field.undoManager?.redo() }
        try await settle()
        #expect(field.string.hasPrefix("\"a\"") && model.drafts[item.id] == field.string)
        #expect(field.undoManager !== window.undoManager)
        model.resetEdit(of: item.id)
        try await settle()

        field.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        try await settle()
        model.resetEdit(of: item.id)
        try await settle()
        #expect(field.string == original && field.undoManager?.canUndo == false)

        await model.perform(.escape)
        try await settle()
        #expect(model.focus == .list && window.firstResponder !== field)
        // A click into the text.
        window.makeFirstResponder(field)
        try await settle()
        #expect(model.focus == .text && window.firstResponder === field)
        // The text grows a little without losing anything.
        model.toggleSidebar()
        try await settle()
        #expect((field.typingAttributes[.font] as? NSFont)?.pointSize == 13 && field.string == original && model.focus == .text)
        model.focus = .search
        try await settle()
        #expect(window.firstResponder !== field)
    }

    /// The row says "Edited", so ⌘1–⌘9 takes the changes of an item that is not selected too.
    @Test func numbersTakeTheChangesOfAnotherItem() async throws {
        let (model, repository, item, output) = try await makeModel()
        try await repository.add(ClipCapture(.text("another one")), limits: .unlimited)
        await model.historyChanged()
        let other = try #require(model.list.items.first { $0.id != item.id }?.id)
        model.edit("made up", of: item)
        model.select(other)
        await model.perform(.primary)
        await model.perform(.primaryForShortcut(1))
        #expect(output.written == [.text("another one"), .text("made up")] && model.selection == item.id)
        #expect(output.saved.count == 1 && model.drafts[item.id] == nil)
    }

    /// The guides follow the text while typing and never get into it.
    @Test func guidesAreOnlyDrawn() throws {
        let text = "a {\n\tb {\n\n\t\tc\n\t}\n}"
        func view(_ isMonospaced: Bool) -> ExactTextView {
            ExactTextView(text: text, isMonospaced: isMonospaced, label: "", onEdit: { _ in }, pasteboard: .withUniqueName())
        }
        let host = NSHostingView(rootView: view(true))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 300)
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
        let field = try #require(find(host))
        // One, two (the empty line), two and one.
        var rects = field.guideRects(in: field.bounds)
        #expect(rects.count == 6 && Set(rects.map(\.minX)).count == 2)
        let left = rects.filter { $0.minX == rects[0].minX }
        #expect(zip(left, left.dropFirst()).allSatisfy { abs($0.maxY - $1.minY) < 0.01 })
        #expect(field.string == text)

        field.insertText("\t", replacementRange: NSRange(location: 0, length: 0))
        rects = field.guideRects(in: field.bounds)
        #expect(rects.count == 7 && field.string == "\t" + text)

        host.rootView = view(false)
        host.layoutSubtreeIfNeeded()
        #expect(field.guideRects(in: field.bounds).isEmpty)
    }

    /// The keys reach the field the same way as from the keyboard.
    @Test func bracketsAndNewLinesInCode() throws {
        func make(_ text: String, isMonospaced: Bool = true) throws -> (NSWindow, CodeTextView) {
            let window = NSWindow(
                contentRect: NSRect(x: -3000, y: 0, width: 300, height: 300),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            let host = NSHostingView(
                rootView: ExactTextView(
                    text: text,
                    isMonospaced: isMonospaced,
                    label: "",
                    style: CodeStyle(.code(.go)),
                    onEdit: { _ in },
                    pasteboard: .withUniqueName()
                )
            )
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(find).first }
            let field = try #require(find(host))
            window.makeFirstResponder(field)
            field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
            return (window, field)
        }
        func press(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags, _ window: NSWindow, _ field: CodeTextView)
            throws
        {
            field.keyDown(
                with: try #require(
                    NSEvent.keyEvent(
                        with: .keyDown,
                        location: .zero,
                        modifierFlags: modifiers,
                        timestamp: 0,
                        windowNumber: window.windowNumber,
                        context: nil,
                        characters: characters,
                        charactersIgnoringModifiers: characters,
                        isARepeat: false,
                        keyCode: code
                    )
                )
            )
        }
        func type(_ text: String, _ field: CodeTextView) {
            field.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }

        for modifiers in [NSEvent.ModifierFlags.shift, .option, .control] {
            let (window, field) = try make("if a ")
            defer { window.close() }
            type("{", field)
            #expect(field.string == "if a {}" && field.selectedRange().location == 6)
            try press(36, "\r", modifiers, window, field)
            #expect(field.string == "if a {\n\t\n}" && field.selectedRange().location == 8)
            type("b", field)
            type("(", field)
            type(")", field)
            #expect(field.string == "if a {\n\tb()\n}" && field.selectedRange().location == 11)
            while field.undoManager?.canUndo == true { field.undoManager?.undo() }
            #expect(field.string == "if a ")
        }

        let (window, field) = try make("a")
        defer { window.close() }
        type("[", field)
        try press(51, "\u{7F}", [], window, field)
        #expect(field.string == "a")
        // A bracket that was there before is not stepped over.
        type("[]", field)
        field.setSelectedRange(NSRange(location: 2, length: 0))
        type("]", field)
        #expect(field.string == "a[]]")

        // Quotes: the closing one is stepped over, Backspace removes an empty pair, Tab adds a level.
        let (quoteWindow, quoted) = try make("a = ")
        defer { quoteWindow.close() }
        type("\"", quoted)
        #expect(quoted.string == "a = \"\"" && quoted.selectedRange().location == 5)
        type("b", quoted)
        type("\"", quoted)
        type("'", quoted)
        #expect(quoted.string == "a = \"b\"''")
        try press(51, "\u{7F}", [], quoteWindow, quoted)
        #expect(quoted.string == "a = \"b\"")
        try press(48, "\t", [], quoteWindow, quoted)
        #expect(quoted.string == "a = \"b\"\t")

        // Plain text has no such rules.
        let (plainWindow, plain) = try make("\ta ", isMonospaced: false)
        defer { plainWindow.close() }
        type("(", plain)
        type("\"", plain)
        try press(36, "\r", .shift, plainWindow, plain)
        #expect(plain.string == "\ta (\"\n")
    }
}
