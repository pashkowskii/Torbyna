import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

@MainActor
struct PanelKeyMapTests {
    private func command(_ code: UInt16, _ character: String = "", _ modifiers: NSEvent.ModifierFlags = [], _ place: PanelKeyMap.Place)
        -> PanelCommand?
    {
        PanelKeyMap.command(keyCode: code, character: character, modifiers: modifiers, place: place)
    }
    private func at(_ focus: PanelFocus, hasQuery: Bool = false) -> PanelKeyMap.Place { .history(focus, hasQuery: hasQuery) }
    private let everywhere: [PanelFocus] = [.search, .sections, .calendar, .list, .preview, .text]

    @Test func spaceTypesOnlyInFieldsWithText() {
        #expect(command(49, " ", [], at(.search, hasQuery: true)) == nil && command(49, " ", [], at(.text)) == nil)
        for focus in [PanelFocus.search, .sections, .list, .preview] { #expect(command(49, " ", [], at(focus)) == .space) }
        for focus in [PanelFocus.sections, .list, .preview] { #expect(command(49, " ", [], at(focus, hasQuery: true)) == .space) }
        #expect(command(49, " ", [], .other) == nil)
    }

    @Test func sidebarAndEditingWorkFromAnywhere() {
        for focus in everywhere {
            #expect(command(1, "s", [.command, .control], at(focus)) == .toggleSidebar)
            #expect(command(14, "e", .command, at(focus)) == .edit)
            #expect(command(36, "\r", .command, at(focus)) == .copy)
        }
        #expect(command(1, "s", [.command, .control], .other) == nil && command(14, "e", .command, .other) == nil)
        #expect(command(1, "s", .command, at(.list)) == nil)
    }

    @Test func lettersInTheListStartTheSearch() {
        for focus in [PanelFocus.list, .sections, .calendar] {
            for typed in ["a", "Є", "7", "«"] { #expect(PanelKeyMap.startsSearch(typed, [], place: at(focus))) }
            #expect(PanelKeyMap.startsSearch("A", .shift, place: at(focus, hasQuery: true)))
            #expect(
                !PanelKeyMap.startsSearch("a", .command, place: at(focus)) && !PanelKeyMap.startsSearch("a", .control, place: at(focus))
            )
            // Backspace, the forward delete and an arrow
            for typed in ["\u{7F}", "\u{F728}", "\u{F702}", ""] { #expect(!PanelKeyMap.startsSearch(typed, [], place: at(focus))) }
        }
        for place in [at(.search), at(.text), at(.preview), .picker, .question, .settings, .wholePanel()] {
            #expect(!PanelKeyMap.startsSearch("a", [], place: place))
        }
    }

    @Test func typingInTheListGoesToTheSearchField() async throws {
        let now = Date()
        let items = ["garden", "kitchen"].map { ClipItem(content: .text($0), type: ClipType(.text), lastCopiedAt: now - 60) }
        let model = PanelModel(repository: try DatabaseClipRepository.temporary(items), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 880, height: 560),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: PanelView(model: model))
        window.orderFrontRegardless()
        func wait(_ condition: () -> Bool) async { for _ in 0..<60 where !condition() { try? await Task.sleep(for: .milliseconds(50)) } }
        await wait { window.firstResponder is NSTextView }
        await model.search("ga")
        model.select(try #require(model.selection))
        await wait { !(window.firstResponder is NSTextView) }
        #expect(model.focus == .list && !(window.firstResponder is NSTextView))
        model.focus = .search
        SearchField.takeKeys(in: window)
        (window.firstResponder as? NSTextView)?.insertText("r", replacementRange: NSRange(location: NSNotFound, length: 0))
        await wait { model.focus == .search && model.query.text == "gar" }
        #expect(model.focus == .search && model.query.text == "gar")
    }

    @Test func arrowsInSections() {
        #expect(command(125, "", [.numericPad, .function], at(.sections)) == .moveSection(1))
        #expect(command(126, "", [.numericPad, .function], at(.sections)) == .moveSection(-1))
        #expect(command(124, "", [.numericPad, .function], at(.sections)) == .openSectionMenu)
        #expect(command(124, "", [.numericPad, .function], at(.search)) == nil)
    }

    @Test func shiftAndArrowsChooseNeighbors() {
        for focus in [PanelFocus.search, .list] {
            #expect(command(125, "", [.shift, .numericPad, .function], at(focus, hasQuery: true)) == .extendChoice(1))
            #expect(command(126, "", [.shift, .numericPad, .function], at(focus)) == .extendChoice(-1))
        }
        for focus in [PanelFocus.sections, .preview, .text] {
            #expect(command(125, "", [.shift, .numericPad, .function], at(focus)) == nil)
        }
        #expect(command(125, "", [.shift, .numericPad, .function], at(.calendar)) == .moveDay(7, extending: true))
        #expect(command(125, "", [.shift, .option, .numericPad, .function], at(.list)) == nil && command(125, "", .shift, .picker) == nil)
    }

    @Test func farMovesInTheList() {
        for focus in [PanelFocus.search, .list] {
            #expect(
                command(116, "", .function, at(focus, hasQuery: true)) == .move(-7) && command(121, "", .function, at(focus)) == .move(7)
            )
            #expect(
                command(126, "", [.command, .numericPad, .function], at(focus)) == .moveToEnd(-1)
                    && command(125, "", [.command, .numericPad, .function], at(focus, hasQuery: true)) == .moveToEnd(1)
            )
            #expect(command(115, "", .function, at(focus)) == .moveToEnd(-1) && command(119, "", .function, at(focus)) == .moveToEnd(1))
        }
        // With a text in the field they are about the text.
        #expect(
            command(115, "", .function, at(.search, hasQuery: true)) == nil
                && command(119, "", .function, at(.list, hasQuery: true)) == .moveToEnd(1)
        )
        for (code, focus) in [(UInt16(116), PanelFocus.text), (121, .preview), (115, .text), (119, .sections), (121, .calendar)] {
            #expect(command(code, "", .function, at(focus)) == nil)
        }
        for focus in [PanelFocus.text, .preview, .sections, .calendar] {
            #expect(command(125, "", [.command, .numericPad, .function], at(focus)) == nil)
        }
    }

    @Test func copyAndTheMenuOfARow() {
        // In a field and in a text ⌘C takes the selected part.
        for focus in everywhere { #expect(command(8, "c", .command, at(focus)) == (focus == .list ? .copy : nil)) }
        for focus in everywhere {
            #expect(command(36, "\r", .control, at(focus)) == ([.search, .list].contains(focus) ? .openRowMenu : nil))
        }
        for place in [PanelKeyMap.Place.other, .picker, .settings] {
            #expect(command(8, "c", .command, place) == nil && command(36, "\r", .control, place) != .openRowMenu)
        }
    }

    @Test func deleteWorksOnlyInList() {
        for focus in everywhere {
            #expect(command(51, "", .command, at(focus)) == ([.search, .list, .preview].contains(focus) ? .delete : nil))
        }
        // There it deletes what was typed.
        #expect(
            command(51, "", .command, at(.search, hasQuery: true)) == nil && command(51, "", .command, at(.list, hasQuery: true)) == .delete
        )
    }

    @Test func undoBringsTheItemBackExceptInATextOrAPicker() {
        for focus in everywhere {
            #expect(
                command(6, "z", .command, .history(focus, hasQuery: true, canUndoDeletion: true)) == (focus == .text ? nil : .undoDeletion)
            )
            #expect(command(6, "z", .command, at(focus)) == nil)
            #expect(command(6, "z", [.command, .shift], .history(focus, hasQuery: false, canUndoDeletion: true)) == nil)
        }
        for place in [PanelKeyMap.Place.picker, .settings, .editor, .question, .other] {
            #expect(command(6, "z", .command, place) != .undoDeletion)
        }
    }

    @Test func enterVariants() {
        for place in [at(.search), at(.sections), at(.list), at(.preview), at(.text)] {
            #expect(command(36, "\r", [], place) == .primary)
            #expect(command(36, "\r", .command, place) == .copy)
        }
        #expect(command(36, "\r", [], .other) == .confirmMessage && command(36, "\r", .command, .other) == nil)
    }

    @Test func settingsEditorAndQuestion() {
        #expect(
            command(125, "", [.numericPad, .function], .settings) == .moveSettings(1)
                && command(126, "", [.numericPad, .function], .settings) == .moveSettings(-1)
        )
        for place in [PanelKeyMap.Place.settings, .editor, .question] {
            #expect(command(53, "", [], place) == .escape)
            #expect(
                command(3, "f", .command, place) == nil && command(51, "", .command, place) == nil
                    && command(43, ",", .command, place) == nil
            )
        }
        // The name field saves by Enter itself. A deletion is never confirmed by it.
        #expect(command(36, "\r", [], .editor) == nil && command(125, "", [.numericPad, .function], .editor) == nil)
        for modifiers in [NSEvent.ModifierFlags(), .command] { #expect(command(36, "\r", modifiers, .question) == .nothing) }
    }

    /// The preview is a text field: everything that is not a panel shortcut belongs to it.
    @Test func previewLeavesEditingKeysToTheText() {
        for modifiers in [NSEvent.ModifierFlags.shift, .option, .control] { #expect(command(36, "\r", modifiers, at(.text)) == nil) }
        #expect(command(49, " ", [], at(.text)) == nil && command(48, "\t", [], at(.text)) == nil && command(51, "", [], at(.text)) == nil)
        for code in [UInt16(123), 124, 125, 126] { #expect(command(code, "", [.numericPad, .function], at(.text)) == nil) }
        #expect(command(48, "\t", .shift, at(.text)) == nil)
        for (code, letter) in [(UInt16(6), "z"), (0, "a"), (8, "c"), (9, "v"), (7, "x")] {
            #expect(command(code, letter, .command, at(.text)) == nil)
        }
        #expect(command(53, "", [], at(.text)) == .escape && command(76, "", .numericPad, at(.text)) == .primary)
    }

    @Test func arrowsMoveSelectionWhileSearchIsFocused() {
        #expect(command(125, "", [.numericPad, .function], at(.search)) == .move(1))
        #expect(command(126, "", [.numericPad, .function], at(.search)) == .move(-1))
        #expect(command(123, "", [], at(.search)) == nil)
        #expect(command(125, "", [], at(.preview)) == .move(1))
    }

    @Test func calendarKeys() {
        let place = at(.calendar)
        for (code, days) in [(UInt16(123), -1), (124, 1), (125, 7), (126, -7)] {
            #expect(command(code, "", [.numericPad, .function], place) == .moveDay(days, extending: false))
            #expect(command(code, "", .shift, place) == .moveDay(days, extending: true))
        }
        #expect(command(36, "\r", [], place) == .chooseDay && command(49, " ", [], place) == .chooseDay)
        #expect(command(36, "\r", .command, place) == .copy)
        for focus in everywhere { #expect(command(2, "d", .command, at(focus)) == .toggleCalendar) }
        #expect(command(2, "d", .command, .other) == nil)
    }

    @Test func typePickerKeys() {
        #expect(
            command(125, "", [.numericPad, .function], .picker) == .moveType(1)
                && command(126, "", [.numericPad, .function], .picker) == .moveType(-1)
        )
        #expect(command(36, "\r", [], .picker) == .chooseType && command(76, "\r", [], .picker) == .chooseType)
        #expect(command(48, "\t", [], .picker) == .focusNext && command(48, "\t", .shift, .picker) == .focusPrevious)
        #expect(
            command(53, "", [], .picker) == .escape && command(2, "d", .command, .picker) == .toggleCalendar
                && command(3, "f", .command, .picker) == .focusSearch
        )
        // Letters and spaces belong to its field, and nothing happens to the item behind it.
        #expect(command(49, " ", [], .picker) == nil && command(1, "s", [], .picker) == nil)
        #expect(
            command(36, "\r", .command, .picker) == nil && command(51, "", .command, .picker) == nil
                && command(35, "p", .command, .picker) == nil
        )
        #expect(command(18, "1", .command, .picker) == nil && command(17, "t", .command, .picker) == nil)
    }

    @Test func tagsOpenFromAnywhereInTheHistory() {
        for focus in everywhere { #expect(command(17, "t", .command, at(focus)) == .openTags) }
        for focus in everywhere { #expect(command(38, "j", .command, at(focus)) == .convert) }
        #expect(
            command(38, "j", .command, .picker) == nil && command(38, "j", .command, .other) == nil
                && command(38, "j", [], at(.text)) == nil
        )
        #expect(command(17, "t", .command, .other) == nil)
        // The Ukrainian layout has another letter on this key.
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "е",
            charactersIgnoringModifiers: "е",
            isARepeat: false,
            keyCode: 17
        )!
        #expect(PanelKeyMap.command(for: event, place: at(.list)) == .openTags)
    }

    /// Return held after choosing a type would copy the item too. A held arrow goes on.
    @Test func heldKeyChoosesOnlyOnce() throws {
        func press(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags, _ place: PanelKeyMap.Place, isHeld: Bool) throws -> PanelCommand? {
            PanelKeyMap.command(
                for: try #require(
                    NSEvent.keyEvent(
                        with: .keyDown,
                        location: .zero,
                        modifierFlags: modifiers,
                        timestamp: 0,
                        windowNumber: 0,
                        context: nil,
                        characters: "",
                        charactersIgnoringModifiers: "",
                        isARepeat: isHeld,
                        keyCode: code
                    )
                ),
                place: place
            )
        }
        let keys: [(NSEvent.ModifierFlags, PanelKeyMap.Place, PanelCommand)] = [
            ([], at(.list), .primary), (.shift, at(.list), .primaryPlain), (.command, at(.list), .copy), ([], .picker, .chooseType),
            ([], at(.calendar), .chooseDay)
        ]
        for (modifiers, place, command) in keys {
            #expect(try press(36, modifiers, place, isHeld: false) == command)
            // Not `nil`: the key would get into the field.
            #expect(try press(36, modifiers, place, isHeld: true) == .nothing)
        }
        #expect(try press(125, [], at(.list), isHeld: true) == .move(1))
    }

    @Test func textOfAnImage() {
        for focus in everywhere { #expect(command(8, "c", [.command, .shift], at(focus)) == .copyOtherForm) }
        #expect(command(8, "c", [.command, .shift], .picker) == nil && command(8, "c", [.command, .shift], .other) == nil)
    }

    /// Nothing typed over the enlarged image gets into the search field under it.
    @Test func enlargedImageKeys() {
        #expect(command(49, " ", [], .image) == .closeImage && command(53, "", [], .image) == .escape)
        #expect(command(36, "\r", [], .image) == .primary && command(76, "\r", .command, .image) == .copy)
        for key in [
            command(0, "a", [], .image), command(125, "", [], .image), command(48, "\t", [], .image), command(9, "v", .command, .image),
            command(3, "f", .command, .image), command(43, ",", .command, .image), command(51, "", .command, .image)
        ] {
            #expect(key == .nothing)
        }
        #expect(command(12, "q", .command, .image) == nil)
    }

    @Test func quittingAndHidingWorkEverywhere() throws {
        for place in everywhere.map({ at($0) }) + [
            .other, .settings, .editor, .question, .picker, .link, .image, .imageOverText, .find(isWholePanel: true), .wholePanel()
        ] {
            #expect(command(12, "q", .command, place) == nil && command(4, "h", .command, place) == .hide)
        }
        let quit = try #require(AppDelegate.mainMenu().items.flatMap { $0.submenu?.items ?? [] }.first { $0.keyEquivalent == "q" })
        #expect(quit.action == #selector(NSApplication.terminate(_:)) && quit.keyEquivalentModifierMask == .command)
    }

    @Test func commandShortcuts() {
        #expect(command(3, "f", .command, at(.list)) == .focusSearch)
        #expect(command(35, "p", .command, at(.text)) == .togglePin && command(35, "p", .command, at(.search)) == .togglePin)
        #expect(command(43, ",", .command, .other) == .openSettings)
        #expect(command(18, "1", .command, at(.search)) == .primaryForShortcut(1))
        #expect(command(29, "0", .command, at(.search)) == nil)
        #expect(command(9, "v", [.command, .shift], at(.search)) == nil)
        #expect(command(53, "", [], .other) == .escape)
        #expect(command(48, "\t", .shift, at(.list)) == .focusPrevious)
        #expect(command(48, "\t", [], .other) == nil)
    }
}
