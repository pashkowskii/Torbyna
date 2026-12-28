import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?
    // periphery:ignore - the signal is watched as long as its source lives
    private var termination: (any DispatchSourceSignal)?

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
        NSApp.mainMenu = Self.mainMenu()
        // Tests build their own parts and must not touch the saved history.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        #if DEBUG
            let controller = AppController(pasteboard: TestRun.pasteboard)
        #else
            let controller = AppController(pasteboard: .general)
        #endif
        self.controller = controller
        termination = Self.onTermination { NSApp.terminate(nil) }
        Task { await controller.start() }
    }

    func applicationWillTerminate(_ notification: Notification) { controller?.prepareToQuit() }

    /// `install.sh` and `kill` stop the app with SIGTERM. Without this it would end at once and lose what `prepareToQuit` writes.
    static func onTermination(_ quit: @escaping @MainActor () -> Void) -> any DispatchSourceSignal {
        // An empty handler, not SIG_IGN: a started process may inherit an ignored signal, and the short ones are stopped with this one.
        signal(SIGTERM) { _ in }
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated(quit) }
        source.resume()
        return source
    }

    /// The menu is never visible, but without it ⌘Q does not work in the panel, and ⌘A, ⌘C, ⌘V and ⌘Z in the search field and the preview.
    static func mainMenu() -> NSMenu {
        let app = NSMenu()
        let edit = NSMenu()
        let menu = NSMenu()
        app.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for submenu in [app, edit] { menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = submenu }
        return menu
    }
}
