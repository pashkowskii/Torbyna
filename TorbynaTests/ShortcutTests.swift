import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

@MainActor
struct ShortcutTests {
    private func shortcut(_ code: Int, _ modifiers: NSEvent.ModifierFlags) -> Shortcut {
        Shortcut(keyCode: UInt16(code), modifiers: modifiers)
    }
    private func problem(_ code: Int, _ modifiers: NSEvent.ModifierFlags) -> Shortcut.Problem? {
        shortcut(code, modifiers).problem { _ in false }
    }

    @Test func titlesFollowMacOS() {
        let english = L10n(.english)
        #expect(Shortcut.initial.title(english) == "⌃⌘V")
        #expect(shortcut(kVK_Space, [.command, .shift, .option, .control]).title(english) == "⌃⌥⇧⌘Space")
        #expect(shortcut(kVK_Space, .option).title(L10n(.ukrainian)) == "⌥Пробіл")
        #expect(shortcut(kVK_F5, []).title(english) == "F5" && shortcut(kVK_LeftArrow, [.control, .command]).title(english) == "⌃⌘←")
        // Caps Lock and fn are not part of a shortcut.
        #expect(shortcut(kVK_ANSI_V, [.control, .command, .capsLock, .function]) == .initial)
    }

    @Test func ordinaryCommandsAreNotTaken() {
        #expect(Shortcut.initial.problem { _ in false } == nil)
        #expect(problem(kVK_ANSI_V, .command) == .needsModifiers)
        #expect(problem(kVK_ANSI_V, []) == .needsModifiers && problem(kVK_ANSI_V, .shift) == .needsModifiers)
        // These type a character.
        #expect(problem(kVK_ANSI_V, .option) == .needsModifiers && problem(kVK_ANSI_V, [.option, .shift]) == .needsModifiers)
        #expect(problem(kVK_Tab, .command) == .needsModifiers && problem(kVK_Space, .shift) == .needsModifiers)
        #expect(problem(kVK_Space, .option) == nil && problem(kVK_F5, []) == nil && problem(kVK_ANSI_B, [.option, .command]) == nil)
        // The sidebar and the text of an image.
        #expect(problem(kVK_ANSI_S, [.control, .command]) == .usedInPanel(shortcut(kVK_ANSI_S, [.control, .command])))
        #expect(problem(kVK_ANSI_C, [.shift, .command]) == .usedInPanel(shortcut(kVK_ANSI_C, [.shift, .command])))
        #expect(shortcut(kVK_Space, .command).problem { _ in true } == .taken(shortcut(kVK_Space, .command)))
    }

    @Test func settingIsSaved() throws {
        let name = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(PanelSettings.load(from: defaults).opensByShortcut && PanelSettings.load(from: defaults).shortcut == .initial)
        let settings = PanelSettings(opensByShortcut: false, shortcut: shortcut(kVK_ANSI_B, [.option, .command]))
        settings.save(to: defaults)
        #expect(PanelSettings.load(from: defaults) == settings)
        // A damaged value is not a crash.
        defaults.set(-5, forKey: "openShortcutKey")
        #expect(PanelSettings.load(from: defaults).shortcut == .initial)
    }

    @Test func recordingKeepsOldShortcutUntilNewOneFits() {
        let model = PanelModel(repository: nil, recording: .on)
        let space = shortcut(kVK_Space, .command)
        let new = shortcut(kVK_ANSI_B, [.option, .command])
        model.isShortcutTaken = { $0 == space }
        // Keys count only while the settings wait for them.
        model.recordShortcut(new)
        #expect(model.settings.shortcut == .initial)
        model.startRecordingShortcut()
        model.recordShortcut(space)
        #expect(!model.isRecordingShortcut && model.shortcutProblem == .taken(space) && model.settings.shortcut == .initial)
        model.startRecordingShortcut()
        #expect(model.shortcutProblem == nil)
        model.recordShortcut(shortcut(kVK_Escape, []))
        #expect(!model.isRecordingShortcut && model.shortcutProblem == nil && model.settings.shortcut == .initial)
        model.startRecordingShortcut()
        model.recordShortcut(new)
        #expect(model.settings.shortcut == new && model.shortcutProblem == nil)
        // Leaving the page ends the waiting.
        model.startRecordingShortcut()
        model.showSettings(.history)
        #expect(!model.isRecordingShortcut)
    }

    @Test func refusedShortcutIsExplained() {
        let model = PanelModel(repository: nil, recording: .on)
        model.isShortcutTaken = { _ in false }
        model.shortcutFailed()
        #expect(model.shortcutProblem == .taken(.initial))
        model.openSettings()
        #expect(model.shortcutProblem == .taken(.initial))
        model.setOpensByShortcut(false)
        #expect(model.shortcutProblem == nil && !model.settings.opensByShortcut)
    }

    /// Sends the message of macOS to this process only. No keys are pressed.
    @Test func pressReachesTheApp() throws {
        // Nobody uses all four modifiers with F19.
        let keys = shortcut(kVK_F19, [.command, .shift, .option, .control])
        let global = GlobalShortcut()
        var presses = 0
        global.onPress = { presses += 1 }
        #expect(global.set(keys) && global.shortcut == keys)
        #expect(global.set(keys))
        func send(_ signature: OSType) throws -> OSStatus {
            var event: EventRef?
            #expect(
                CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event)
                    == noErr
            )
            let made = try #require(event)
            var id = EventHotKeyID(signature: signature, id: 1)
            SetEventParameter(
                made,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                MemoryLayout<EventHotKeyID>.size,
                &id
            )
            return SendEventToEventTarget(made, GetApplicationEventTarget())
        }
        #expect(try send(GlobalShortcut.signature) == noErr)
        #expect(presses == 1)
        _ = try send(0x5445_5354)
        #expect(presses == 1)
        #expect(global.set(nil) && global.shortcut == nil)
    }

    @Test func systemShortcutsAreFound() {
        // F19 with all modifiers is free everywhere, and the check does not fail.
        #expect(!SystemShortcuts.contains(shortcut(kVK_F19, [.command, .shift, .option, .control])))
    }
}

@MainActor
struct CenterPanelTests {
    @Test func screenOfTheWindowIsChosen() {
        let screens = [CGRect(x: 0, y: 0, width: 2056, height: 1329), CGRect(x: 2056, y: -300, width: 3840, height: 2160)]
        #expect(ActiveScreen.index(of: CGRect(x: 100, y: 100, width: 800, height: 600), in: screens) == 0)
        // Most of the window is on the second screen.
        #expect(ActiveScreen.index(of: CGRect(x: 1900, y: 100, width: 800, height: 600), in: screens) == 1)
        #expect(ActiveScreen.index(of: CGRect(x: -5000, y: 0, width: 10, height: 10), in: screens) == nil)
        #expect(ActiveScreen.flipped(CGRect(x: 5, y: 0, width: 10, height: 20), height: 100) == CGRect(x: 5, y: 80, width: 10, height: 20))
    }

    @Test func panelIsInTheMiddle() {
        let frame = CenterPanel.frame(NSSize(width: 880, height: 560), in: NSRect(x: 2056, y: -300, width: 3840, height: 2160))
        #expect(frame == NSRect(x: 3536, y: 500, width: 880, height: 560))
    }

    /// The window must take keys without making the app active.
    @Test func windowTakesKeysWithoutActivation() throws {
        let screen = try #require(NSScreen.screens.first)
        let panel = CenterPanel(size: NSSize(width: 800, height: 500), content: Color.clear)
        panel.place(NSSize(width: 880, height: 560), on: screen)
        #expect(panel.canBecomeKey && !panel.canBecomeMain && panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary) && panel.frame.size == NSSize(width: 880, height: 560))
        panel.close()
    }
}
