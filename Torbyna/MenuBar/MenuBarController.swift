import AppKit
import TorbynaCore

/// The menu bar icon: opens the panel, shows the pause state and the hint.
@MainActor
final class MenuBarController: NSObject {
    let model: PanelModel
    let panel: PanelController
    private let hint = CopyHintController()
    private let paster: PasteController
    private let shortcut = GlobalShortcut()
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
        shortcut.onPress = { [weak self] in
            self?.hint.hide()
            self?.panel.toggleInCenter()
        }
        observeModel()
        // The start of the app has more urgent work.
        panel.prepareSpare(after: .seconds(2))
    }

    func open(afterPreparing setUp: @escaping () async -> Void = {}) {
        guard let button = statusItem.button else { return }
        Task { await panel.show(from: button, afterPreparing: setUp) }
    }

    func showHint(_ text: PanelModel.CopyHint = .copied) {
        let l10n = model.l10n
        let appearance = model.settings.theme.appearance
        // Over a full-screen app the icon is not visible, so the hint is where the panel was.
        if let screen = panel.centerScreen { return hint.show(on: screen, text, l10n: l10n, appearance: appearance) }
        guard let button = statusItem.button else { return }
        hint.show(under: button, text, l10n: l10n, appearance: appearance)
    }

    /// The content is already on the pasteboard. If it cannot be pasted safely, the hint tells to press ⌘V.
    private func finishChoice(_ action: PrimaryAction) {
        let target = panel.pasteTarget
        panel.close(returningFocus: true)
        guard action == .paste, let target else { return showHint(model.hint) }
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
        let menu = StatusMenu.make(
            for: model,
            openSettings: { [weak self] in
                self?.open { self?.model.openSettings() }
            },
            quit: { NSApp.terminate(nil) }
        )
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
            updateIcon()
            if model.settings != .load() { model.settings.save() }
            panel.applyTheme()
            applyShortcut()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeModel() }
        }
    }

    /// While the settings wait for new keys, the old ones must reach them.
    private func applyShortcut() {
        let isOn = model.settings.opensByShortcut && !model.isRecordingShortcut
        guard !shortcut.set(isOn ? model.settings.shortcut : nil) else { return }
        // Not inside the observation that called this.
        Task { model.shortcutFailed() }
    }

    private func updateIcon() {
        let (name, label) = Self.icon(of: model)
        let image = NSImage(named: name)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.setAccessibilityLabel(label)
        statusItem.button?.toolTip = label
    }

    /// Two bars also if recording is on, but nothing gets into the history.
    static func icon(of model: PanelModel) -> (image: String, label: String) {
        let l10n = model.l10n
        guard model.recording == .on else { return ("MenuBarPaused", label(model.recording, l10n)) }
        if model.repository == nil { return ("MenuBarPaused", l10n("Torbyna, history not opened")) }
        if model.accessDenied { return ("MenuBarPaused", l10n("Torbyna, no clipboard access")) }
        return ("MenuBar", label(.on, l10n))
    }

    static func label(_ recording: RecordingState, _ l10n: L10n) -> String {
        switch recording {
        case .on: "Torbyna"
        case .paused: l10n("Torbyna, recording paused")
        case .off, .neverEnabled: l10n("Torbyna, recording off")
        }
    }
}
