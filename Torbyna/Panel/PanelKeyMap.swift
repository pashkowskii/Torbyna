import AppKit
import TorbynaCore

/// `preview` is the whole column, `text` is the cursor in its text.
enum PanelFocus: Hashable { case search, sections, calendar, list, preview, text }

enum PanelCommand: Equatable {
    case focusSearch, focusNext, focusPrevious
    case move(Int), moveSection(Int), openSectionMenu
    /// Space outside a text: the sidebar or the menu of "Other…".
    case space, toggleSidebar
    case toggleCalendar, moveDay(Int, extending: Bool), chooseDay
    case primary, copy, primaryForShortcut(Int)
    case togglePin, edit, delete
    case escape, openSettings
}

/// What every key does. Applies only while the panel is open.
enum PanelKeyMap {
    enum Place: Equatable {
        /// The three columns.
        case history(PanelFocus, hasQuery: Bool)
        /// Settings, type picker, first run, access denied.
        case other
    }

    static func command(keyCode: UInt16, character: String, modifiers: NSEvent.ModifierFlags, place: Place) -> PanelCommand? {
        let modifiers = modifiers.intersection([.command, .shift, .option, .control])
        let isReturn = keyCode == 36 || keyCode == 76
        if keyCode == 53, modifiers.isEmpty { return .escape }
        if modifiers == .command, character == "," { return .openSettings }
        guard case .history(let focus, let hasQuery) = place else { return nil }

        if modifiers == [.command, .control], character == "s" { return .toggleSidebar }
        if modifiers == .command {
            if isReturn { return .copy }
            if keyCode == 51 { return focus == .list ? .delete : nil }
            if let number = Int(character), (1...9).contains(number) { return .primaryForShortcut(number) }
            return switch character {
            case "p": .togglePin
            case "e": .edit
            case "f": .focusSearch
            case "d": .toggleCalendar
            default: nil
            }
        }

        if focus == .calendar {
            if isReturn || keyCode == 49, modifiers.isEmpty { return .chooseDay }
            if modifiers.isEmpty || modifiers == .shift, let days = [123: -1, 124: 1, 125: 7, 126: -7][keyCode] {
                return .moveDay(days, extending: modifiers == .shift)
            }
        }
        if isReturn, modifiers.isEmpty { return .primary }
        // Everything else belongs to the text.
        guard focus != .text else { return nil }
        if keyCode == 48 {
            if modifiers.isEmpty { return .focusNext }
            return modifiers == .shift ? .focusPrevious : nil
        }
        guard modifiers.isEmpty else { return nil }
        switch keyCode {
        case 125: return focus == .sections ? .moveSection(1) : .move(1)
        case 126: return focus == .sections ? .moveSection(-1) : .move(-1)
        case 124 where focus == .sections: return .openSectionMenu
        case 49 where focus != .search || !hasQuery: return .space
        default: return nil
        }
    }

    static func command(for event: NSEvent, place: Place) -> PanelCommand? {
        command(keyCode: event.keyCode, character: latinCharacter(of: event), modifiers: event.modifierFlags, place: place)
    }

    /// Non-Latin layouts report their own letter for ⌘F. The key position decides in that case.
    private static func latinCharacter(of event: NSEvent) -> String {
        let character = event.characters(byApplyingModifiers: .command)?.lowercased() ?? ""
        if character.count == 1, character.allSatisfy(\.isASCII) { return character }
        return switch event.keyCode {
        case 1: "s"
        case 2: "d"
        case 3: "f"
        case 14: "e"
        case 35: "p"
        case 43: ","
        default: character
        }
    }
}
