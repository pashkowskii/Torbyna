#if DEBUG
import AppKit
import TorbynaCore

/// Right click on the icon in a Debug build. Switches between the states of the panel.
@MainActor
enum DebugMenu {
    /// The saved history and the test pasteboard, set by `AppController`.
    static var openSavedHistory: () async -> Void = {}
    static var copySample: (SampleKind) -> Void = { _ in }
    enum SampleKind { case text, image, file }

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
                    model.showRecording(recording)
                    model.accessDenied = denied
                    model.diskError = diskError
                    await model.replaceRepository(try? DatabaseClipRepository.temporary(items ?? SampleHistory.items()))
                    await then()
                }
            }
        }

        menu.add("Saved history") { controller.open { await openSavedHistory() } }
        menu.add("Copy a text to the test pasteboard") { copySample(.text) }
        menu.add("Copy an image to the test pasteboard") { copySample(.image) }
        menu.add("Copy a file to the test pasteboard") { copySample(.file) }
        menu.addItem(.separator())
        state("Regular history")
        state("First run", recording: .neverEnabled)
        state("Empty history", items: [])
        state("No matches") { await model.search("DealHistroy") }
        state("Paused for 15 minutes", recording: .paused(until: PauseOption.fifteenMinutes.end(from: Date())))
        state("Paused until resumed", recording: .paused(until: nil))
        state("Recording off", recording: .off)
        state("Access denied", denied: true)
        state("Disk error", diskError: true)
        menu.add("History did not open") {
            controller.open {
                model.showRecording(.on)
                await model.replaceRepository(nil)
            }
        }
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
