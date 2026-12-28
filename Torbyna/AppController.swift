import AppKit
import TorbynaCore

/// Connects the saved history, the pasteboard monitor and the panel.
@MainActor
final class AppController {
    let model: PanelModel
    let monitor: ClipboardMonitor
    private let history: HistoryStore
    private let recordingStore: RecordingStore
    private let folder: URL
    let paster: PasteController
    private let imageText: TextReadingService
    private let imageFileText: TextReadingService
    private let fileText: TextReadingService
    private let pictureText: TextReadingService
    private let pictures: PictureLoadingService
    private var menuBar: MenuBarController?
    private var opening: Task<Void, Never>?

    /// - Parameters:
    ///   - download: tests replace it, so they never use the internet.
    ///   - system: tests replace it, so they never press real keys.
    init(
        folder: URL = HistoryStore.defaultFolder,
        defaults: UserDefaults = .app,
        keys: any HistoryKeyStore = HistoryStore.defaultKeys,
        pasteboard: NSPasteboard,
        download: @escaping PictureLoadingService.Download = PictureDownloader().download,
        system: PasteController.System = .init()
    ) {
        self.folder = folder
        recordingStore = RecordingStore(defaults)
        let model = PanelModel(repository: nil, recording: recordingStore.load())
        model.settings = .load(from: defaults)
        #if !DEBUG
            // A debug build must not start at login next to the daily one.
            model.loginItem = (LoginItem.state, LoginItem.set)
        #endif
        model.pasteboard = pasteboard
        self.model = model
        let history = HistoryStore(folder: folder, keys: keys, limits: { model.settings.limits })
        self.history = history
        let imageText = TextReadingService(
            .images(),
            isEnabled: { model.settings.findsTextInImages },
            onChange: { await model.foundTextChanged() }
        )
        let fileText = TextReadingService(
            .files(),
            isEnabled: { model.settings.findsTextInFiles },
            onChange: { await model.foundTextChanged() }
        )
        let imageFileText = TextReadingService(
            .imageFiles(),
            isEnabled: { model.settings.findsTextInImages },
            onChange: { await model.foundTextChanged() }
        )
        (self.imageText, self.fileText, self.imageFileText) = (imageText, fileText, imageFileText)
        model.onReadFiles = { if let repository = history.repository { imageFileText.start(repository) } }
        let pictureText = TextReadingService(.pictures(), isEnabled: { true }, onChange: { await model.picturesChanged() })
        let pictures = PictureLoadingService(download: download) { id in await model.picturesChanged(of: id) }
        (self.pictureText, self.pictures) = (pictureText, pictures)
        let loadPictures: ([UUID], Bool, Bool) async -> Void = { ids, downloads, isForced in
            guard let repository = history.repository else { return }
            for id in ids { await pictures.load(id, from: repository, downloads: downloads, isForced: isForced) }
            pictureText.start(repository)
        }
        model.onLoadPictures = loadPictures
        var saving: Task<Void, Never>?
        let save: (ClipCapture) -> Void = { capture in
            let isSaved = Task { await history.save(capture) }
            saving = isSaved
            Task {
                await isSaved.value
                model.hasUnsavedCopies = history.hasFailed
                await model.historyChanged()
                guard let repository = history.repository else { return }
                imageText.start(repository)
                fileText.start(repository)
                imageFileText.start(repository)
            }
        }
        history.onFormats = { id, isSaved in
            model.hasUnsavedCopies = history.hasFailed
            await model.historyChanged()
            // Some addresses expire soon, so the pictures are loaded now. Those of a confidential copy are never looked for on the internet.
            guard isSaved, let item = try? await history.repository?.item(id) else { return }
            Task { await loadPictures([id], model.settings.loadsPictures && !item.isConcealed, false) }
        }
        // The changes wait in the preview until they are saved, so they do not need a place among the copies that wait.
        model.onSaveEdited = { capture in
            guard let repository = history.repository, let id = try? await repository.add(capture, limits: model.settings.limits) else {
                model.diskError = true
                return nil
            }
            Task {
                await model.historyChanged()
                if capture.edit != nil { await loadPictures([id], model.settings.loadsPictures && !capture.isConcealed, false) }
            }
            return id
        }
        model.onSaveImage = { capture in
            guard let repository = history.repository, let id = try? await repository.add(capture, limits: model.settings.limits) else {
                return nil
            }
            imageText.start(repository)
            return id
        }
        monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            isRecording: { model.recording == .on },
            isExcluded: { model.settings.excludedApps.ids.contains($0) },
            windowTitle: PasteTarget.windowTitle,
            onAccessChange: { model.accessDenied = $0 },
            onCapture: save
        )
        model.onOpening = { [monitor] in
            monitor.poll()
            if let saving { await Self.wait(for: saving, atMost: .milliseconds(500)) }
        }
        model.onImageTextSettingChange = {
            guard let repository = history.repository else { return }
            Task { await imageText.settingChanged(repository) }
            Task { await imageFileText.settingChanged(repository) }
        }
        model.onFileTextSettingChange = {
            guard let repository = history.repository else { return }
            Task { await fileText.settingChanged(repository) }
        }
        let paster = PasteController(pasteboard: pasteboard, system: system)
        self.paster = paster
        model.isPasteAllowed = PastePermission.isGranted
        model.onRequestPastePermission = PastePermission.request
        let write: (PasteboardWriter.Outcome) -> PasteboardWriter.Outcome = { [monitor] outcome in
            // The pasteboard stayed as it was, and its last copy may still have to be read.
            guard outcome == .written || outcome == .failed else { return outcome }
            paster.rememberContent()
            // Our own copy is not a new item.
            monitor.skipCurrent()
            return outcome
        }
        model.onWrite = { write(await PasteboardWriter.write($0, to: pasteboard)) }
        model.onWriteImages = { write(await PasteboardWriter.write($0, to: pasteboard)) }
        model.onWriteFormats = { write(PasteboardWriter.write($0, to: pasteboard)) }
        model.onConceal = {
            PasteboardWriter.markAsConcealed(pasteboard)
            _ = write(.written)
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
        #endif
        if showsMenuBar { menuBar = MenuBarController(model: model, paster: paster) }
        monitor.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
    }

    /// A copied file on a disk that does not answer is saved later, and the panel opens without it.
    static func wait(for task: Task<Void, Never>, atMost time: Duration) async {
        let (end, continuation) = AsyncStream.makeStream(of: Void.self)
        Task {
            await task.value
            continuation.finish()
        }
        Task {
            try? await Task.sleep(for: time)
            continuation.finish()
        }
        for await _ in end {}
    }

    /// Saves unfinished changes and waiting copies and finishes a deletion. Waits here, because `terminateLater` hangs when the quitting starts from a task.
    func prepareToQuit() {
        let drafts = model.takeUnsavedDrafts()
        let hasDeleted = !model.deletedItems.isEmpty
        let saveCopies = history.lastTry()
        guard hasDeleted || !drafts.isEmpty || saveCopies != nil, let repository = model.repository else { return }
        let isDone = DispatchSemaphore(value: 0)
        Task.detached {
            if !drafts.isEmpty { try? await repository.saveDrafts(drafts, at: Date()) }
            await saveCopies?()
            // The last one: if there is no time for it, the item only stays.
            if hasDeleted { try? await repository.finishDeletion() }
            isDone.signal()
        }
        _ = isDone.wait(timeout: .now() + 2)
    }

    /// A pause that ended during sleep must not last until the next timer.
    func didWake() {
        model.tick()
        monitor.poll()
    }

    /// The keychain may wait for the user, and "Try Again" meanwhile must not open the history twice.
    private func openHistory() async {
        if let opening { return await opening.value }
        let task = Task { await readHistory() }
        opening = task
        await task.value
        opening = nil
    }

    private func readHistory() async {
        let isOpen = await history.open()
        model.openingError = history.openingError
        guard isOpen else { return await model.replaceRepository(nil) }
        if await !history.applyLimits() { model.diskError = true }
        await model.replaceRepository(history.repository)
        guard let repository = history.repository else { return }
        fileText.start(repository)
        pictureText.start(repository)
        Task {
            try? await repository.keepImageTexts()
            imageText.start(repository)
            imageFileText.start(repository)
        }
        // After an update the saved items get the types and the titles of the new rules.
        Task {
            let hasNewTypes = try? await repository.detectTypesAgain()
            let hasNewTitles = try? await repository.updateTitles()
            if hasNewTypes == true || hasNewTitles == true { await model.historyChanged() }
        }
    }

    private func retry() async {
        if history.repository == nil { await openHistory() }
        await history.saveWaiting()
        model.hasUnsavedCopies = history.hasFailed
    }

    #if DEBUG
        private func showSavedHistory() async {
            model.accessDenied = false
            model.diskError = false
            model.showRecording(recordingStore.load())
            await model.replaceRepository(history.repository)
        }
    #endif
}
