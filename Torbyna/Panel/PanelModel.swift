import CoreGraphics
import Foundation
import Observation
import TorbynaCore

/// The selected item as the preview shows it.
struct ShownItem: Equatable {
    let item: ClipItem
    /// The text that was checked for passwords: the edited one, the original or the text of an image.
    let text: String
    /// The places of passwords in `text`.
    let secrets: [NSRange]
    var formatting = Formatting.none

    var hasSecrets: Bool {
        if case .text(_, let hidden) = formatting, !hidden.isEmpty { return true }
        return !secrets.isEmpty || !item.hiddenAreas.isEmpty
    }

    /// How the text looked where it was copied.
    enum Formatting: Equatable, Sendable {
        case none
        /// The panel would stop for a noticeable time.
        case tooLarge
        /// The text and the places of passwords in its `string`
        case text(FormattedText, secrets: [NSRange])
    }
}

/// Panel state. Reads and changes the history only through `ClipRepository`.
@MainActor @Observable
final class PanelModel {
    private(set) var list = ClipList(items: [], historyIsEmpty: true)
    private(set) var query = ClipQuery()
    /// The words that the shown list was found by. They change together with it.
    private(set) var foundWords = FoundWords()
    private(set) var selection: UUID?
    /// Texts edited in the preview and not used yet, by item. They live only in memory, the items stay as they are.
    private(set) var drafts: [UUID: String] = [:]
    /// What the preview shows. It follows the selection a moment later.
    private(set) var shown: ShownItem?
    /// "Show All" in the preview. Another selection hides everything again.
    var showsSecrets = false
    /// The languages and formats that the history has. The "Code" menu shows only them.
    private(set) var languages: Set<ClipLanguage> = []
    /// `nil` while the panel shows the history.
    private(set) var settingsSection: SettingsSection?
    private(set) var editor: PanelEditor?
    private(set) var question: PanelQuestion?
    private(set) var counts = SectionCounts()
    /// How many items every tag has in the whole history. `nil` until the settings need it.
    private(set) var tagCounts: [UUID: Int]?
    private(set) var tags: [ClipTag] = []
    private(set) var collections: [ClipCollection] = []
    /// The apps offered as a condition of a collection.
    private(set) var sources: [ClipSource] = []
    /// The type picker on top of the preview.
    private(set) var picker: TypePicker?
    /// The image of the preview takes the whole panel.
    private(set) var isImageEnlarged = false
    private(set) var isCalendarOpen = false
    /// The month that the calendar shows, as the start of its first day.
    private(set) var month = Date()
    private(set) var selectedDays: DaySelection?
    /// The number of matching items on the days of the month.
    private(set) var dayCounts: [Date: Int] = [:]
    /// The month of the earliest copy. There is nothing to look for before it.
    private(set) var firstMonth = Date()
    /// The day that the arrows move from.
    private(set) var dayCursor = Date()
    /// The deleted item that can still be brought back.
    private(set) var deletedItem: UUID?
    /// Grows together with the list that lost its deleted row. Only then the rows move smoothly.
    private(set) var removedRows = 0
    private(set) var recording: RecordingState
    private(set) var now = Date()
    private(set) var targetIsTerminal = false
    private(set) var canPaste = false
    private(set) var loginState = LoginItemState.off
    private(set) var loginChangeFailed = false

    var focus = PanelFocus.search
    /// Where the focus was before the calendar or the type picker opened. Only one of them is open at a time.
    @ObservationIgnored private var focusUnderOverlay = PanelFocus.search
    /// The same for the settings, an editor or a question.
    @ObservationIgnored private var focusInHistory = PanelFocus.list
    /// Set while the focus is on "Other…" and another section is chosen.
    private(set) var sectionCursor: PanelSection?
    /// Only icons in the sidebar. The setting keeps the choice, except for a narrow screen.
    private(set) var isSidebarCollapsed = false
    @ObservationIgnored private var isNarrow = false
    var settings = PanelSettings()
    /// The settings wait for the keys of a new shortcut.
    private(set) var isRecordingShortcut = false
    private(set) var shortcutProblem: Shortcut.Problem?
    /// macOS did not give the chosen shortcut.
    @ObservationIgnored private var isShortcutRefused = false
    /// Whether macOS itself uses the shortcut.
    @ObservationIgnored var isShortcutTaken: (Shortcut) -> Bool = SystemShortcuts.contains
    /// The history did not open, because its encryption key could not be read.
    var isKeyUnavailable = false
    /// macOS does not allow reading the pasteboard.
    var accessDenied = false
    /// The user went from the explanation to the history. It is shown again at the next opening.
    var isAccessNoticeHidden = false
    /// Why the chosen item was not copied.
    var copyProblem: PanelBanner?
    var diskError = false

    /// Close the panel and return focus to the previous app.
    @ObservationIgnored var onClose: () -> Void = {}
    /// A new copy is in the list.
    @ObservationIgnored var onHistoryChange: () -> Void = {}
    /// Save a text that the user edited in the preview and put on the pasteboard. The pasteboard monitor does not see our own copies.
    @ObservationIgnored var onSaveEdited: (ClipCapture) -> Void = { _ in }
    /// Put the content on the pasteboard.
    @ObservationIgnored var onWrite: (ClipCapture.Payload) -> PasteboardWriter.Outcome = { _ in .written }
    @ObservationIgnored var onWriteFormats: (ClipFormats) -> PasteboardWriter.Outcome = { _ in .written }
    /// The item is on the pasteboard.
    @ObservationIgnored var onChoose: (PrimaryAction) -> Void = { _ in }
    @ObservationIgnored var onOpenSectionMenu: (SectionMenu) -> Void = { _ in }
    /// Open the tags of the item in the preview.
    @ObservationIgnored var onOpenTags: () -> Void = {}
    /// Choose an app to exclude. Returns its bundle identifier.
    @ObservationIgnored var onChooseApplication: () -> String? = { nil }
    /// The Accessibility permission. The question appears only when the user turns automatic paste on.
    @ObservationIgnored var isPasteAllowed: () -> Bool = { false }
    @ObservationIgnored var onRequestPastePermission: () -> Void = {}
    /// Launch at login in macOS. `nil` if this build does not offer it.
    @ObservationIgnored var loginItem: (state: () -> LoginItemState, set: (Bool) throws -> Void)?
    /// Start reading the text of images or forget it.
    @ObservationIgnored var onImageTextSettingChange: () -> Void = {}
    @ObservationIgnored var onFileTextSettingChange: () -> Void = {}
    /// Open the database again or write the copies that were not saved.
    @ObservationIgnored var onRetry: () async -> Void = {}
    /// Save the recording state and skip what is already on the pasteboard.
    @ObservationIgnored var onRecordingChange: (RecordingState) -> Void = { _ in }

    /// `nil` means that the database did not open.
    private(set) var repository: (any ClipRepository)?
    @ObservationIgnored private var lastImage: (key: HiddenImage, images: (image: CGImage, hidden: CGImage))?
    @ObservationIgnored private let thumbnails = NSCache<NSString, CGImage>()
    @ObservationIgnored private var reloadNumber = 0
    @ObservationIgnored private var isLoadingMore = false
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    @ObservationIgnored private var deletionTask: Task<Void, Never>?
    /// How long a deleted item can be brought back.
    @ObservationIgnored var undoTime = Duration.seconds(5)
    @ObservationIgnored private var countsTask: Task<Void, Never>?
    @ObservationIgnored private var tagCountsTask: Task<Void, Never>?
    @ObservationIgnored private var shownNumber = 0
    @ObservationIgnored private var showTask: Task<Void, Never>?
    @ObservationIgnored private var isShowScheduled = false
    /// The check of a long text and the number of its preview.
    @ObservationIgnored private var longCheck: (number: Int, task: Task<Void, Never>)?
    @ObservationIgnored private var lastShow = ContinuousClock.now
    @ObservationIgnored let calendar: Calendar

    init(repository: (any ClipRepository)?, recording: RecordingState = .neverEnabled, calendar: Calendar = .current) {
        self.repository = repository
        self.recording = recording
        self.calendar = calendar
    }

    // MARK: Derived state

    var l10n: L10n { L10n(settings.language) }
    var content: PanelContent {
        .resolve(recording: recording, openFailed: repository == nil, accessDenied: accessDenied && !isAccessNoticeHidden, list: list, query: query)
    }
    var banners: [PanelBanner] {
        [copyProblem].compactMap(\.self) + PanelContent.banners(recording: recording, diskError: diskError)
    }
    /// An editor or a question is on top of the history or the settings.
    var isCovered: Bool { editor != nil || question != nil }
    var sections: [ClipSection] { ClipSection.split(list.items, now: now, calendar: calendar) }
    var primaryAction: PrimaryAction {
        .resolve(autoPaste: settings.autoPaste && canPaste, targetIsTerminal: targetIsTerminal)
    }
    var keyPlace: PanelKeyMap.Place {
        if question != nil { return .question }
        if editor != nil { return .editor }
        if settingsSection != nil { return .settings }
        if picker != nil { return .picker }
        if isImageEnlarged { return .image }
        switch content {
        case .firstRun, .openFailed, .accessDenied: return .other
        case .emptyHistory, .noMatches, .list: return .history(focus, hasQuery: !query.text.isEmpty, canUndoDeletion: deletedItem != nil)
        }
    }

    // MARK: Opening

    /// - Parameter isNarrow: the screen has no room for the whole panel, so the sidebar starts collapsed.
    func prepareForOpening(targetIsTerminal: Bool, isNarrow: Bool = false) async {
        await finishDeletion()
        AppIcons.forgetMissing()
        lastImage = nil
        query = ClipQuery()
        selectedDays = nil
        settingsSection = nil
        stopRecordingShortcut()
        editor = nil
        question = nil
        tagCounts = nil
        showsSecrets = false
        self.isNarrow = isNarrow
        isSidebarCollapsed = isNarrow || settings.collapsesSidebar
        isAccessNoticeHidden = false
        isCalendarOpen = false
        isImageEnlarged = false
        picker = nil
        focus = .search
        sectionCursor = nil
        self.targetIsTerminal = targetIsTerminal
        tick()
        await loadOrganizer()
        await reload(.initial)
    }

    func tick(_ date: Date = Date()) {
        now = date
        canPaste = isPasteAllowed()
        if settingsSection != nil { refreshLoginState() }
        if case .paused(let until?) = recording, until <= date { resume() }
    }

    func replaceRepository(_ repository: (any ClipRepository)?) async {
        await finishDeletion()
        self.repository = repository
        drafts = [:]
        await loadOrganizer()
        await reload(.initial)
    }

    /// A copy was saved in the background. The selection stays where it was.
    func historyChanged() async {
        // The same content was copied again, so the item stays and there is nothing to undo.
        if let deletedItem, await repository?.waitingDeletion() == nil, self.deletedItem == deletedItem { forgetDeletion() }
        await reload(.keep)
        onHistoryChange()
    }

    /// The text of an image or a file was read. It may match the search or have a password to hide.
    func foundTextChanged() async { await reload(.keep) }

    func retry() async {
        diskError = false
        await onRetry()
        await reload(.keep)
    }

    private func history() throws -> any ClipRepository {
        guard let repository else { throw CocoaError(.fileReadUnknown) }
        return repository
    }

    // MARK: Search and selection

    /// Input from the field. The text changes at once so that the field does not restore the old value.
    func type(_ text: String) {
        guard text != query.text else { return }
        query.text = text
        Task { await reload(.initial) }
    }

    func search(_ text: String) async {
        guard text != query.text else { return }
        query.text = text
        await reload(.initial)
    }

    func apply(_ filter: ClipFilter) async {
        sectionCursor = nil
        query.filter = filter
        await reload(.initial)
    }

    func select(_ id: UUID) {
        copyProblem = nil
        setSelection(id)
        focus = .list
    }

    private func setSelection(_ id: UUID?) {
        guard changeSelection(id) else { return }
        scheduleShow()
    }

    /// Whether the selection is another one now.
    private func changeSelection(_ id: UUID?) -> Bool {
        guard id != selection else { return false }
        selection = id
        showsSecrets = false
        // The cursor never gets into the text of another item by itself.
        if focus == .text { focus = .list }
        if focusUnderOverlay == .text { focusUnderOverlay = .list }
        if focusInHistory == .text { focusInHistory = .list }
        // The item of the picker or the enlarged image is gone.
        closePicker()
        isImageEnlarged = false
        return true
    }

    // MARK: Preview of the selected item

    /// While an arrow is held, items are loaded no more often than this.
    private static let showInterval = Duration.milliseconds(50)
    /// The search for passwords in a longer text takes a noticeable time.
    static let longText = 200_000

    private func scheduleShow() {
        // What is being loaded now belongs to the old selection.
        shownNumber += 1
        guard !isShowScheduled else { return }
        isShowScheduled = true
        showTask?.cancel()
        let wait = lastShow.advanced(by: Self.showInterval) - .now
        showTask = Task {
            if wait > .zero { try? await Task.sleep(for: wait) }
            isShowScheduled = false
            await show()
        }
    }

    /// Loads the selected item. The result for an item that is no longer selected is dropped.
    private func show() async {
        shownNumber += 1
        lastShow = .now
        let number = shownNumber
        guard let id = selection, let item = try? await history().item(id) else {
            if number == shownNumber { shown = nil }
            return
        }
        guard number == shownNumber else { return }
        let text = drafts[id] ?? item.text ?? item.imageText ?? ""
        // Code from an editor keeps the colors of its syntax. A page with code in it is a document.
        let formats = item.hasFormats && [.text, .code].contains(item.type.kind) ? try? await history().formats(id) : nil
        guard number == shownNumber else { return }
        var secrets = shown?.secrets ?? []
        if shown?.item.id != id || shown?.item.isConcealed != item.isConcealed || shown?.text.isExactly(text) != true {
            // It is not checked on the main thread.
            let isConcealed = item.isConcealed, isImage = item.type.kind == .image
            let check = Task.detached { SecretFinder.ranges(in: text, isConcealed: isConcealed, isRecognized: isImage) }
            if text.utf8.count > Self.longText {
                // The panel opens without waiting, and meanwhile the preview does not show another item.
                if shown?.item.id != id { shown = nil }
                longCheck = (number, Task {
                    let secrets = await check.value
                    finishShow(ShownItem(item: item, text: text, secrets: secrets, formatting: await Self.formatting(formats, of: item, secrets)), number)
                })
                return
            }
            secrets = await check.value
        }
        finishShow(ShownItem(item: item, text: text, secrets: secrets, formatting: await Self.formatting(formats, of: item, drafts[id] == nil ? secrets : nil)), number)
    }

    /// - Parameter known: the places of passwords in the original text, `nil` if they are not known.
    private static func formatting(_ formats: ClipFormats?, of item: ClipItem, _ known: [NSRange]?) async -> ShownItem.Formatting {
        guard let formats, let text = item.text else { return .none }
        let isConcealed = item.isConcealed, isCode = item.type.kind == .code
        return await Task.detached {
            switch FormattedText.read(formats, text: text) {
            case .plain: .none
            case .formatted(let formatted) where isCode && !formatted.isDocument: .none
            case .tooLarge: isCode ? .none : .tooLarge
            case .formatted(let formatted):
                .text(formatted, secrets: formatted.secrets(knownIn: text, at: known ?? SecretFinder.ranges(in: text, isConcealed: isConcealed), isConcealed: isConcealed))
            }
        }.value
    }

    // MARK: Formatting

    /// What the switch is about. An edited text is plain.
    var formatting: ShownItem.Formatting {
        guard let shown, drafts[shown.item.id] == nil else { return .none }
        return shown.formatting
    }

    /// Editing always opens the plain text, also while the calendar or a menu is over it.
    var showsFormatting: Bool {
        guard case .text = formatting else { return false }
        return settings.showsFormatting && focus != .text && focusUnderOverlay != .text
    }

    func showFormatting(_ isOn: Bool) {
        settings.showsFormatting = isOn
        if isOn, focus == .text { focus = .preview }
    }

    private func finishShow(_ new: ShownItem, _ number: Int) {
        guard number == shownNumber else { return }
        if shown != new { shown = new }
    }

    /// Waits until the preview shows the selected item.
    func waitForPreview() async {
        while isShowScheduled { await showTask?.value }
        guard shown?.item.id != selection else { return }
        if longCheck?.number != shownNumber { await show() }
        await longCheck?.task.value
    }

    func waitForCounts() async {
        await countsTask?.value
        await tagCountsTask?.value
    }

    private enum Reselection { case initial, keep, afterDeletion(UUID?), restored(UUID) }

    private func reload(_ reselection: Reselection) async {
        guard let repository else { return }
        reloadNumber += 1
        let number = reloadNumber, text = query.text
        do {
            var limit = ClipList.pageSize
            if case .initial = reselection {
                copyProblem = nil
            } else {
                // Everything already loaded, and the selected row even if a new copy moved it down.
                limit = max(limit, list.items.count + 1, (list.items.firstIndex { $0.id == selection } ?? 0) + 2)
            }
            var list = try await repository.list(query, after: nil, limit: limit)
            // The first selection is the newest regular item, so it must be loaded even after many pinned ones.
            while query.text.isEmpty, query.filter != .pinned, list.hasMore, list.items.last?.isPinned == true {
                let page = try await repository.list(query, after: list.items.last, limit: ClipList.pageSize)
                guard !page.items.isEmpty else { break }
                list.items += page.items
            }
            // A stale result never replaces a newer one.
            guard number == reloadNumber else { return }
            self.list = list
            if case .afterDeletion = reselection { removedRows += 1 }
            let words = FoundWords(text)
            if foundWords != words { foundWords = words }
            // There is nothing to choose from any more.
            if list.historyIsEmpty { closeCalendar() }
        } catch {
            guard number == reloadNumber else { return }
            diskError = true
            return
        }
        let wanted: UUID? = switch reselection {
        case .initial: nil
        case .keep: selection
        case .afterDeletion(let id): id
        // It may not match the search or the section any more.
        case .restored(let id): list.items.contains { $0.id == id } ? id : selection
        }
        _ = changeSelection(
            list.items.contains { $0.id == wanted } ? wanted : SelectionRules.initial(in: list.items, isSearching: !query.text.isEmpty)
        )
        loadCounts()
        await show()
        await loadLanguages()
        await loadDays()
    }

    /// The numbers come when they are ready, nothing waits for them.
    private func loadCounts() {
        countsTask?.cancel()
        guard let repository else { return counts = SectionCounts() }
        let query = query
        countsTask = Task {
            guard let new = try? await repository.sectionCounts(query), !Task.isCancelled else { return }
            if new != counts { counts = new }
        }
        loadTagCounts()
    }

    /// The numbers in the settings do not depend on the search.
    private func loadTagCounts() {
        tagCountsTask?.cancel()
        guard settingsSection == .organizer, let repository else { return }
        tagCountsTask = Task {
            guard let new = try? await repository.sectionCounts(ClipQuery()).tags, !Task.isCancelled else { return }
            if new != tagCounts { tagCounts = new }
        }
    }

    private func loadLanguages() async {
        // Typing in the search field does not change what the history has.
        guard query.text.isEmpty, let repository else { return }
        languages = (try? await repository.languages()) ?? languages
    }

    /// Loads the next page. A result that no longer matches the list is dropped.
    func loadMore() async {
        guard let repository, list.hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let number = reloadNumber
        guard let page = try? await repository.list(query, after: list.items.last, limit: ClipList.pageSize), number == reloadNumber else { return }
        list.items += page.items
        list.total = page.items.isEmpty ? list.items.count : page.total
    }

    func rowAppeared(_ id: UUID) {
        guard list.hasMore, list.items.suffix(15).contains(where: { $0.id == id }) else { return }
        Task { await loadMore() }
    }

    // MARK: Calendar

    var today: Date { calendar.startOfDay(for: now) }
    var canShowPreviousMonth: Bool { month > firstMonth }
    var canShowNextMonth: Bool { month < calendar.month(of: today) }

    /// From the keyboard the calendar takes the focus, a click leaves it where it was. The calendar covers the text, so the focus never stays there.
    func toggleCalendar(focusing: Bool = false) async {
        if isCalendarOpen { return closeCalendar() }
        guard !list.historyIsEmpty else { return }
        closePicker()
        isCalendarOpen = true
        focusUnderOverlay = focus
        dayCursor = selectedDays?.end ?? today
        month = calendar.month(of: dayCursor)
        if focusing || focus == .text { focus = .calendar }
        firstMonth = calendar.month(of: (try? await history().firstCopyDate()) ?? today)
        await loadDays()
    }

    private func closeCalendar() {
        guard isCalendarOpen else { return }
        isCalendarOpen = false
        if focus == .calendar { focus = focusUnderOverlay }
    }

    func showMonth(_ offset: Int) async {
        guard offset < 0 ? canShowPreviousMonth : canShowNextMonth else { return }
        month = calendar.month(month, offset: offset)
        dayCursor = month
        await loadDays()
    }

    /// Chooses one day, or takes the choice off if only this day was chosen. An empty day has nothing to show.
    func chooseDay(_ day: Date, extending: Bool = false) async {
        guard day <= today else { return }
        dayCursor = day
        if extending, let selectedDays { return await choose(DaySelection(selectedDays.anchor, day)) }
        if selectedDays == DaySelection(day) { return await choose(nil) }
        if dayCounts[day] != nil { await choose(DaySelection(day)) }
    }

    /// `nil` shows the items of all days.
    func choose(_ days: DaySelection?) async {
        selectedDays = days
        query.dates = days?.moments(calendar)
        if let days { dayCursor = min(days.end, today) }
        await reload(.initial)
    }

    func choose(_ preset: DayPreset) async {
        let days = preset.selection(today: today, calendar: calendar)
        month = calendar.month(of: days.last)
        await choose(days)
    }

    private func moveDay(_ offset: Int, extending: Bool) async {
        let start = dayCursor
        dayCursor = min(max(calendar.day(start, offset: offset), firstMonth), today)
        let newMonth = calendar.month(of: dayCursor)
        let changesMonth = newMonth != month
        month = newMonth
        // Choosing days also counts the items of the month.
        if extending { return await choose(DaySelection(selectedDays?.anchor ?? start, dayCursor)) }
        if changesMonth { await loadDays() }
    }

    private func loadDays() async {
        guard isCalendarOpen, let repository else { return }
        let month = month, query = query
        let counts = try? await repository.dayCounts(query, in: month..<calendar.month(month, offset: 1), calendar: calendar)
        // The user may have gone to another month or changed the query meanwhile.
        guard month == self.month, query.text == self.query.text, query.filter == self.query.filter else { return }
        dayCounts = counts ?? [:]
    }

    /// Takes off the filter and the dates. The text stays.
    func resetFilters() async {
        resetFilter()
        await choose(nil)
    }

    // MARK: Item actions

    func perform(_ command: PanelCommand) async {
        switch command {
        case .focusSearch:
            closePicker()
            focus = .search
        case .focusNext: if picker == nil { moveFocus(1) } else { picker?.switchPart() }
        case .focusPrevious: if picker == nil { moveFocus(-1) } else { picker?.switchPart() }
        case .moveType(let offset): picker?.move(offset)
        case .chooseType: await choosePicked()
        case .move(let offset):
            copyProblem = nil
            if offset > 0, selection == list.items.last?.id { await loadMore() }
            setSelection(SelectionRules.moved(from: selection, by: offset, in: list.items))
        case .moveSection(let offset): await moveSection(offset)
        case .openSectionMenu:
            if focusedSection == .other { onOpenSectionMenu(.other) } else if focusedSection == .kind(.code) { onOpenSectionMenu(.languages) }
        case .space:
            if focus == .sections, focusedSection == .other { onOpenSectionMenu(.other) } else { toggleSidebar() }
        case .toggleSidebar: toggleSidebar()
        case .toggleCalendar: await toggleCalendar(focusing: true)
        case .moveDay(let offset, let extending): await moveDay(offset, extending: extending)
        case .chooseDay: await chooseDay(dayCursor)
        case .primary: if let id = selection { await choose(id, primaryAction) }
        case .primaryPlain: if let id = selection { await choose(id, primaryAction, isPlain: true) }
        case .copy: if let id = selection { await choose(id, .copy) }
        case .primaryForShortcut(let number):
            if let id = SelectionRules.item(forShortcut: number, in: list.items) { await choose(id, primaryAction) }
        case .togglePin: if let id = selection { await togglePin(id) }
        case .openTags:
            await waitForPreview()
            if shown != nil { onOpenTags() }
        case .copyImageText:
            await waitForPreview()
            if let item = shown?.item { await copyImageText(item) }
        case .closeImage: closeImage()
        case .nothing: break
        case .edit: if let id = selection { await startEditing(id) }
        case .delete: if let id = selection { await delete(id) }
        case .undoDeletion: await undoDeletion()
        case .escape: await escape()
        case .openSettings: openSettings()
        case .moveSettings(let offset): if let settingsSection { showSettings(settingsSection.moved(by: offset)) }
        }
    }

    private func moveFocus(_ offset: Int) {
        // An empty history has only the sections.
        let stops: [PanelFocus] = list.historyIsEmpty ? [.sections] : isCalendarOpen ? [.search, .sections, .calendar, .list, .preview] : [.search, .sections, .list, .preview]
        sectionCursor = nil
        focus = stops[((stops.firstIndex(of: focus) ?? 0) + offset + stops.count) % stops.count]
    }

    private func moveSection(_ offset: Int) async {
        let stops = sectionStops
        let index = (stops.firstIndex(of: focusedSection) ?? 0) + offset
        guard stops.indices.contains(index) else { return }
        // "Other…" has nothing to show until something is chosen in its menu.
        if let filter = filter(of: stops[index]) { await apply(filter) } else { sectionCursor = stops[index] }
    }

    func toggleSidebar() {
        isSidebarCollapsed.toggle()
        if !isNarrow { settings.collapsesSidebar = isSidebarCollapsed }
    }

    /// The panel closes only after the content is really on the pasteboard.
    /// - Parameter isPlain: only the text, without the formatting it was copied with.
    func choose(_ id: UUID, _ action: PrimaryAction, isPlain: Bool = false) async {
        // Changes of another item are not visible at this moment, so its original is taken.
        if id == selection, let draft = drafts[id] { return await chooseEdited(draft, of: id, action) }
        // Lost formats must not stop the text.
        let formats = isPlain ? nil : try? await history().formats(id)
        if await write(id, action, formats: formats, { try await self.history().payload(id) }) { try? await history().markUsed(id, at: Date()) }
    }

    // MARK: Editing in the preview

    /// Going back to the original by hand or by undo means that nothing is edited.
    func edit(_ text: String, of item: ClipItem) {
        guard let original = item.text else { return }
        drafts[item.id] = text.isExactly(original) ? nil : text
    }

    func resetEdit(of id: UUID) {
        drafts[id] = nil
        Task { await show() }
    }

    /// Puts the cursor into the text of the item.
    func startEditing(_ id: UUID) async {
        setSelection(id)
        await waitForPreview()
        guard shown?.item.id == id, shown?.item.text != nil else { return }
        // The calendar covers the text.
        closeCalendar()
        focus = .text
    }

    /// The old item does not change. The edited text becomes a new one, unless recording is paused.
    private func chooseEdited(_ text: String, of id: UUID, _ action: PrimaryAction) async {
        guard !text.isEmpty, let item = try? await history().item(id), await write(item.id, action, { .text(text) }) else { return }
        drafts[item.id] = nil
        guard recording == .on else { return }
        onSaveEdited(ClipCapture(.text(text), sourceBundleID: Bundle.main.bundleIdentifier, sourceName: "Torbyna", hint: ClipSourceHint(edited: item.type), isConcealed: item.isConcealed))
    }

    /// Copies the text found in the image instead of the image.
    func copyImageText(_ item: ClipItem) async {
        guard let text = item.imageText else { return }
        if await write(item.id, .copy, { .text(text) }) { try? await history().markUsed(item.id, at: Date()) }
    }

    private func write(_ id: UUID, _ action: PrimaryAction, formats: ClipFormats? = nil, _ payload: () async throws -> ClipCapture.Payload) async -> Bool {
        setSelection(id)
        copyProblem = nil
        do {
            let outcome = if let formats { onWriteFormats(formats) } else { onWrite(try await payload()) }
            switch outcome {
            case .written: break
            case .fileUnavailable: copyProblem = .fileUnavailable
            case .failed: copyProblem = .copyFailed
            }
        } catch ClipRepositoryError.imageUnavailable {
            copyProblem = .fileUnavailable
        } catch {
            copyProblem = .copyFailed
        }
        guard copyProblem == nil else {
            // The banner is in the list.
            isImageEnlarged = false
            return false
        }
        onChoose(action)
        return true
    }

    func togglePin(_ id: UUID) async {
        await change {
            let item = try await self.history().item(id)
            try await self.history().setPinned(!item.isPinned, id: id, at: Date())
        }
        await reload(.keep)
    }

    // MARK: Deleting

    /// The item disappears at once, but for some time it can be brought back.
    func delete(_ id: UUID) async {
        let next = id == selection ? SelectionRules.afterRemoving(id, from: list.items) : selection, previous = deletedItem
        // Its timer must not finish the new deletion.
        forgetDeletion()
        // This also finishes the deletion before it. If that fails, nothing new is deleted.
        guard await change({ try await self.history().deleteLater(id) }) else { return await reload(.keep) }
        if let previous { drafts[previous] = nil }
        deletedItem = id
        deletionTask = Task { [weak self, undoTime] in
            try? await Task.sleep(for: undoTime)
            if !Task.isCancelled { await self?.finishDeletion() }
        }
        await reload(.afterDeletion(next))
        showList()
    }

    func undoDeletion() async {
        guard let id = deletedItem else { return }
        forgetDeletion()
        await repository?.undoDeletion()
        await reload(.restored(id))
    }

    /// When the time is over, the panel closes or the app quits.
    func finishDeletion() async {
        guard let id = deletedItem else { return }
        forgetDeletion()
        if await change({ try await self.history().finishDeletion() }) { drafts[id] = nil } else { await reload(.keep) }
    }

    private func forgetDeletion() {
        deletionTask?.cancel()
        deletionTask = nil
        deletedItem = nil
    }

    func setType(_ type: ClipType?, for id: UUID) async {
        let isSaved = await change { try await self.history().setManualType(type, id: id) }
        // A banner in the list says that it was not saved.
        closePicker()
        if isSaved { await reload(.keep) }
    }

    // MARK: Type picker

    func openPicker(_ id: UUID) async {
        setSelection(id)
        await waitForPreview()
        guard picker == nil, let item = shown?.item, item.id == id, item.type.isChangeable else { return }
        closeCalendar()
        picker = TypePicker(itemID: id, current: item.type, l10n: l10n)
        focusUnderOverlay = focus
        focus = .picker
    }

    func closePicker() {
        guard picker != nil else { return }
        picker = nil
        focus = focusUnderOverlay
    }

    func searchType(_ text: String) { picker?.search(text) }

    func choosePicked() async {
        guard let picker, let choice = picker.highlighted else { return }
        await pick(choice)
    }

    /// The type that the item already has changes nothing.
    func pick(_ choice: TypePicker.Choice) async {
        guard let picker else { return }
        switch choice {
        case .type(picker.current): closePicker()
        case .type(let type): await setType(type, for: picker.itemID)
        case .automatic: await setType(nil, for: picker.itemID)
        }
    }

    func clearHistory(includingKept: Bool) async {
        cancelQuestion()
        forgetDeletion()
        guard await change({ try await self.history().clear(includingKept: includingKept) }) else { return await reload(.keep) }
        drafts = [:]
        query = ClipQuery()
        selectedDays = nil
        sectionCursor = nil
        await reload(.initial)
        showList()
    }

    // MARK: Tags and collections

    private func loadOrganizer() async {
        guard let repository else { return }
        tags = (try? await repository.tags()) ?? tags
        collections = (try? await repository.collections()) ?? collections
        // The active filter follows the change or disappears together with its tag or collection.
        switch query.filter {
        case .tag(let id) where !tags.contains { $0.id == id }: resetFilter()
        case .collection(let old):
            if let new = collections.first(where: { $0.id == old.id }) { query.filter = .collection(new) } else { resetFilter() }
        default: break
        }
    }

    private func resetFilter() {
        query.filter = .all
        sectionCursor = nil
    }

    func setTag(_ tagID: UUID, _ isOn: Bool, for id: UUID) async {
        let next = SelectionRules.afterRemoving(id, from: list.items)
        guard await change({ try await self.history().setTag(tagID, isOn, itemID: id) }) else { return }
        let wasSelected = selection == id
        await reload(.keep)
        // The item may no longer match the filter.
        if wasSelected, selection != id, list.items.contains(where: { $0.id == next }) { setSelection(next) }
    }

    /// Saves a new or a changed tag and puts it on the item if it was made for one.
    func save(_ tag: ClipTag, for itemID: UUID?) async {
        await organize {
            try await self.history().saveTag(tag)
            if let itemID { try await self.history().setTag(tag.id, true, itemID: itemID) }
        }
    }

    func save(_ collection: ClipCollection) async { await organize { try await self.history().saveCollection(collection) } }
    func deleteTag(_ id: UUID) async { await organize { try await self.history().deleteTag(id) } }
    func deleteCollection(_ id: UUID) async { await organize { try await self.history().deleteCollection(id) } }

    /// Changes tags or collections and closes the editor.
    private func organize(_ body: () async throws -> Void) async {
        guard await change(body) else { return cancelQuestion() }
        await loadOrganizer()
        await reload(.keep)
        question = nil
        editor = nil
        returnFocus()
    }

    @discardableResult
    private func change(_ body: () async throws -> Void) async -> Bool {
        do {
            try await body()
            return true
        } catch ClipRepositoryError.itemNotFound, ClipRepositoryError.invalidName {
            return false
        } catch {
            diskError = true
            return false
        }
    }

    // MARK: Settings, editors and questions

    func openSettings() {
        guard settingsSection == nil, editor == nil, question == nil else { return }
        canPaste = isPasteAllowed()
        loginChangeFailed = false
        refreshLoginState()
        checkShortcut()
        takeFocus()
        settingsSection = .general
    }

    func showSettings(_ section: SettingsSection) {
        stopRecordingShortcut()
        settingsSection = section
        loadTagCounts()
    }

    func closeSettings() {
        stopRecordingShortcut()
        settingsSection = nil
        returnFocus()
    }

    func open(_ editor: PanelEditor) async {
        if case .collection = editor { sources = (try? await history().sources()) ?? [] }
        guard self.editor == nil, question == nil else { return }
        takeFocus()
        self.editor = editor
    }

    func closeEditor() {
        editor = nil
        returnFocus()
    }

    func ask(_ question: PanelQuestion) {
        takeFocus()
        self.question = question
    }

    /// Goes back to the editor if the question came from it.
    func cancelQuestion() {
        question = nil
        returnFocus()
    }

    func confirm(_ question: PanelQuestion, includingKept: Bool = false) async {
        switch question {
        case .clearHistory: await clearHistory(includingKept: includingKept)
        case .deleteTag(let tag): await deleteTag(tag.id)
        case .deleteCollection(let collection): await deleteCollection(collection.id)
        }
    }

    /// The columns give the focus away until everything on top of them is closed.
    private func takeFocus() {
        closePicker()
        isImageEnlarged = false
        guard focus != .elsewhere else { return }
        focusInHistory = focus
        focus = .elsewhere
    }

    private func returnFocus() {
        guard focus == .elsewhere, settingsSection == nil, editor == nil, question == nil else { return }
        copyProblem = nil
        // The calendar may have closed meanwhile.
        focus = focusInHistory == .calendar && !isCalendarOpen ? .list : focusInHistory
    }

    private func showList() {
        settingsSection = nil
        focus = .list
    }

    private func escape() async {
        switch EscapeAction.resolve(
            hasQuestion: question != nil, hasEditor: editor != nil, hasSettings: settingsSection != nil, hasPicker: picker != nil,
            hasImage: isImageEnlarged, isEditing: focus == .text, hasCalendar: isCalendarOpen, queryText: query.text
        ) {
        case .cancelQuestion: cancelQuestion()
        case .closeEditor: closeEditor()
        case .closeSettings: closeSettings()
        case .closePicker: closePicker()
        case .closeImage: closeImage()
        case .leaveText: focus = .list
        case .closeCalendar: closeCalendar()
        case .clearQuery: await search("")
        case .close: onClose()
        }
    }

    // MARK: Images

    /// Whether the passwords on the image are blurred.
    var hidesImageParts: Bool { settings.hidesSecrets && !showsSecrets }

    func enlargeImage() {
        guard shown?.item.id == selection, shown?.item.type.kind == .image else { return }
        closePicker()
        isImageEnlarged = true
    }

    func closeImage() { isImageEnlarged = false }

    func thumbnail(_ id: UUID, hiding areas: [ImageArea] = []) async -> CGImage? {
        let key = "\(id) \(areas.hashValue)" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let image = try? await history().thumbnail(id, maxPixelSize: 160), let hidden = await Self.hide(areas, in: image) else { return nil }
        thumbnails.setObject(hidden, forKey: key)
        return hidden
    }

    /// The image and the same image with the hidden parts.
    func previewImage(_ id: UUID, hiding areas: [ImageArea]) async -> (image: CGImage, hidden: CGImage)? {
        let key = HiddenImage(id: id, areas: areas)
        // Enlarging shows the image that the preview has just decoded.
        if let lastImage, lastImage.key == key { return lastImage.images }
        guard let image = try? await history().thumbnail(id, maxPixelSize: 2000), let hidden = await Self.hide(areas, in: image) else { return nil }
        lastImage = (key, (image, hidden))
        return (image, hidden)
    }

    private static func hide(_ areas: [ImageArea], in image: CGImage) async -> CGImage? {
        areas.isEmpty ? image : await Task.detached { BlurredImage.hide(areas, in: image) }.value
    }

    func setAutoPaste(_ isOn: Bool) {
        settings.autoPaste = isOn
        canPaste = isPasteAllowed()
        if isOn, !canPaste { onRequestPastePermission() }
    }

    func setOpensByShortcut(_ isOn: Bool) {
        stopRecordingShortcut()
        isShortcutRefused = false
        settings.opensByShortcut = isOn
        checkShortcut()
    }

    /// System Settings may have changed since the shortcut was chosen.
    private func checkShortcut() {
        let isTaken = settings.opensByShortcut && (isShortcutRefused || isShortcutTaken(settings.shortcut))
        shortcutProblem = isTaken ? .taken(settings.shortcut) : nil
    }

    func startRecordingShortcut() {
        shortcutProblem = nil
        isRecordingShortcut = true
    }

    func stopRecordingShortcut() { isRecordingShortcut = false }

    /// The keys pressed while the settings wait. A shortcut that cannot work is explained and the previous one stays.
    func recordShortcut(_ shortcut: Shortcut) {
        guard isRecordingShortcut else { return }
        isRecordingShortcut = false
        if shortcut == Shortcut(keyCode: 53, modifiers: []) { return }
        shortcutProblem = shortcut.problem(isTaken: isShortcutTaken)
        guard shortcutProblem == nil else { return }
        isShortcutRefused = false
        settings.shortcut = shortcut
    }

    func shortcutFailed() {
        isShortcutRefused = true
        checkShortcut()
    }

    func setFindsTextInImages(_ isOn: Bool) {
        settings.findsTextInImages = isOn
        onImageTextSettingChange()
    }

    func setFindsTextInFiles(_ isOn: Bool) {
        settings.findsTextInFiles = isOn
        onFileTextSettingChange()
    }

    func setLaunchAtLogin(_ isOn: Bool) {
        guard let loginItem else { return }
        // macOS also reports an error when it only waits for approval, so the resulting state decides.
        try? loginItem.set(isOn)
        refreshLoginState()
        loginChangeFailed = (loginState != .off) != isOn
    }

    /// The user can change it in System Settings at any time.
    private func refreshLoginState() { loginState = loginItem?.state() ?? .off }

    // MARK: Recording

    func setRecording(_ state: RecordingState) {
        showRecording(state)
        onRecordingChange(state)
    }

    /// Changes the state without saving it. The debug menu uses it directly.
    func showRecording(_ state: RecordingState) {
        resumeTask?.cancel()
        recording = state
        guard case .paused(let until?) = state else { return }
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
            if !Task.isCancelled { self?.tick() }
        }
    }

    func pause(_ option: PauseOption) {
        // The time of the panel is a few seconds old, and the banner would say one minute more.
        let start = Date()
        tick(start)
        setRecording(.paused(until: option.end(from: start)))
    }
    func resume() { setRecording(.on) }
}
