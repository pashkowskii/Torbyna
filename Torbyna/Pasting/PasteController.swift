import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Where the user was before the panel opened.
struct PasteTarget {
    let pid: pid_t
    /// `nil` if the app does not tell its window, for example without the permission. Then nothing is pasted.
    let window: AXUIElement?

    @MainActor static func focusedWindow(of pid: pid_t) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        // An app that hangs must not delay the panel.
        AXUIElementSetMessagingTimeout(app, 0.2)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    /// The title of the window, usually with the name of the open file. `nil` without the permission.
    @MainActor static func windowTitle(of pid: pid_t) -> String? {
        guard let window = focusedWindow(of: pid) else { return nil }
        AXUIElementSetMessagingTimeout(window, 0.2)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}

/// Presses ⌘V in the previous window, and only there. Never presses Enter.
@MainActor
final class PasteController {
    /// What the controller sees and does. Tests replace it, so they never press real keys.
    struct System {
        var isAllowed: @MainActor () -> Bool = PastePermission.isGranted
        var activeApp: @MainActor () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        var focusedWindow: @MainActor (pid_t) -> AXUIElement? = PasteTarget.focusedWindow
        var holdsOtherModifiers: @MainActor () -> Bool = {
            !CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: [.maskShift, .maskAlternate, .maskControl])
        }
        var pressPaste: @MainActor () -> Bool = PasteController.pressCommandV
    }

    private let pasteboard: NSPasteboard
    private let system: System
    private let timeout: Duration
    private var contentCount: Int?

    init(pasteboard: NSPasteboard, system: System = System(), timeout: Duration = .seconds(1)) {
        self.pasteboard = pasteboard
        self.system = system
        self.timeout = timeout
    }

    /// Call it right after writing the chosen item.
    func rememberContent() { contentCount = pasteboard.changeCount }

    /// Waits until focus is back. `false` means that nothing was pressed.
    func paste(into target: PasteTarget) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        repeat {
            // Another copy has replaced the chosen item.
            guard system.isAllowed(), pasteboard.changeCount == contentCount else { return false }
            let active = system.activeApp()
            if active == target.pid {
                if isSameWindow(target), !system.holdsOtherModifiers() { return system.pressPaste() }
            } else if let active, active != ProcessInfo.processInfo.processIdentifier {
                // The user has already gone to a third app.
                return false
            }
            try? await Task.sleep(for: .milliseconds(20))
        } while clock.now < deadline
        return false
    }

    private func isSameWindow(_ target: PasteTarget) -> Bool {
        guard let window = target.window, let current = system.focusedWindow(target.pid) else { return false }
        return CFEqual(current, window)
    }

    // MARK: Keys

    private static func pressCommandV() -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = keyCodeForPaste()
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = .maskCommand
            event.post(tap: .cgSessionEventTap)
        }
        return true
    }

    /// The key that gives "v" together with ⌘. It differs in layouts such as Dvorak.
    static func keyCodeForPaste(in layout: TISInputSource? = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()) -> CGKeyCode {
        let standard = CGKeyCode(kVK_ANSI_V)
        guard let layout, let pointer = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData) else { return standard }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        func character(_ key: UInt16) -> String {
            data.withUnsafeBytes { bytes in
                guard let keyboard = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return "" }
                var deadKeys: UInt32 = 0, length = 0
                var buffer = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    keyboard, key, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8) & 0xFF, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, buffer.count, &length, &buffer
                )
                return status == noErr ? String(utf16CodeUnits: buffer, count: length) : ""
            }
        }
        if character(standard) == "v" { return standard }
        return (0..<UInt16(50)).first { character($0) == "v" } ?? standard
    }
}
