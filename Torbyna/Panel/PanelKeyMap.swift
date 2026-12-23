import AppKit
import TorbynaCore

enum PanelFocus: Hashable { case search, filters, calendar, list }

enum PanelCommand: Equatable {
    case focusSearch, focusNext, focusPrevious
    case move(Int), moveFilter(Int), activateFilter
    case toggleCalendar, moveDay(Int, extending: Bool), chooseDay
    case primary, copy, primaryForShortcut(Int)
    case togglePin, preview, delete
    case escape, openSettings
}

/// What every key does. Applies only while the panel is open.
enum PanelKeyMap {
    enum Place: Equatable {
        /// The list with search and filters.
        case history(PanelFocus)
        case preview
        /// Settings, type picker, first run, access denied.
        case other
    }

    static func command(keyCode: UInt16, character: String, modifiers: NSEvent.ModifierFlags, place: Place) -> PanelCommand? {
        let modifiers = modifiers.intersection([.command, .shift, .option, .control])
        let isReturn = keyCode == 36 || keyCode == 76
        if keyCode == 53, modifiers.isEmpty { return .escape }

        if modifiers == .command {
            if character == "," { return .openSettings }
            guard place != .other else { return nil }
            if isReturn { return .copy }
            if character == "p" { return .togglePin }
            guard case .history(let focus) = place else { return nil }
            if character == "f" { return .focusSearch }
            if character == "d" { return .toggleCalendar }
            if keyCode == 51 { return focus == .list ? .delete : nil }
            if let number = Int(character), (1...9).contains(number) { return .primaryForShortcut(number) }
            return nil
        }

        if place == .history(.calendar) {
            if isReturn || keyCode == 49, modifiers.isEmpty { return .chooseDay }
            if modifiers.isEmpty || modifiers == .shift, let days = [123: -1, 124: 1, 125: 7, 126: -7][keyCode] {
                return .moveDay(days, extending: modifiers == .shift)
            }
        }
        if isReturn, modifiers.isEmpty, place != .other { return .primary }
        guard case .history(let focus) = place else { return nil }
        if keyCode == 48 {
            if modifiers.isEmpty { return .focusNext }
            return modifiers == .shift ? .focusPrevious : nil
        }
        guard modifiers.isEmpty else { return nil }
        switch keyCode {
        case 125: return .move(1)
        case 126: return .move(-1)
        case 123 where focus == .filters: return .moveFilter(-1)
        case 124 where focus == .filters: return .moveFilter(1)
        case 49 where focus == .filters: return .activateFilter
        case 49 where focus == .list: return .preview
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
        case 2: "d"
        case 3: "f"
        case 35: "p"
        case 43: ","
        default: character
        }
    }
}
