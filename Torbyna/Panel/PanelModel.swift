import CoreGraphics
import Foundation
import Observation
import TorbynaCore

/// Stops of the filter bar that ← and → move between.
enum FilterStop: CaseIterable, Hashable {
    case all, pinned, text, code, codeMenu, json, url, more, organizer

    /// `nil` means the stop opens a menu.
    var filter: ClipFilter? {
        switch self {
        case .all: .all
        case .pinned: .pinned
        case .text: .kind(.text)
        case .code: .kind(.code)
        case .json: .kind(.json)
        case .url: .kind(.url)
        case .codeMenu, .more, .organizer: nil
        }
    }
}

/// Panel state. Reads and changes the history only through `ClipRepository`.
@MainActor @Observable
final class PanelModel {
    private(set) var list = ClipList(items: [], historyIsEmpty: true)
    private(set) var query = ClipQuery()
    private(set) var selection: UUID?
    /// Texts edited in the preview and not used yet, by item. They live only in memory, the items stay as they are.
    private(set) var drafts: [UUID: String] = [:]
    /// The opened preview has something to hide.
    private(set) var hasSecrets = false
    /// "Show All" in the preview. The next opening hides everything again.
    var showsSecrets = false
    /// The languages and formats that the history has. The "Code" menu shows only them.
    private(set) var languages: Set<ClipLanguage> = []
    private(set) var screens: [PanelScreen] = []
    /// The item open in the preview or the type picker.
    private(set) var openedItem: ClipItem?
    private(set) var tags: [ClipTag] = []
    private(set) var collections: [ClipCollection] = []
    /// The apps offered as a condition of a collection.
    private(set) var sources: [ClipSource] = []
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
    private(set) var recording: RecordingState
    private(set) var now = Date()
    private(set) var targetIsTerminal = false
    private(set) var canPaste = false
    private(set) var loginState = LoginItemState.off
    private(set) var loginChangeFailed = false

    var focus = PanelFocus.search
    var filterStop = FilterStop.all
    var settings = PanelSettings()
    /// The history did not open, because its encryption key could not be read.
    var isKeyUnavailable = false
    /// macOS does not allow reading the pasteboard.
    var accessDenied = false
    /// The user went from the explanation to the history. It is shown again at the next opening.
    var isAccessNoticeHidden = false
    /// Why the chosen item was not copied.
    var copyProblem: PanelBanner?
    var diskError = false
    var isConfirmingClear = false
    /// The question before deleting a tag or a collection.
    var isConfirmingRemoval = false

    /// Close the panel and return focus to the previous app.
    @ObservationIgnored var onClose: () -> Void = {}
    /// Save a text that the user edited in the preview and put on the pasteboard. The pasteboard monitor does not see our own copies.
    @ObservationIgnored var onSaveEdited: (ClipCapture) -> Void = { _ in }
    /// Put the content on the pasteboard.
    @ObservationIgnored var onWrite: (ClipCapture.Payload) -> PasteboardWriter.Outcome = { _ in .written }
    /// The item is on the pasteboard.
    @ObservationIgnored var onChoose: (PrimaryAction) -> Void = { _ in }
    /// Open the menu under the "Code", "More" or tag stop.
    @ObservationIgnored var onOpenFilterMenu: (FilterStop) -> Void = { _ in }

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
    @ObservationIgnored private let thumbnails = NSCache<NSString, CGImage>()
    @ObservationIgnored private var reloadNumber = 0
    @ObservationIgnored private var isLoadingMore = false
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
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
    var sections: [ClipSection] { ClipSection.split(list.items, now: now, calendar: calendar) }
    var primaryAction: PrimaryAction {
        .resolve(autoPaste: settings.autoPaste && canPaste, targetIsTerminal: targetIsTerminal)
    }
    var keyPlace: PanelKeyMap.Place {
        switch screens.last {
        case .preview: return .preview
        case .changeType, .settings, .organizer, .tagEditor, .collectionEditor: return .other
        case nil: break
        }
        switch content {
        case .firstRun, .openFailed, .accessDenied: return .other
        case .emptyHistory, .noMatches, .list: return .history(focus)
        }
    }

    // MARK: Opening

    func prepareForOpening(targetIsTerminal: Bool) async {
        AppIcons.forgetMissing()
        query = ClipQuery()
        selectedDays = nil
        screens = []
        openedItem = nil
        isConfirmingClear = false
        isConfirmingRemoval = false
        isAccessNoticeHidden = false
        isCalendarOpen = false
        focus = .search
        filterStop = .all
        self.targetIsTerminal = targetIsTerminal
        tick()
        await loadOrganizer()
        await reload(.initial)
    }

    func tick(_ date: Date = Date()) {
        now = date
        canPaste = isPasteAllowed()
        if screens.last == .settings { refreshLoginState() }
        if case .paused(let until?) = recording, until <= date { resume() }
    }

    func replaceRepository(_ repository: (any ClipRepository)?) async {
        self.repository = repository
        drafts = [:]
        await loadOrganizer()
        await reload(.initial)
    }

    /// A copy was saved in the background. The selection stays where it was.
    func historyChanged() async { await reload(.keep) }

    /// The text of an image or a file was read. It may match the search or have a password to hide.
    func foundTextChanged() async {
        await reload(.keep)
        if openedItem?.type.kind == .image { await refreshOpenedItem() }
    }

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
        query.filter = filter
        await reload(.initial)
    }

    func select(_ id: UUID) {
        copyProblem = nil
        selection = id
        focus = .list
    }

    private enum Reselection { case initial, keep, exact(UUID?) }

    private func reload(_ reselection: Reselection) async {
        guard let repository else { return }
        reloadNumber += 1
        let number = reloadNumber
        do {
            var limit = ClipList.pageSize
            if case .initial = reselection {
                copyProblem = nil
            } else {
                // Everything already loaded, and the selected row even if a new copy moved it down.
                limit = max(limit, list.items.count, (list.items.firstIndex { $0.id == selection } ?? 0) + 2)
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
        } catch {
            guard number == reloadNumber else { return }
            diskError = true
            return
        }
        let wanted: UUID? = switch reselection {
        case .initial: nil
        case .keep: selection
        case .exact(let id): id
        }
        selection = list.items.contains { $0.id == wanted }
            ? wanted
            : SelectionRules.initial(in: list.items, isSearching: !query.text.isEmpty)
        await loadLanguages()
        await loadDays()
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

    /// From the keyboard the calendar takes the focus, a click leaves it in the search field.
    func toggleCalendar(focusing: Bool = false) async {
        isCalendarOpen.toggle()
        guard isCalendarOpen else {
            if focus == .calendar { focus = .search }
            return
        }
        dayCursor = selectedDays?.end ?? today
        month = calendar.month(of: dayCursor)
        if focusing { focus = .calendar }
        firstMonth = calendar.month(of: (try? await history().firstCopyDate()) ?? today)
        await loadDays()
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
        filterStop = .all
        query.filter = .all
        await choose(nil)
    }

    // MARK: Item actions

    func perform(_ command: PanelCommand) async {
        switch command {
        case .focusSearch: focus = .search
        case .focusNext: moveFocus(1)
        case .focusPrevious: moveFocus(-1)
        case .move(let offset):
            copyProblem = nil
            if offset > 0, selection == list.items.last?.id { await loadMore() }
            selection = SelectionRules.moved(from: selection, by: offset, in: list.items)
        case .moveFilter(let offset):
            let stops = FilterStop.allCases
            let index = stops.firstIndex(of: filterStop)! + offset
            filterStop = stops[min(max(index, 0), stops.count - 1)]
        case .activateFilter:
            if let filter = filterStop.filter { await apply(filter) } else { onOpenFilterMenu(filterStop) }
        case .toggleCalendar: await toggleCalendar(focusing: true)
        case .moveDay(let offset, let extending): await moveDay(offset, extending: extending)
        case .chooseDay: await chooseDay(dayCursor)
        case .primary: if let id = targetID { await choose(id, primaryAction) }
        case .copy: if let id = targetID { await choose(id, .copy) }
        case .primaryForShortcut(let number):
            if let id = SelectionRules.item(forShortcut: number, in: list.items) { await choose(id, primaryAction) }
        case .togglePin: if let id = targetID { await togglePin(id) }
        case .preview: if let id = selection { await open(.preview(id)) }
        case .delete: if let id = selection { await delete(id) }
        case .escape: await escape()
        case .openSettings: await open(.settings)
        }
    }

    private func moveFocus(_ offset: Int) {
        let stops: [PanelFocus] = isCalendarOpen ? [.search, .filters, .calendar, .list] : [.search, .filters, .list]
        focus = stops[((stops.firstIndex(of: focus) ?? 0) + offset + stops.count) % stops.count]
    }

    /// The item that shortcuts act on: the previewed one or the one selected in the list.
    private var targetID: UUID? {
        if case .preview(let id) = screens.last { return id }
        return selection
    }

    /// The panel closes only after the content is really on the pasteboard.
    func choose(_ id: UUID, _ action: PrimaryAction) async {
        // The list shows the original, so only the preview uses the edited text.
        if screens.last == .preview(id), let item = openedItem, let draft = drafts[id] { return await chooseEdited(draft, of: item, action) }
        if await write(id, action, { try await self.history().payload(id) }) { try? await history().markUsed(id, at: Date()) }
    }

    // MARK: Editing in the preview

    /// Going back to the original by hand or by undo means that nothing is edited.
    func edit(_ text: String, of item: ClipItem) {
        guard let original = item.text else { return }
        drafts[item.id] = text.isExactly(original) ? nil : text
    }

    func resetEdit(of id: UUID) { drafts[id] = nil }

    /// The old item does not change. The edited text becomes a new one, unless recording is paused.
    private func chooseEdited(_ text: String, of item: ClipItem, _ action: PrimaryAction) async {
        guard !text.isEmpty, await write(item.id, action, { .text(text) }) else { return }
        drafts[item.id] = nil
        guard recording == .on else { return }
        onSaveEdited(ClipCapture(.text(text), sourceBundleID: Bundle.main.bundleIdentifier, sourceName: "Torbyna", hint: ClipSourceHint(edited: item.type), isConcealed: item.isConcealed))
    }

    /// Copies the text found in the image instead of the image.
    func copyImageText(_ item: ClipItem) async {
        guard let text = item.imageText else { return }
        if await write(item.id, .copy, { .text(text) }) { try? await history().markUsed(item.id, at: Date()) }
    }

    private func write(_ id: UUID, _ action: PrimaryAction, _ payload: () async throws -> ClipCapture.Payload) async -> Bool {
        selection = id
        copyProblem = nil
        do {
            switch onWrite(try await payload()) {
            case .written: break
            case .fileUnavailable: copyProblem = .fileUnavailable
            case .failed: copyProblem = .copyFailed
            }
        } catch ClipRepositoryError.imageUnavailable {
            copyProblem = .fileUnavailable
        } catch {
            copyProblem = .copyFailed
        }
        guard copyProblem == nil else { return false }
        onChoose(action)
        return true
    }

    func togglePin(_ id: UUID) async {
        await change {
            let item = try await self.history().item(id)
            try await self.history().setPinned(!item.isPinned, id: id, at: Date())
        }
        await reload(.keep)
        await refreshOpenedItem()
    }

    func delete(_ id: UUID) async {
        let next = id == selection ? SelectionRules.afterRemoving(id, from: list.items) : selection
        guard await change({ try await self.history().delete(id) }) else { return }
        drafts[id] = nil
        await reload(.exact(next))
        showList()
    }

    func setType(_ type: ClipType?, for id: UUID) async {
        guard await change({ try await self.history().setManualType(type, id: id) }) else { return }
        await reload(.keep)
        showList()
    }

    func clearHistory(includingKept: Bool) async {
        isConfirmingClear = false
        guard await change({ try await self.history().clear(includingKept: includingKept) }) else { return }
        drafts = [:]
        query = ClipQuery()
        selectedDays = nil
        filterStop = .all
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
        filterStop = .all
    }

    func setTag(_ tagID: UUID, _ isOn: Bool, for id: UUID) async {
        let next = SelectionRules.afterRemoving(id, from: list.items)
        guard await change({ try await self.history().setTag(tagID, isOn, itemID: id) }) else { return }
        let wasSelected = selection == id
        await reload(.keep)
        // The item may no longer match the filter.
        if wasSelected, selection != id, list.items.contains(where: { $0.id == next }) { selection = next }
        await refreshOpenedItem()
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
        isConfirmingRemoval = false
        guard await change(body) else { return }
        await loadOrganizer()
        await reload(.keep)
        await refreshOpenedItem()
        back()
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

    // MARK: Screens

    func open(_ screen: PanelScreen) async {
        guard screens.last != screen else { return }
        switch screen {
        case .preview(let id), .changeType(let id):
            guard let item = try? await history().item(id) else { return }
            if case .changeType = screen, !item.type.isChangeable { return }
            if case .preview = screen {
                hasSecrets = await checkSecrets(item)
                showsSecrets = false
            }
            openedItem = item
        case .collectionEditor: sources = (try? await history().sources()) ?? []
        case .organizer, .tagEditor: break
        case .settings:
            canPaste = isPasteAllowed()
            loginChangeFailed = false
            refreshLoginState()
        }
        screens.append(screen)
    }

    func back() {
        copyProblem = nil
        isConfirmingRemoval = false
        guard !screens.isEmpty else { return }
        screens.removeLast()
        if screens.isEmpty { showList() }
    }

    private func showList() {
        screens = []
        openedItem = nil
        focus = .list
    }

    private func refreshOpenedItem() async {
        guard let id = openedItem?.id else { return }
        let item = try? await history().item(id)
        // The text of an image may have been read while the preview is open.
        if let item { hasSecrets = await checkSecrets(item) }
        openedItem = item
    }

    /// A long text takes a while, so it is not checked on the main thread.
    private func checkSecrets(_ item: ClipItem) async -> Bool {
        guard item.hiddenAreas.isEmpty else { return true }
        let texts = [item.text, drafts[item.id], item.imageText].compactMap(\.self), isConcealed = item.isConcealed
        return await Task.detached { texts.contains { !SecretFinder.ranges(in: $0, isConcealed: isConcealed).isEmpty } }.value
    }

    private func escape() async {
        if isConfirmingClear {
            isConfirmingClear = false
            return
        }
        if isConfirmingRemoval {
            isConfirmingRemoval = false
            return
        }
        switch EscapeAction.resolve(hasScreen: !screens.isEmpty, hasCalendar: isCalendarOpen, queryText: query.text) {
        case .back: back()
        case .closeCalendar: await toggleCalendar()
        case .clearQuery: await search("")
        case .close: onClose()
        }
    }

    // MARK: Images

    func thumbnail(_ id: UUID, hiding areas: [ImageArea] = []) async -> CGImage? {
        let key = "\(id) \(areas.hashValue)" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let image = try? await history().thumbnail(id, maxPixelSize: 160), let hidden = await Self.hide(areas, in: image) else { return nil }
        thumbnails.setObject(hidden, forKey: key)
        return hidden
    }

    /// The image and the same image with the hidden parts.
    func previewImage(_ id: UUID, hiding areas: [ImageArea]) async -> (image: CGImage, hidden: CGImage)? {
        guard let image = try? await history().thumbnail(id, maxPixelSize: 2000), let hidden = await Self.hide(areas, in: image) else { return nil }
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

    func pause(_ option: PauseOption) { setRecording(.paused(until: option.end(from: Date()))) }
    func resume() { setRecording(.on) }
}
