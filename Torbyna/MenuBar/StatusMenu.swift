import AppKit
import TorbynaCore

/// The menu of the menu bar icon: a right click or a Control-click.
@MainActor
enum StatusMenu {
    static func make(for model: PanelModel, openSettings: @escaping @MainActor () -> Void, quit: @escaping @MainActor () -> Void)
        -> ActionMenu
    {
        let menu = ActionMenu()
        let l10n = model.l10n
        switch model.recording {
        case .on: menu.add(l10n("Pause Recording"), submenu: pauseMenu(for: model))
        case .paused: menu.add(l10n("Resume Recording")) { model.resume() }
        // There is nothing to pause yet.
        case .off, .neverEnabled: menu.add(l10n("Turn On History")) { model.setRecording(.on) }
        }
        menu.add(l10n("Settings…"), key: ",", modifiers: .command, action: openSettings)
        menu.addItem(.separator())
        menu.add(l10n("Quit Torbyna"), key: "q", modifiers: .command, action: quit)
        return menu
    }

    /// The same periods are behind the pause button of the sidebar.
    static func pauseMenu(for model: PanelModel) -> ActionMenu {
        ActionMenu()
            .add(model.l10n("For 15 Minutes")) { model.pause(.fifteenMinutes) }
            .add(model.l10n("For 1 Hour")) { model.pause(.oneHour) }
            .add(model.l10n("Until Resumed")) { model.pause(.untilResumed) }
    }
}
