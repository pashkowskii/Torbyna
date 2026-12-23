import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?

    static func main() {
        // The short process that finds the colors of code. It has no interface and does not touch the history.
        if CommandLine.arguments.contains(SyntaxHighlighter.argument) { SyntaxHighlighter.answerAndExit() }
        // The one that reads the formats of a copied text.
        if CommandLine.arguments.contains(FormatReader.argument) { FormatReader.answerAndExit() }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        #if DEBUG
        if TestRun.isInDock { app.setActivationPolicy(.regular) }
        #endif
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.editMenu()
        // Tests build their own parts and must not touch the saved history.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        #if DEBUG
        let controller = AppController(pasteboard: TestRun.pasteboard)
        #else
        let controller = AppController(pasteboard: .general)
        #endif
        self.controller = controller
        Task { await controller.start() }
    }

    func applicationWillTerminate(_ notification: Notification) { controller?.prepareToQuit() }

    /// The menu is never visible, but without it ⌘A, ⌘C, ⌘V and ⌘Z do not work in the search field and the preview.
    private static func editMenu() -> NSMenu {
        let edit = NSMenu()
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem()
        item.submenu = edit
        let menu = NSMenu()
        menu.addItem(item)
        return menu
    }
}
