import AppKit
import Carbon.HIToolbox

/// The keys that open the panel from any app. The place of the key is saved, not its letter, so it is the same in every layout.
struct Shortcut: Equatable {
    var keyCode: UInt16
    var modifiers: NSEvent.ModifierFlags

    static let initial = Shortcut(keyCode: UInt16(kVK_ANSI_V), modifiers: [.control, .command])

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .shift, .option, .control])
    }

    enum Problem: Equatable {
        case needsModifiers
        /// Another function of macOS uses it, or macOS did not give it.
        case taken(Shortcut)
        /// It already does something in the panel itself.
        case usedInPanel(Shortcut)
    }

    /// - Parameter isTaken: whether macOS itself uses the shortcut.
    @MainActor func problem(isTaken: (Shortcut) -> Bool = SystemShortcuts.contains) -> Problem? {
        let isFunctionKey = Self.functionKeys[Int(keyCode)] != nil
        // One modifier and a letter is an ordinary command of an app, ⌘V too. Space is free in most of them.
        let count = [NSEvent.ModifierFlags.command, .shift, .option, .control].count { modifiers.contains($0) }
        let isEnough =
            count > 1 && !modifiers.isDisjoint(with: [.command, .control])
            || keyCode == kVK_Space && !modifiers.isDisjoint(with: [.command, .control, .option])
        guard isFunctionKey || isEnough else { return .needsModifiers }
        if isTaken(self) { return .taken(self) }
        let character = Self.letter(keyCode).lowercased()
        let places: [PanelKeyMap.Place] = [
            .history(.search, hasQuery: false), .history(.calendar, hasQuery: false), .history(.text, hasQuery: false, canStyle: true)
        ]
        if places.contains(where: { PanelKeyMap.command(keyCode: keyCode, character: character, modifiers: modifiers, place: $0) != nil }) {
            return .usedInPanel(self)
        }
        return nil
    }

    // MARK: Text

    /// In the order of macOS: ⌃⌥⇧⌘ and the key.
    func title(_ l10n: L10n) -> String {
        let signs: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let key =
            keyCode == kVK_Space
            ? l10n("Space") : Self.functionKeys[Int(keyCode)] ?? Self.signs[Int(keyCode)] ?? Self.letter(keyCode).uppercased()
        return signs.filter { modifiers.contains($0.0) }.map(\.1).joined() + key
    }

    /// The letter in the Latin layout, because the others have no signs for shortcuts.
    private static func letter(_ keyCode: UInt16) -> String {
        guard let layout = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return "" }
        return KeyboardLayout.character(keyCode, in: layout)
    }

    private static let signs = [
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌅", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟"
    ]
    private static let functionKeys = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9",
        kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20"
    ]

    // MARK: Carbon

    var carbonModifiers: Int {
        [(.command, cmdKey), (.shift, shiftKey), (.option, optionKey), (.control, controlKey)]
            .reduce(0) { (sum, pair: (NSEvent.ModifierFlags, Int)) in modifiers.contains(pair.0) ? sum | pair.1 : sum }
    }

    // MARK: Saving

    private static let codeKey = "openShortcutKey", modifiersKey = "openShortcutModifiers"

    static func load(from defaults: UserDefaults = .app) -> Shortcut {
        guard let code = (defaults.object(forKey: codeKey) as? Int).flatMap(UInt16.init(exactly:)),
            let modifiers = (defaults.object(forKey: modifiersKey) as? Int).flatMap(UInt.init(exactly:))
        else { return .initial }
        return Shortcut(keyCode: code, modifiers: .init(rawValue: modifiers))
    }

    func save(to defaults: UserDefaults = .app) {
        defaults.set(Int(keyCode), forKey: Self.codeKey)
        defaults.set(Int(modifiers.rawValue), forKey: Self.modifiersKey)
    }
}

/// The shortcuts from System Settings. macOS lets an app register them too, so the app has to check them itself.
enum SystemShortcuts {
    /// The key fn, which macOS adds to the keys F1–F20 and the arrows.
    private static let function = 1 << 17

    static func contains(_ shortcut: Shortcut) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains { key in
            guard key[kHISymbolicHotKeyEnabled] as? Bool == true, key[kHISymbolicHotKeyCode] as? Int == Int(shortcut.keyCode),
                let modifiers = key[kHISymbolicHotKeyModifiers] as? Int
            else { return false }
            // The letters with fn are other shortcuts.
            return (shortcut.keyCode < 96 ? modifiers : modifiers & ~function) == shortcut.carbonModifiers
        }
    }
}
