import AppKit
import TorbynaCore

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.editMenu()
        // Made-up items in memory. The pasteboard is not read.
        let repository = InMemoryClipRepository(SampleHistory.items())
        let model = PanelModel(repository: repository)
        model.settings.language = .load()
        menuBar = MenuBarController(model: model)
    }

    /// The menu is never visible, but without it ⌘A and ⌘Z do not work in the search field.
    /// ⌘C, ⌘X and ⌘V will come together with access to the system pasteboard.
    private static func editMenu() -> NSMenu {
        let edit = NSMenu()
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem()
        item.submenu = edit
        let menu = NSMenu()
        menu.addItem(item)
        return menu
    }
}
