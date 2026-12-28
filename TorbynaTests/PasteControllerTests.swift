import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Testing

@testable import Torbyna

/// No test presses real keys: `pressPaste` is always replaced.
@MainActor
final class PasteControllerTests {
    nonisolated(unsafe) private let pasteboard = NSPasteboard.withUniqueName()
    private let app: pid_t = 900_001
    private let otherApp: pid_t = 900_002
    // Elements of made-up processes only stand for two different windows.
    private let window = AXUIElementCreateApplication(900_001)
    private let otherWindow = AXUIElementCreateApplication(900_002)

    private var isAllowed = true
    private var active: pid_t? = 900_001
    private var current: AXUIElement?
    private var modifiers = false
    private var ownsKeyboard = false
    private var presses = 0
    private var onCheck: () -> Void = {}

    init() { current = window }
    deinit { pasteboard.releaseGlobally() }

    private func makeController(timeout: Duration = .milliseconds(150)) -> PasteController {
        let system = PasteController.System(
            isAllowed: {
                self.onCheck()
                return self.isAllowed
            },
            activeApp: { self.active },
            focusedWindow: { _ in self.current },
            ownsKeyboard: { self.ownsKeyboard },
            holdsOtherModifiers: { self.modifiers },
            pressPaste: {
                self.presses += 1
                return true
            }
        )
        pasteboard.clearContents()
        pasteboard.setString("made-up", forType: .string)
        let controller = PasteController(pasteboard: pasteboard, system: system, timeout: timeout)
        controller.rememberContent()
        return controller
    }

    private func paste(_ controller: PasteController? = nil, window: AXUIElement?) async -> Bool {
        await (controller ?? makeController()).paste(into: PasteTarget(pid: app, window: window))
    }

    @Test func pastesOnceIntoSameWindow() async {
        #expect(await paste(window: window))
        #expect(presses == 1)
        #expect(pasteboard.string(forType: .string) == "made-up")
    }

    /// The panel in the middle of the screen leaves the other app active, but keeps the keyboard until it is gone.
    @Test func waitsUntilPanelGivesKeyboardBack() async {
        ownsKeyboard = true
        #expect(await !paste(window: window))
        #expect(presses == 0)
        var checks = 0
        onCheck = {
            checks += 1
            if checks == 3 { self.ownsKeyboard = false }
        }
        #expect(await paste(makeController(timeout: .seconds(30)), window: window))
        #expect(presses == 1)
    }

    @Test func waitsForFocusToReturn() async {
        active = ProcessInfo.processInfo.processIdentifier
        var checks = 0
        onCheck = {
            checks += 1
            if checks == 3 { self.active = self.app }
        }
        // A long limit: other tests share the main thread.
        #expect(await paste(makeController(timeout: .seconds(30)), window: window))
        #expect(presses == 1)
    }

    @Test func doesNotPasteWithoutPermission() async {
        isAllowed = false
        #expect(await !paste(window: window))
        #expect(presses == 0)
    }

    @Test func doesNotPasteIntoAnotherAppOrWindow() async {
        active = otherApp
        #expect(await !paste(window: window))
        active = app
        current = otherWindow
        #expect(await !paste(window: window))
        // The window was closed.
        current = nil
        #expect(await !paste(window: window))
        // The window was not known before opening the panel.
        current = window
        #expect(await !paste(window: nil))
        // The app quit, or focus never came back.
        active = nil
        #expect(await !paste(window: window))
        active = ProcessInfo.processInfo.processIdentifier
        #expect(await !paste(window: window))
        #expect(presses == 0)
    }

    @Test func doesNotPasteWithOtherModifiersHeld() async {
        modifiers = true
        #expect(await !paste(window: window))
        #expect(presses == 0)
    }

    @Test func doesNotPasteAnotherCopy() async {
        let controller = makeController()
        pasteboard.clearContents()
        pasteboard.setString("another", forType: .string)
        #expect(await !paste(controller, window: window))
        // Nothing was chosen at all.
        let unused = PasteController(
            pasteboard: pasteboard,
            system: .init(
                isAllowed: { true },
                pressPaste: {
                    self.presses += 1
                    return true
                }
            )
        )
        #expect(await !paste(unused, window: window))
        #expect(presses == 0)
    }

    @Test func pasteKeyFallsBackToStandard() {
        #expect(PasteController.keyCodeForPaste(in: nil) == CGKeyCode(kVK_ANSI_V))
        #expect(PasteController.keyCodeForPaste() < 50)
    }

    @Test func terminalsOnlyGetCopy() {
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "net.kovidgoyal.kitty"] {
            #expect(PanelController.terminalBundleIDs.contains(id))
        }
        for id in ["com.microsoft.VSCode", "com.jetbrains.goland"] { #expect(!PanelController.terminalBundleIDs.contains(id)) }
    }
}
