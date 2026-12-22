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

    @Test func arrowsMoveSelectionWhileSearchIsFocused() {
        #expect(command(125, "", [.numericPad, .function], .history(.search)) == .move(1))
        #expect(command(126, "", [.numericPad, .function], .history(.search)) == .move(-1))
        #expect(command(123, "", [], .history(.search)) == nil)
        #expect(command(124, "", [], .history(.filters)) == .moveFilter(1))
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
