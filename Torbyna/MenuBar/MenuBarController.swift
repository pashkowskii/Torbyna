import AppKit
import TorbynaCore

/// The menu bar icon: opens the panel, shows the pause state and the hint.
@MainActor
final class MenuBarController: NSObject {
    let model: PanelModel
    let panel: PanelController
    private let hint = CopyHintController()
    private let paster: PasteController
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    init(model: PanelModel, paster: PasteController) {
        self.model = model
        self.paster = paster
        panel = PanelController(model: model)
        super.init()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseUp])
        panel.onVisibilityChange = { [weak self] isVisible in
            // The button drops its highlight after a click, so turn it on one step later.
            DispatchQueue.main.async { self?.statusItem.button?.highlight(isVisible) }
        }
        model.onChoose = { [weak self] action in self?.finishChoice(action) }
        observeModel()
    }

    func open(afterPreparing setUp: @escaping () async -> Void = {}) {
        guard let button = statusItem.button else { return }
        Task { await panel.show(from: button, afterPreparing: setUp) }
    }

    func showHint() {
        guard let button = statusItem.button else { return }
        hint.show(under: button, l10n: model.l10n, appearance: model.settings.theme.appearance)
    }

    /// The content is already on the pasteboard. If it cannot be pasted safely, the hint tells to press ⌘V.
    private func finishChoice(_ action: PrimaryAction) {
        let target = panel.pasteTarget
        panel.close(returningFocus: true)
        guard action == .paste, let target else { return showHint() }
        Task {
            if await !paster.paste(into: target) { showHint() }
        }
    }

    @objc private func clicked() {
        guard let button = statusItem.button else { return }
        hint.hide()
        // The menu waits for the release: opened on the press, it would swallow the release,
        // and the button would lose the next click.
        guard let event = NSApp.currentEvent, event.type != .rightMouseUp else { return openMenu() }
        guard event.modifierFlags.contains(.control) else { return panel.toggle(from: button) }
        Task {
            // The button does not report the release of a Control-click.
            while NSEvent.pressedMouseButtons != 0 { try? await Task.sleep(for: .milliseconds(10)) }
            openMenu()
        }
    }

    /// The status item shows the menu itself, so the system places it below the menu bar without clipping the top.
    private func openMenu() {
        // Another app that becomes active closes the menu, so the focus returns only after it.
        let hidesPanel = panel.isShown
        panel.close(returningFocus: false)
        let menu = StatusMenu.make(for: model, openSettings: { [weak self] in
            self?.open { self?.model.openSettings() }
        }, quit: { NSApp.terminate(nil) })
        #if DEBUG
        menu.addItem(.separator())
        menu.add("Debug", submenu: DebugMenu.make(for: self))
        #endif
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
        if hidesPanel { panel.returnFocus() }
    }

    /// The icon, theme and language update even while the panel is closed.
    private func observeModel() {
        withObservationTracking {
            updateIcon(isPaused: model.recording.isPaused)
            if model.settings != .load() { model.settings.save() }
            panel.applyTheme()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeModel() }
        }
    }

    private func updateIcon(isPaused: Bool) {
        let label = isPaused
            ? model.l10n("Torbyna, recording paused")
            : "Torbyna"
        let image = NSImage(named: isPaused ? "MenuBarPaused" : "MenuBar")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.setAccessibilityLabel(label)
        statusItem.button?.toolTip = label
    }
}
