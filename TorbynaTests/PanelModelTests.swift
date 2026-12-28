import Foundation
import Testing
import TorbynaCore

@testable import Torbyna

@MainActor
struct PanelModelTests {
    private let now = Date()

    private func makeModel(_ recording: RecordingState = .on) async -> PanelModel {
        let items = [
            ClipItem(content: .text("docker ps"), type: ClipType(.command), lastCopiedAt: now - 500, pinnedAt: now - 500),
            ClipItem(content: .text("func a()"), type: .code(.go), lastCopiedAt: now - 10),
            ClipItem(content: .text("const b = 1"), type: .code(nil), lastCopiedAt: now - 20),
            ClipItem(content: .text("a note"), type: ClipType(.text), lastCopiedAt: now - 30)
        ]
        // swiftlint:disable:next force_try
        let model = PanelModel(repository: try! DatabaseClipRepository.temporary(items), recording: recording)
        await model.prepareForOpening(targetIsTerminal: false)
        return model
    }

    private func selected(_ model: PanelModel) -> String? {
        model.list.items.first { $0.id == model.selection }?.snippet
    }

    @Test func openingStartsFromCleanList() async {
        let model = await makeModel()
        await model.search("docker")
        await model.apply(.pinned)
        await model.perform(.openSettings)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.query == ClipQuery())
        #expect(model.settingsSection == nil)
        #expect(model.focus == .search)
        #expect(selected(model) == "func a()")
    }

    @Test func searchSelectsFirstMatch() async {
        let model = await makeModel()
        await model.search("NOTE")
        #expect(selected(model) == "a note")
        await model.search("missing")
        #expect(model.selection == nil)
        #expect(model.content == .noMatches(canClearQuery: true, canResetFilter: false))
    }

    @Test func deletionMovesToNextThenPrevious() async {
        let model = await makeModel()
        await model.perform(.delete)
        #expect(selected(model) == "const b = 1")
        await model.perform(.move(1))
        await model.perform(.delete)
        #expect(selected(model) == "const b = 1")
        #expect(model.focus == .list)
    }

    @Test func escapeLeavesTextThenCalendarThenQueryThenPanel() async {
        let model = await makeModel()
        var closed = 0
        model.onClose = { closed += 1 }
        await model.search("func")
        await model.perform(.toggleCalendar)
        await model.perform(.edit)
        // The calendar covers the text, so it closes.
        #expect(model.focus == .text && !model.isCalendarOpen)
        await model.toggleCalendar()
        await model.perform(.openSettings)
        await model.perform(.escape)
        #expect(model.settingsSection == nil && model.isCalendarOpen)
        model.focus = .text
        await model.perform(.escape)
        #expect(model.focus == .list && model.isCalendarOpen && model.query.text == "func")
        await model.perform(.escape)
        #expect(!model.isCalendarOpen && model.query.text == "func")
        await model.perform(.escape)
        #expect(model.query.text.isEmpty && closed == 0)
        await model.perform(.escape)
        #expect(closed == 1)
    }

    @Test func manualTypeAppliesAndResets() async throws {
        let model = await makeModel()
        await model.perform(.move(1))
        let id = try #require(model.selection)
        await model.openPicker(id)
        await model.pick(.type(.code(.typescript)))
        #expect(model.picker == nil && model.selection == id)
        #expect(model.list.items.first { $0.id == id }?.type == .code(.typescript))
        await model.setType(nil, for: id)
        #expect(model.list.items.first { $0.id == id }?.type == .code(nil))
    }

    @Test func pinningKeepsSelection() async {
        let model = await makeModel()
        let id = model.selection
        await model.perform(.togglePin)
        #expect(model.selection == id)
        #expect(model.list.items.first?.id == id)
    }

    @Test func enterDependsOnAutoPasteAndTarget() async {
        let model = await makeModel()
        model.isPasteAllowed = { true }
        var actions: [PrimaryAction] = []
        model.onChoose = { actions.append($0) }
        await model.perform(.primary)
        model.setAutoPaste(true)
        await model.perform(.primary)
        await model.perform(.copy)
        await model.prepareForOpening(targetIsTerminal: true)
        await model.perform(.primaryForShortcut(1))
        await model.perform(.primaryForShortcut(9))
        #expect(actions == [.copy, .paste, .copy, .copy])
    }

    @Test func clearingResetsQueryAndKeepsPinned() async {
        let model = await makeModel()
        await model.search("func")
        await model.apply(.kind(.code))
        await model.clearHistory(includingKept: false)
        #expect(model.query == ClipQuery())
        #expect(model.list.items.map(\.snippet) == ["docker ps"])
        await model.clearHistory(includingKept: true)
        #expect(model.content == .emptyHistory)
    }

    @Test func pauseEndsOnTime() async {
        let model = await makeModel()
        model.pause(.fifteenMinutes)
        model.tick(Date().addingTimeInterval(14 * 60))
        #expect(model.recording.isPaused)
        model.tick(Date().addingTimeInterval(16 * 60))
        #expect(model.recording == .on)
        model.pause(.untilResumed)
        model.tick(Date().addingTimeInterval(9_999_999))
        #expect(model.recording == .paused(until: nil))
    }

    @Test func pauseEndsAfterTheClockWasSetBack() async throws {
        let model = await makeModel()
        var shift = 0.0
        model.currentTime = { Date() + shift }
        model.setRecording(.paused(until: Date() + 0.4))
        // The waiting has begun by then.
        try await Task.sleep(for: .milliseconds(100))
        shift = -0.4
        for _ in 0..<250 where model.recording != .on { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.recording == .on)
    }

    @Test func pauseStartsWithTheWholeTime() async {
        let model = await makeModel()
        // The panel has been open for a while, so its time is a little behind.
        model.tick(Date().addingTimeInterval(-10))
        model.pause(.fifteenMinutes)
        guard case .paused(let until) = model.recording else {
            Issue.record("Not paused")
            return
        }
        #expect(model.l10n.pauseDetails(until: until, now: model.now).contains("15"))
    }

    @Test func tabCyclesThroughTheColumns() async {
        let model = await makeModel()
        var seen: [PanelFocus] = []
        for _ in 0..<4 {
            await model.perform(.focusNext)
            seen.append(model.focus)
        }
        #expect(seen == [.sections, .list, .preview, .search])
        await model.perform(.focusPrevious)
        #expect(model.focus == .preview)
    }

    @Test func failedOpeningIsNotAnEmptyHistory() async {
        let model = PanelModel(repository: nil, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.content == .openFailed)
        #expect(model.keyPlace == .other)
        model.onRetry = { await model.replaceRepository(try? DatabaseClipRepository.temporary()) }
        await model.retry()
        #expect(model.content == .emptyHistory)
    }

    @Test func backgroundCopyKeepsSelection() async throws {
        let model = await makeModel()
        let id = model.selection
        try await model.repository?.add(ClipCapture(.text("newest")), limits: .unlimited)
        await model.historyChanged()
        #expect(model.list.items.contains { $0.snippet == "newest" })
        #expect(model.selection == id)
    }

    @Test func debugStatesDoNotReachTheStore() {
        let model = PanelModel(repository: nil)
        var saved: [RecordingState] = []
        model.onRecordingChange = { saved.append($0) }
        model.showRecording(.off)
        #expect(saved.isEmpty)
        model.setRecording(.on)
        #expect(saved == [.on])
    }

    @Test func failedCopyKeepsPanelOpen() async {
        let model = await makeModel()
        var chosen = 0
        model.onChoose = { _ in chosen += 1 }
        model.onWrite = { _ in .fileUnavailable }
        await model.perform(.primary)
        #expect(chosen == 0 && model.banners == [.fileUnavailable])
        model.onWrite = { _ in .failed }
        await model.perform(.copy)
        #expect(chosen == 0 && model.banners == [.copyFailed])
        await model.perform(.move(1))
        #expect(model.banners.isEmpty)
        model.onWrite = { _ in .written }
        await model.perform(.primary)
        #expect(chosen == 1 && model.banners.isEmpty)
    }

    /// A large image takes a moment, and the panel is still open.
    @Test func secondEnterDoesNotPasteTwice() async throws {
        let repository = SlowRepository(try .temporary([ClipItem(content: .text("made-up"), type: ClipType(.text), lastCopiedAt: now)]))
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        let id = try #require(model.selection)
        var written = 0
        var chosen = 0
        model.onWrite = { _ in
            written += 1
            return .written
        }
        // As in the app, where the panel closes at once.
        model.onChoose = { [weak model] _ in
            chosen += 1
            model?.panelClosed()
        }
        await repository.delayPayloads(.milliseconds(200))
        let first = Task { await model.perform(.primary) }
        try await Task.sleep(for: .milliseconds(60))
        // The same item by a double click, and ⌘Enter.
        await model.choose(id, .copy)
        await model.perform(.copy)
        await first.value
        #expect(written == 1 && chosen == 1)
        await model.perform(.primary)
        #expect(written == 2 && chosen == 2)
    }

    @Test func closingAndEscapeGiveTheChoiceUp() async throws {
        let repository = SlowRepository(try .temporary([ClipItem(content: .text("made-up"), type: ClipType(.text), lastCopiedAt: now)]))
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        var written = 0
        var chosen = 0
        model.onWrite = { _ in
            written += 1
            return .written
        }
        model.onChoose = { _ in chosen += 1 }
        await repository.delayPayloads(.milliseconds(200))
        let first = Task { await model.perform(.primary) }
        try await Task.sleep(for: .milliseconds(60))
        model.panelClosed()
        await model.prepareForOpening(targetIsTerminal: false)
        await first.value
        #expect(written == 0 && chosen == 0 && model.banners.isEmpty)
        // Esc closes the calendar first, so the panel stays open.
        await model.toggleCalendar()
        let second = Task { await model.perform(.primary) }
        try await Task.sleep(for: .milliseconds(60))
        await model.perform(.escape)
        await second.value
        #expect(!model.isCalendarOpen && written == 0 && chosen == 0 && model.banners.isEmpty)
        await model.perform(.primary)
        #expect(written == 1 && chosen == 1)
    }

    @Test func listOfAnOlderSearchComesTooLate() async throws {
        let (model, repository) = try await makeSlowModel()
        await repository.delayLists { $0.text == "item 1" ? .milliseconds(200) : .zero }
        let old = Task { await model.search("item 1") }
        try await Task.sleep(for: .milliseconds(50))
        await model.search("item 2")
        await old.value
        #expect(model.list.items.map(\.snippet) == ["item 2"] && selected(model) == "item 2" && model.foundWords == FoundWords("item 2"))
    }

    // MARK: Keys right after typing

    /// Every list takes a moment. All items match "item", the last two match "item 1".
    private func makeSlowModel() async throws -> (PanelModel, SlowRepository) {
        let items = ["item 0", "item 2", "item 10", "item 11"].enumerated().map {
            ClipItem(content: .text($1), type: ClipType(.text), lastCopiedAt: now - Double($0))
        }
        let repository = SlowRepository(try .temporary(items))
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await repository.delayLists { _ in .milliseconds(80) }
        return (model, repository)
    }

    /// The panel starts a task for every key, too.
    private func press(_ commands: PanelCommand..., in model: PanelModel) async {
        let tasks = commands.map { command in Task { await model.perform(command) } }
        for task in tasks { await task.value }
    }

    @Test func keysAfterTypingAreAboutTheNewList() async throws {
        let (model, _) = try await makeSlowModel()
        var written: [ClipCapture.Payload] = []
        model.onWrite = {
            written.append($0)
            return .written
        }
        model.type("item 1")
        await press(.primary, in: model)
        #expect(written == [.text("item 10")])
        model.type("item 2")
        await press(.primaryForShortcut(1), in: model)
        #expect(written.last == .text("item 2"))
        // Several keys keep their order.
        model.type("item 1")
        await press(.move(1), .primary, in: model)
        #expect(written.last == .text("item 11"))
        model.type("item")
        await press(.delete, .delete, .primary, in: model)
        #expect(written.last == .text("item 10"))
        #expect(model.list.items.map(\.snippet) == ["item 10", "item 11"])
    }

    /// Tasks that wait for the same list may go on in any order, so this is tried many times.
    @Test func waitingKeysKeepTheirOrder() async throws {
        let (model, repository) = try await makeSlowModel()
        await repository.delayLists { _ in .milliseconds(5) }
        var written: [ClipCapture.Payload] = []
        model.onWrite = {
            written.append($0)
            return .written
        }
        for _ in 0..<40 {
            model.type("item")
            await press(.move(1), .move(1), .move(1), .move(-1), .primary, in: model)
            model.type("item 1")
            await press(.move(1), .primary, in: model)
        }
        #expect(written == (0..<40).flatMap { _ in [ClipCapture.Payload.text("item 10"), .text("item 11")] })
    }

    /// Reading the texts of images and files changes the history again and again.
    @Test func changeOfTheHistoryDoesNotCancelTheSelection() async throws {
        let (model, repository) = try await makeSlowModel()
        func change() async throws {
            try await Task.sleep(for: .milliseconds(30))
            await model.foundTextChanged()
        }
        await model.perform(.move(3))
        #expect(selected(model) == "item 11")
        model.type("item 1")
        try await change()
        #expect(selected(model) == "item 10")
        await model.search("")
        await model.perform(.move(1))
        #expect(selected(model) == "item 2")
        let deletion = Task { await model.perform(.delete) }
        try await change()
        await deletion.value
        #expect(selected(model) == "item 10" && model.list.items.count == 3)
        // A copy made just before the opening
        _ = try await repository.add(ClipCapture(.text("newest"), date: now + 1), limits: .unlimited)
        let opening = Task { await model.prepareForOpening(targetIsTerminal: false) }
        try await Task.sleep(for: .milliseconds(30))
        let copy = Task { await model.historyChanged() }
        await opening.value
        #expect(selected(model) == "newest")
        await copy.value
    }

    @Test func copyDuringTheOpeningKeepsTheWholePanel() async throws {
        let (model, _) = try await makeSlowModel()
        let id = try #require(model.list.items.last?.id)
        await model.openWholePanel(id)
        #expect(model.isWholePanel)
        model.panelClosed()
        let opening = Task { await model.prepareForOpening(targetIsTerminal: false) }
        try await Task.sleep(for: .milliseconds(30))
        await model.historyChanged()
        await opening.value
        #expect(model.isWholePanel && model.selection == id)
    }

    @Test func waitingKeysAreGivenUp() async throws {
        let (model, repository) = try await makeSlowModel()
        var written = 0
        var closed = 0
        model.onWrite = { _ in
            written += 1
            return .written
        }
        model.onClose = { closed += 1 }
        // An answer that never comes, as far as this test goes
        await repository.delayLists { $0.text == "item 1" ? .seconds(60) : .zero }
        func enter() async throws -> Task<Void, Never> {
            model.type("item 1")
            let task = Task { await model.perform(.primary) }
            try await Task.sleep(for: .milliseconds(50))
            #expect(written == 0)
            return task
        }
        // Esc does not wait. It clears the search, and the Enter before it was not about the whole list.
        var waiting = try await enter()
        await model.perform(.escape)
        await waiting.value
        #expect(model.query.text.isEmpty && selected(model) == "item 0")
        await model.perform(.escape)
        #expect(closed == 1)
        waiting = try await enter()
        model.type("item 2")
        await waiting.value
        waiting = try await enter()
        model.panelClosed()
        await waiting.value
        await model.search("")
        // The rows of the old search stay after an error, so nothing is taken from them.
        await repository.delayLists { _ in .milliseconds(100) }
        await repository.failToList(true)
        waiting = try await enter()
        await waiting.value
        #expect(written == 0 && model.banners == [.readFailed])
        // Now the user sees them.
        await model.perform(.primary)
        #expect(written == 1)
    }

    @Test func failedReadingIsNotCalledSaving() async throws {
        let repository = SlowRepository(
            try DatabaseClipRepository.temporary([ClipItem(content: .text("made up"), type: ClipType(.text), lastCopiedAt: now)])
        )
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await repository.failToList(true)
        await model.search("made")
        #expect(model.banners == [.readFailed] && model.list.items.count == 1)
        await repository.failToList(false)
        await model.retry()
        #expect(model.banners.isEmpty)
    }

    @Test func arrowsLoadFollowingPages() async throws {
        let items = (0..<120).map { ClipItem(content: .text("item \($0)"), type: ClipType(.text), lastCopiedAt: now - Double($0)) }
        let model = PanelModel(repository: try DatabaseClipRepository.temporary(items), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.list.items.count == 50 && model.list.total == 120)
        for _ in 0..<130 { await model.perform(.move(1)) }
        #expect(model.list.items.map(\.snippet) == items.map { $0.text! })
        #expect(selected(model) == "item 119")
        // A background copy keeps the loaded part and the selection.
        try await model.repository?.add(ClipCapture(.text("newest"), date: now + 1), limits: .unlimited)
        await model.historyChanged()
        #expect(selected(model) == "item 119" && model.list.total == 121)
    }

    @Test func firstSelectionSkipsManyPinnedItems() async throws {
        let pinned = (0..<130).map {
            ClipItem(content: .text("pin \($0)"), type: ClipType(.text), lastCopiedAt: now, pinnedAt: now - Double($0))
        }
        let regular = ClipItem(content: .text("regular"), type: ClipType(.text), lastCopiedAt: now)
        let model = PanelModel(repository: try DatabaseClipRepository.temporary(pinned + [regular]), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(selected(model) == "regular")
    }

    @Test func movesToBothEnds() async throws {
        let items = (0..<120).map { ClipItem(content: .text("item \($0)"), type: ClipType(.text), lastCopiedAt: now - Double($0)) }
        let model = PanelModel(repository: try DatabaseClipRepository.temporary(items), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await model.perform(.move(7))
        #expect(selected(model) == "item 7")
        // The oldest item, also if its page was not shown yet
        await model.perform(.moveToEnd(1))
        #expect(selected(model) == "item 119")
        await model.perform(.move(7))
        #expect(selected(model) == "item 119")
        await model.perform(.moveToEnd(-1))
        #expect(selected(model) == "item 0")
        await model.search("nothing like this")
        await model.perform(.moveToEnd(1))
        #expect(model.selection == nil)
    }

    @Test func accessNoticeBecomesABanner() async {
        let model = await makeModel()
        model.accessDenied = true
        #expect(model.content == .accessDenied && model.banners.isEmpty)
        await model.perform(.confirmMessage)
        #expect(model.content == .list && model.banners == [.accessDenied])
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.content == .list && model.banners == [.accessDenied])
        model.accessDenied = false
        #expect(model.banners.isEmpty)
    }

    @Test func appWithoutAnIdentifierIsExplained() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)/Garden.app")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let contents = app.appending(path: "Contents")
        let check = ApplicationCheck(l10n: L10n(.english))
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "Garden"], format: .xml, options: 0).write(
            to: contents.appending(path: "Info.plist")
        )
        let error = #expect(throws: CocoaError.self) { try check.panel(self, validate: app) }
        #expect(error?.localizedDescription == "This app can’t be added.")
        try check.panel(self, validate: Bundle.main.bundleURL)
    }

    @Test func enterInAMessage() async {
        let model = PanelModel(repository: nil, recording: .neverEnabled)
        var retries = 0
        model.onRetry = { retries += 1 }
        // The consent is never given by a key that was pressed by chance.
        await model.perform(.confirmMessage)
        #expect(model.recording == .neverEnabled && retries == 0)
        model.showRecording(.on)
        await model.perform(.confirmMessage)
        #expect(model.content == .openFailed && retries == 1)
    }

    @Test func pasteIsOfferedOnlyWhenPossible() async {
        let model = await makeModel()
        var isAllowed = false
        var requests = 0
        model.isPasteAllowed = { isAllowed }
        model.onRequestPastePermission = { requests += 1 }
        model.setAutoPaste(true)
        #expect(requests == 1 && !model.canPaste && model.primaryAction == .copy)
        // Allowed in System Settings while the panel is open.
        isAllowed = true
        model.tick()
        #expect(model.primaryAction == .paste)
        await model.prepareForOpening(targetIsTerminal: true)
        #expect(model.primaryAction == .copy)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.primaryAction == .paste)
        model.setAutoPaste(false)
        #expect(requests == 1 && model.primaryAction == .copy)
    }

    @Test func launchAtLoginFollowsMacOS() async {
        struct Refused: Error {}
        let model = await makeModel()
        var state = LoginItemState.off
        var isRefused = false
        // Not offered in debug builds.
        model.setLaunchAtLogin(true)
        #expect(model.loginState == .off && !model.loginChangeFailed)
        model.loginItem = (
            { state },
            { isOn in
                if isRefused { throw Refused() }
                state = isOn ? .on : .off
            }
        )
        model.openSettings()
        model.setLaunchAtLogin(true)
        #expect(model.loginState == .on && !model.loginChangeFailed)
        isRefused = true
        model.setLaunchAtLogin(false)
        #expect(model.loginState == .on && model.loginChangeFailed)
        // Turned off in System Settings while the screen is open.
        state = .off
        model.tick()
        #expect(model.loginState == .off)
        model.setLaunchAtLogin(true)
        #expect(model.loginState == .off && model.loginChangeFailed)
        // The error disappears when the settings are opened again.
        model.closeSettings()
        model.openSettings()
        #expect(!model.loginChangeFailed)
        // macOS throws an error, but only waits for the user.
        model.loginItem?.set = { _ in
            state = .needsApproval
            throw Refused()
        }
        model.setLaunchAtLogin(true)
        #expect(model.loginState == .needsApproval && !model.loginChangeFailed)
    }

    @Test func allSettingsAreKeptAfterRestart() throws {
        let name = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(PanelSettings.load(from: defaults) == PanelSettings())
        var settings = PanelSettings(
            autoPaste: true,
            findsTextInImages: false,
            findsTextInFiles: false,
            limits: RetentionLimits(count: nil, days: 7),
            theme: .dark,
            language: .ukrainian
        )
        settings.excludedApps.add("com.example.app")
        settings.save(to: defaults)
        #expect(PanelSettings.load(from: defaults) == settings)
        for theme in AppTheme.allCases {
            settings.theme = theme
            settings.save(to: defaults)
            #expect(PanelSettings.load(from: defaults) == settings)
        }
    }
}
