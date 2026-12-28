import AppKit
import TorbynaCore

/// `preview` is the whole column, `text` the cursor in its text, `picker` the search field of the type picker, `link` the address field,
/// `find` and `replace` the fields over the text, `elsewhere` the settings, an editor or a question.
enum PanelFocus: Hashable { case search, sections, calendar, list, preview, text, link, find, replace, picker, elsewhere }

enum PanelCommand: Equatable {
    case focusSearch, focusNext, focusPrevious
    case move(Int)
    case moveToEnd(Int)
    case openRowMenu
    case moveSection(Int)
    case openSectionMenu
    /// Chooses the neighbors too, or takes them off on the way back.
    case extendChoice(Int)
    /// Space outside a text: the sidebar or the menu of "Other…".
    case space, toggleSidebar
    case toggleCalendar
    case moveDay(Int, extending: Bool)
    case chooseDay
    /// The arrows and Enter in the type picker.
    case moveType(Int)
    case chooseType
    /// `primaryPlain` leaves the styles out, whatever the switch says.
    case primary, primaryPlain, copy
    case primaryForShortcut(Int)
    /// The harmless button of a message on the whole panel
    case confirmMessage
    case togglePin, openTags, edit, convert, delete, undoDeletion, undoReset
    /// Only with the cursor in a text that has the row of styles
    case style(TextCommand)
    case enterStyles
    case moveStyle(Int)
    case pressStyle, leaveStyles
    case openLink
    case moveLink(Int)
    case confirmLink
    case openFind
    case stepFind(Int)
    case confirmFind, switchFindField
    case pastePlain
    /// The editor takes the whole panel or goes back to the column.
    case toggleWholePanel
    /// A new line in the same paragraph
    case lineBreak
    /// The text of an image, the Markdown of a formatted text
    case copyOtherForm
    case closeImage
    /// A key that must not reach the search field under the enlarged image.
    case nothing
    case escape, hide, openSettings
    case moveSettings(Int)

    /// About the chosen item or a row of the list, so it waits until the list follows what was typed. Nothing else is held up.
    var needsSelection: Bool {
        switch self {
        case .move, .moveToEnd, .extendChoice, .openRowMenu, .primary, .primaryPlain, .copy, .primaryForShortcut, .togglePin, .openTags,
            .edit, .convert, .delete, .undoDeletion, .copyOtherForm, .toggleWholePanel:
            true
        default: false
        }
    }
}

/// What every key does. Applies only while the panel is open.
enum PanelKeyMap {
    enum Place: Equatable {
        /// The three columns.
        case history(
            PanelFocus,
            hasQuery: Bool,
            canUndoDeletion: Bool = false,
            canUndoReset: Bool = false,
            canStyle: Bool = false,
            isInRow: Bool = false
        )
        /// The field of a link is open. It takes all other keys.
        case link
        /// The cursor is in one of the fields of "Find and Replace".
        case find(isWholePanel: Bool)
        /// The type picker is open. Its field takes all other keys.
        case picker
        /// The image covers the whole panel.
        case image
        /// The same, enlarged from a text on the whole panel. Enter alone never pastes there.
        case imageOverText
        /// The text takes the whole panel. The columns are not visible, so their keys wait.
        case wholePanel(canUndoReset: Bool = false, isInRow: Bool = false)
        case settings
        /// The editor of a tag or a collection. Its name field takes Enter and all other keys.
        case editor
        /// Enter never confirms a deletion.
        case question
        /// A message instead of the history.
        case other
    }

    /// One less than fits, so that one row stays in sight.
    static let rowsOnPage = 7

    static func command(keyCode: UInt16, character: String, modifiers: NSEvent.ModifierFlags, place: Place) -> PanelCommand? {
        let modifiers = modifiers.intersection([.command, .shift, .option, .control])
        let isReturn = keyCode == 36 || keyCode == 76
        if modifiers == .command, character == "h" { return .hide }
        if case .history(.text, _, _, _, _, _) = place, let command = findCommand(character, modifiers) { return command }
        if case .history(.text, _, _, _, true, let isInRow) = place,
            let command = styleCommand(keyCode, character, isReturn: isReturn, isInRow: isInRow, modifiers)
        {
            return command
        }
        if case .wholePanel(_, let isInRow) = place,
            let command = styleCommand(keyCode, character, isReturn: isReturn, isInRow: isInRow, modifiers)
        {
            return command
        }
        if keyCode == 53, modifiers.isEmpty { return .escape }
        switch place {
        case .question: return isReturn ? .nothing : nil
        case .editor: return nil
        case .settings: return modifiers.isEmpty ? [125: .moveSettings(1), 126: .moveSettings(-1)][keyCode] : nil
        case .image: return imageCommand(keyCode, character, isReturn: isReturn, modifiers)
        case .imageOverText:
            return isReturn ? modifiers == .command ? .primary : .nothing : imageCommand(keyCode, character, isReturn: false, modifiers)
        case .wholePanel(let canUndoReset, _):
            return wholePanelCommand(character, isReturn: isReturn, canUndoReset: canUndoReset, modifiers)
        case .link: return linkCommand(keyCode, character, isReturn: isReturn, modifiers)
        case .find(let isWholePanel): return fieldCommand(keyCode, character, isReturn: isReturn, isWholePanel: isWholePanel, modifiers)
        case .history, .picker, .other: break
        }
        if modifiers == .command, character == "," { return .openSettings }
        guard place != .other else { return isReturn && modifiers.isEmpty ? .confirmMessage : nil }
        if modifiers == [.command, .control], character == "s" { return .toggleSidebar }
        if modifiers == [.command, .shift], character == "c", place != .picker { return .copyOtherForm }
        if modifiers == [.command, .control], character == "f", place != .picker { return .toggleWholePanel }
        if modifiers == .command, character == "f" { return .focusSearch }
        if modifiers == .command, character == "d" { return .toggleCalendar }
        guard case .history(let focus, let hasQuery, let canUndoDeletion, let canUndoReset, _, _) = place else {
            return pickerCommand(keyCode, isReturn: isReturn, modifiers)
        }

        // From the search field the keys of the list work too.
        let isInList = focus == .search || focus == .list
        if modifiers == .command {
            if isReturn || focus == .list && character == "c" { return .copy }
            if isInList, let offset = [125: 1, 126: -1][keyCode] { return .moveToEnd(offset) }
            // In a field with text it deletes the text.
            if keyCode == 51 { return focus == .list || focus == .preview || focus == .search && !hasQuery ? .delete : nil }
            if let number = Int(character), (1...9).contains(number) { return .primaryForShortcut(number) }
            return switch character {
            // "Changes reset" is about the text itself, so there it works too.
            case "z" where canUndoReset: .undoReset
            // In a text it takes back typing.
            case "z" where canUndoDeletion && focus != .text: .undoDeletion
            case "p": .togglePin
            case "e": .edit
            case "t": .openTags
            case "j": .convert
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
        if focus == .text, modifiers == [.command, .option, .shift], character == "v" { return .pastePlain }
        // Everything else belongs to the text.
        guard focus != .text else { return nil }
        if isReturn, modifiers == .shift, focus != .calendar { return .primaryPlain }
        if keyCode == 48 {
            if modifiers.isEmpty { return .focusNext }
            return modifiers == .shift ? .focusPrevious : nil
        }
        // In the preview these keys select a part of the text.
        if modifiers == .shift, isInList, let offset = [125: 1, 126: -1][keyCode] { return .extendChoice(offset) }
        // macOS opens the menu of the focused thing with it.
        if isReturn, modifiers == .control, isInList { return .openRowMenu }
        guard modifiers.isEmpty else { return nil }
        switch keyCode {
        case 116 where isInList: return .move(-rowsOnPage)
        case 121 where isInList: return .move(rowsOnPage)
        case 115 where isInList && (focus == .list || !hasQuery): return .moveToEnd(-1)
        case 119 where isInList && (focus == .list || !hasQuery): return .moveToEnd(1)
        case 125: return focus == .sections ? .moveSection(1) : .move(1)
        case 126: return focus == .sections ? .moveSection(-1) : .move(-1)
        case 124 where focus == .sections: return .openSectionMenu
        case 49 where focus != .search || !hasQuery: return .space
        default: return nil
        }
    }

    /// The digits go by the place of their key: with ⇧ and ⌥ it gives another sign.
    private static func styleCommand(
        _ keyCode: UInt16,
        _ character: String,
        isReturn: Bool,
        isInRow: Bool,
        _ modifiers: NSEvent.ModifierFlags
    ) -> PanelCommand? {
        if isInRow {
            if keyCode == 53 || keyCode == 48, modifiers.subtracting([.shift, .control]).isEmpty { return .leaveStyles }
            if modifiers.isEmpty {
                if let offset = [123: -1, 124: 1][keyCode] { return .moveStyle(offset) }
                return isReturn || keyCode == 49 || keyCode == 125 ? .pressStyle : .leaveStyles
            }
        } else if keyCode == 48, modifiers == .control {
            return .enterStyles
        }
        if modifiers == .command, character == "k" { return .openLink }
        let command: TextCommand? =
            switch modifiers {
            case .command: ["b": .mark(.bold), "i": .mark(.italic), "u": .mark(.underlined)][character]
            case [.command, .shift]:
                [29: .clear, 26: .list(.numbers), 28: .list(.dots), 25: .list(.tasks)][keyCode]
                    ?? ["x": .mark(.struck), "m": .mark(.code), "h": .highlight(StylePalette.highlight), "u": .done][character]
            case [.command, .option]: [29: .body, 18: .heading(1), 19: .heading(2), 20: .heading(3), 21: .quote, 23: .code][keyCode]
            case [.command, .control]: [126: .moveUp, 125: .moveDown][keyCode]
            default: nil
            }
        return command.map(PanelCommand.style)
    }

    /// Enter never pastes from here.
    private static func linkCommand(_ keyCode: UInt16, _ character: String, isReturn: Bool, _ modifiers: NSEvent.ModifierFlags)
        -> PanelCommand?
    {
        if modifiers == .command, character == "k" { return .escape }
        if isReturn { return modifiers.isEmpty ? .confirmLink : .nothing }
        guard modifiers.isEmpty || modifiers == .shift && keyCode == 48 else { return nil }
        return switch keyCode {
        case 125: .moveLink(1)
        case 126: .moveLink(-1)
        case 48: .moveLink(modifiers == .shift ? -1 : 1)
        default: nil
        }
    }

    /// While the cursor is in a text
    private static func findCommand(_ character: String, _ modifiers: NSEvent.ModifierFlags) -> PanelCommand? {
        switch (character, modifiers) {
        case ("f", [.command, .option]): .openFind
        case ("g", .command): .stepFind(1)
        case ("g", [.command, .shift]): .stepFind(-1)
        default: nil
        }
    }

    /// Enter never pastes from here.
    private static func fieldCommand(
        _ keyCode: UInt16,
        _ character: String,
        isReturn: Bool,
        isWholePanel: Bool,
        _ modifiers: NSEvent.ModifierFlags
    ) -> PanelCommand? {
        if let command = findCommand(character, modifiers) { return command }
        if isReturn { return modifiers.isEmpty ? .confirmFind : modifiers == .shift ? .stepFind(-1) : .nothing }
        if keyCode == 48, modifiers.isEmpty || modifiers == .shift { return .switchFindField }
        if character == "f", modifiers == .command { return isWholePanel ? .openFind : .focusSearch }
        return character == "f" && modifiers == [.command, .control] ? .toggleWholePanel : nil
    }

    private static func imageCommand(_ keyCode: UInt16, _ character: String, isReturn: Bool, _ modifiers: NSEvent.ModifierFlags)
        -> PanelCommand?
    {
        if isReturn, modifiers.isEmpty { return .primary }
        if isReturn, modifiers == .command { return .copy }
        if keyCode == 49, modifiers.isEmpty { return .closeImage }
        // Quitting belongs to the menu of the app.
        return modifiers == .command && character == "q" ? nil : .nothing
    }

    /// Enter belongs to the text here, so it takes ⌘ to paste. Whatever is about the hidden columns does nothing.
    private static func wholePanelCommand(_ character: String, isReturn: Bool, canUndoReset: Bool, _ modifiers: NSEvent.ModifierFlags)
        -> PanelCommand?
    {
        if isReturn {
            return switch modifiers {
            case .command: .primary
            case [.command, .shift]: .copy
            case .shift: .lineBreak
            default: nil
            }
        }
        if let command = findCommand(character, modifiers) { return command }
        switch modifiers {
        case .command:
            if let number = Int(character), (1...9).contains(number) { return .nothing }
            return switch character {
            case "z" where canUndoReset: .undoReset
            case "j": .convert
            case "f": .openFind
            case "d", "e", "t", "p", ",": .nothing
            default: nil
            }
        case [.command, .control]: return ["f": .toggleWholePanel, "s": .nothing][character]
        case [.command, .shift]: return character == "c" ? .copyOtherForm : nil
        case [.command, .option, .shift]: return character == "v" ? .pastePlain : nil
        default: return nil
        }
    }

    private static func pickerCommand(_ keyCode: UInt16, isReturn: Bool, _ modifiers: NSEvent.ModifierFlags) -> PanelCommand? {
        if keyCode == 48, modifiers == .shift { return .focusPrevious }
        guard modifiers.isEmpty else { return nil }
        if isReturn { return .chooseType }
        return switch keyCode {
        case 48: .focusNext
        case 125: .moveType(1)
        case 126: .moveType(-1)
        default: nil
        }
    }

    /// A letter, a digit or a sign that a field would take. Arrows and the like have letters of their own in the private area.
    static func isTyping(_ characters: String, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        guard modifiers.isDisjoint(with: [.command, .control]), let first = characters.unicodeScalars.first else { return false }
        return !CharacterSet.controlCharacters.contains(first) && !(0xF700...0xF8FF).contains(first.value)
    }

    /// In the list and the sidebar letters have no other meaning, so they go to the search field.
    static func startsSearch(_ characters: String, _ modifiers: NSEvent.ModifierFlags, place: Place) -> Bool {
        guard case .history(let focus, _, _, _, _, _) = place, [.list, .sections, .calendar].contains(focus) else { return false }
        return isTyping(characters, modifiers)
    }

    static func command(for event: NSEvent, place: Place) -> PanelCommand? {
        guard
            let command = command(
                keyCode: event.keyCode,
                character: latinCharacter(of: event),
                modifiers: event.modifierFlags,
                place: place
            )
        else { return nil }
        // A key that is still held after choosing a type would copy the item too.
        return event.isARepeat && [.primary, .primaryPlain, .copy, .confirmMessage, .chooseType, .chooseDay].contains(command)
            ? .nothing : command
    }

    /// Non-Latin layouts report their own letter for ⌘F. The key position decides in that case.
    private static func latinCharacter(of event: NSEvent) -> String {
        latinCharacter(event.characters(byApplyingModifiers: .command) ?? "", keyCode: event.keyCode)
    }

    static func latinCharacter(_ character: String, keyCode: UInt16) -> String {
        let character = character.lowercased()
        if character.count == 1, character.allSatisfy(\.isASCII) { return character }
        return switch keyCode {
        case 1: "s"
        case 2: "d"
        case 3: "f"
        case 4: "h"
        case 5: "g"
        case 6: "z"
        case 7: "x"
        case 8: "c"
        case 9: "v"
        case 11: "b"
        case 12: "q"
        case 14: "e"
        case 17: "t"
        case 32: "u"
        case 34: "i"
        case 35: "p"
        case 38: "j"
        case 40: "k"
        case 43: ","
        case 46: "m"
        default: character
        }
    }
}
