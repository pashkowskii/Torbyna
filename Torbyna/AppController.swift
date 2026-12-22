import AppKit
import TorbynaCore

/// Connects the saved history, the pasteboard monitor and the panel.
@MainActor
final class AppController {
    /// For now the app watches only its own test pasteboard, never `NSPasteboard.general`.
    static let testPasteboard = NSPasteboard(name: .init("dev.pavlo.Torbyna.test"))

    let model: PanelModel
    let monitor: ClipboardMonitor
    private let history: HistoryStore
    private let recordingStore: RecordingStore
    private let folder: URL
    private var menuBar: MenuBarController?

    init(folder: URL = HistoryStore.defaultFolder, defaults: UserDefaults = .standard, pasteboard: NSPasteboard = testPasteboard) {
        self.folder = folder
        recordingStore = RecordingStore(defaults)
        let model = PanelModel(repository: nil, recording: recordingStore.load())
        model.settings.language = .load(from: defaults)
        model.settings.limits = .load(from: defaults)
        model.settings.excludedApps = .load(from: defaults)
        self.model = model
        let history = HistoryStore(folder: folder, limits: { model.settings.limits })
        self.history = history
        monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            isRecording: { model.recording == .on },
            isExcluded: { model.settings.excludedApps.ids.contains($0) }
        ) { capture in
            Task {
                if await !history.save(capture) { model.diskError = true }
                await model.historyChanged()
            }
        }
        model.onRetry = { [weak self] in await self?.retry() }
        model.onRecordingChange = { [recordingStore, monitor] state in
            recordingStore.save(state)
            monitor.skipCurrent()
        }
        // Starts the timer of a temporary pause that continues after a restart.
        model.setRecording(model.recording)
    }

    func start(showsMenuBar: Bool = true) async {
        let isNew = !FileManager.default.fileExists(atPath: folder.path)
        await openHistory()
        #if DEBUG
        if isNew, showsMenuBar, let repository = history.repository {
            await DebugData.fill(repository, folder: folder)
            await model.historyChanged()
        }
        DebugMenu.openSavedHistory = { [weak self] in await self?.showSavedHistory() }
        DebugMenu.copySample = { [weak self] in self?.copySample($0) }
        #endif
        if showsMenuBar { menuBar = MenuBarController(model: model) }
        monitor.start()
    }

    private func openHistory() async {
        guard await history.open() else { return await model.replaceRepository(nil) }
        if await !history.applyLimits() { model.diskError = true }
        await model.replaceRepository(history.repository)
    }

    private func retry() async {
        if history.repository == nil { await openHistory() }
        if await !history.saveWaiting() { model.diskError = history.repository != nil }
    }

    #if DEBUG
    private func showSavedHistory() async {
        model.accessDenied = false
        model.diskError = false
        model.showRecording(recordingStore.load())
        await model.replaceRepository(history.repository)
    }

    private func copySample(_ kind: DebugMenu.SampleKind) {
        switch kind {
        case .text: DebugData.copyText(to: Self.testPasteboard)
        case .image: DebugData.copyImage(to: Self.testPasteboard)
        case .file: DebugData.copyFile(to: Self.testPasteboard, folder: folder)
        }
    }
    #endif
}
