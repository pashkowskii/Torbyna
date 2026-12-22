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
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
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
        #if DEBUG
        if NSApp.currentEvent?.type == .rightMouseDown {
            panel.close(returningFocus: false)
            openDebugMenu()
            return
        }
        #endif
        panel.toggle(from: button)
    }

    #if DEBUG
    /// The status item shows the menu itself, so the system places it below the menu bar without clipping the top.
    func openDebugMenu() {
        statusItem.menu = DebugMenu.make(for: self)
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }
    #endif

    /// The icon, theme and language update even while the panel is closed.
    private func observeModel() {
        withObservationTracking {
            updateIcon(isPaused: model.recording.isPaused)
            _ = model.settings.theme
            if model.settings.language != .load() { model.settings.language.save() }
            if model.settings.limits != .load() { model.settings.limits.save() }
            if model.settings.autoPaste != PanelSettings.loadAutoPaste() { model.settings.saveAutoPaste() }
            if model.settings.excludedApps != .load() { model.settings.excludedApps.save() }
            panel.applyTheme()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeModel() }
        }
    }

    private func updateIcon(isPaused: Bool) {
        let label = isPaused
            ? model.l10n("Torbyna, recording paused")
            : "Torbyna"
        let image = NSImage(systemSymbolName: isPaused ? "pause.circle" : "list.clipboard", accessibilityDescription: label)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.setAccessibilityLabel(label)
        statusItem.button?.toolTip = label
    }
}
