import AppKit
import Testing
@testable import Torbyna

@MainActor
struct PanelKeyMapTests {
    private func command(_ code: UInt16, _ character: String = "", _ modifiers: NSEvent.ModifierFlags = [], _ place: PanelKeyMap.Place) -> PanelCommand? {
        PanelKeyMap.command(keyCode: code, character: character, modifiers: modifiers, place: place)
    }

    @Test func spaceTypesInSearchAndPreviewsInList() {
        #expect(command(49, " ", [], .history(.search)) == nil)
        #expect(command(49, " ", [], .history(.list)) == .preview)
        #expect(command(49, " ", [], .history(.filters)) == .activateFilter)
    }

    @Test func deleteWorksOnlyInList() {
        #expect(command(51, "", .command, .history(.list)) == .delete)
        #expect(command(51, "", .command, .history(.search)) == nil)
        #expect(command(51, "", .command, .preview) == nil)
    }

    @Test func enterVariants() {
        for place in [PanelKeyMap.Place.history(.search), .history(.list), .preview] {
            #expect(command(36, "\r", [], place) == .primary)
            #expect(command(36, "\r", .command, place) == .copy)
        }
        #expect(command(36, "\r", [], .other) == nil)
    }

    /// The preview is a text field: everything that is not a panel shortcut belongs to it.
    @Test func previewLeavesEditingKeysToTheText() {
        for modifiers in [NSEvent.ModifierFlags.shift, .option, .control] { #expect(command(36, "\r", modifiers, .preview) == nil) }
        #expect(command(49, " ", [], .preview) == nil && command(48, "\t", [], .preview) == nil && command(51, "", [], .preview) == nil)
        for code in [UInt16(123), 124, 125, 126] { #expect(command(code, "", [.numericPad, .function], .preview) == nil) }
        for (code, letter) in [(UInt16(6), "z"), (0, "a"), (8, "c"), (9, "v"), (7, "x")] { #expect(command(code, letter, .command, .preview) == nil) }
        #expect(command(53, "", [], .preview) == .escape && command(76, "", .numericPad, .preview) == .primary)
    }

    @Test func arrowsMoveSelectionWhileSearchIsFocused() {
        #expect(command(125, "", [.numericPad, .function], .history(.search)) == .move(1))
        #expect(command(126, "", [.numericPad, .function], .history(.search)) == .move(-1))
        #expect(command(123, "", [], .history(.search)) == nil)
        #expect(command(124, "", [], .history(.filters)) == .moveFilter(1))
    }

    @Test func calendarKeys() {
        let place = PanelKeyMap.Place.history(.calendar)
        for (code, days) in [(UInt16(123), -1), (124, 1), (125, 7), (126, -7)] {
            #expect(command(code, "", [.numericPad, .function], place) == .moveDay(days, extending: false))
            #expect(command(code, "", .shift, place) == .moveDay(days, extending: true))
        }
        #expect(command(36, "\r", [], place) == .chooseDay && command(49, " ", [], place) == .chooseDay)
        #expect(command(36, "\r", .command, place) == .copy)
        for focus in [PanelFocus.search, .list, .calendar] { #expect(command(2, "d", .command, .history(focus)) == .toggleCalendar) }
        #expect(command(2, "d", .command, .preview) == nil && command(2, "d", .command, .other) == nil)
    }

    @Test func commandShortcuts() {
        #expect(command(3, "f", .command, .history(.list)) == .focusSearch)
        #expect(command(35, "p", .command, .preview) == .togglePin)
        #expect(command(43, ",", .command, .other) == .openSettings)
        #expect(command(18, "1", .command, .history(.search)) == .primaryForShortcut(1))
        #expect(command(29, "0", .command, .history(.search)) == nil)
        #expect(command(9, "v", [.command, .shift], .history(.search)) == nil)
        #expect(command(53, "", [], .other) == .escape)
        #expect(command(48, "\t", .shift, .history(.list)) == .focusPrevious)
        #expect(command(48, "\t", [], .other) == nil)
    }
}
