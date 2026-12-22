#if DEBUG
import AppKit
import TorbynaCore

/// Right click on the icon in a Debug build. Switches between the states of the panel.
@MainActor
enum DebugMenu {
    static func make(for controller: MenuBarController) -> ActionMenu {
        let model = controller.model
        let menu = ActionMenu()

        func state(
            _ title: String,
            items: [ClipItem]? = nil,
            recording: RecordingState = .on,
            denied: Bool = false,
            diskError: Bool = false,
            then: @escaping () async -> Void = {}
        ) {
            menu.add(title) {
                controller.open {
                    model.setRecording(recording)
                    model.accessDenied = denied
                    model.diskError = diskError
                    await model.replaceRepository(InMemoryClipRepository(items ?? SampleHistory.items()))
                    await then()
                }
            }
        }

        state("Regular history")
        state("First run", recording: .neverEnabled)
        state("Empty history", items: [])
        state("No matches") { await model.search("DealHistroy") }
        state("Paused for 15 minutes", recording: .paused(until: PauseOption.fifteenMinutes.end(from: Date())))
        state("Paused until resumed", recording: .paused(until: nil))
        state("Recording off", recording: .off)
        state("Access denied", denied: true)
        state("Disk error", diskError: true)
        state("Long lines and many items", items: SampleHistory.stressItems())
        menu.add("Hint under the icon") { controller.showHint() }
        menu.addItem(.separator())
        menu.add("Automatic paste on", isOn: model.settings.autoPaste) { model.settings.autoPaste.toggle() }
        menu.add("Target is Terminal", isOn: controller.panel.forcesTerminalTarget) { controller.panel.forcesTerminalTarget.toggle() }
        menu.addItem(.separator())
        menu.add("Quit Torbyna") { NSApp.terminate(nil) }
        return menu
    }
}
#endif
