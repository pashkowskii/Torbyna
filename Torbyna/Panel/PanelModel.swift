import AppKit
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
    var pictures = ShownPictures()

    var hasSecrets: Bool { hasSecrets(withStyles: true) }

    /// The plain text has no pictures.
    func hasSecrets(withStyles: Bool) -> Bool {
        if withStyles, case .text(_, let hidden) = formatting, !hidden.isEmpty || pictures.hasSecrets { return true }
        return !secrets.isEmpty || !item.hiddenAreas.isEmpty || item.filePictures.values.contains { !$0.isEmpty }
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

/// The pictures of a formatted text
struct ShownPictures: Equatable {
    /// By `FormattedText.Picture.key`
    var facts: [String: PictureFacts] = [:]
    /// Something was not looked for yet: a picture is on the internet, or it was not checked for passwords.
    var isIncomplete = false
    /// The text refers to pictures that are not downloaded.
    var hasMissing = false

    var hasSecrets: Bool { facts.values.contains { !$0.secretAreas.isEmpty } }
}

/// Several chosen items as the preview shows them.
struct ShownGroup {
    enum Result {
        case text(JoinedText, formatting: ShownItem.Formatting)
        case files([URL])
        case images
        /// Different kinds. No pasteboard can take them together.
        case mixed
    }

    /// In the order of the choice
    let items: [ClipItem]
    let separator: ClipSeparator
    let result: Result
    var pictures = ShownPictures()

    var ids: [UUID] { items.map(\.id) }
    var isAllPinned: Bool { items.allSatisfy(\.isPinned) }
    var isMixed: Bool { if case .mixed = result { true } else { false } }
    /// Something on the images or in the pictures among the files is blurred.
    var hasHiddenParts: Bool { items.contains { !$0.hiddenAreas.isEmpty || $0.filePictures.values.contains { !$0.isEmpty } } }
    /// Pasting keeps the formatting of at least one text.
    var hasFormats: Bool { if case .text(let joined, _) = result { joined.formats != nil } else { false } }
}

/// Panel state. Reads and changes the history only through `ClipRepository`.
@MainActor @Observable
final class PanelModel {
    private(set) var list = ClipList(items: [], historyIsEmpty: true)
    private(set) var query = ClipQuery()
    /// The words that the shown list was found by. They change together with it.
    private(set) var foundWords = FoundWords()
    private(set) var selection: UUID?
    /// Several items for one action. While it is empty, everything is about the selected item.
    private(set) var choice = ItemChoice()
    /// The user moved to the selected row, the panel did not select it by itself.
    @ObservationIgnored private var isSelectionOwn = false
    /// Texts edited in the preview and not used yet, by item. The items stay as they are. A moment later they get into the history too, see `saveDrafts`.
    private(set) var drafts: [UUID: String] = [:] {
        didSet {
            if !draftTypes.isEmpty { draftTypes = draftTypes.filter { drafts[$0.key] != nil } }
            if !styledBefore.isEmpty { styledBefore = styledBefore.filter { drafts[$0.key] != nil } }
            if !converted.isEmpty { converted = converted.filter { drafts[$0.key] != nil } }
            draftsChanged(Set(drafts.keys), Set(oldValue.keys))
        }
    }
    /// The same for texts that keep their styles. An item has at most one of the two.
    private(set) var styledDrafts: [UUID: FormattedDraft] = [:] {
        didSet {
            if !formattedFrom.isEmpty { formattedFrom = formattedFrom.filter { styledDrafts[$0.key] != nil } }
            draftsChanged(Set(styledDrafts.keys), Set(oldValue.keys))
        }
    }
    /// The changes that are not in the history yet, with the number of the last one. They stay here while they are being written.
    @ObservationIgnored private var unsavedDrafts: [UUID: Int] = [:]
    @ObservationIgnored private var lastDraftChange = 0
    @ObservationIgnored private var draftSaving: Task<Void, Never>?
    @ObservationIgnored var draftSavingTime = Duration.seconds(1)
    /// The row of styles, its menus and keys
    let styles = StyleControls()
    let search = TextSearch()
    /// The item that was opened at the found word of this search
    @ObservationIgnored private var wordShown: (id: UUID, query: String)?
    /// A text without formatting that is shown as a formatted one, because it has just got its first style
    private var firstStyled: UUID?
    /// "Changes reset" can be taken back for a moment.
    private(set) var resetChanges: ResetChanges?
    @ObservationIgnored private var resetTask: Task<Void, Never>?
    /// A part was just copied as Markdown. The panel stays open, so a note says it for a moment. New for every copy.
    private(set) var copiedPart: UUID?
    @ObservationIgnored private var copiedPartTask: Task<Void, Never>?

    struct ResetChanges {
        let id: UUID
        fileprivate let plain: String?, type: ClipType?, styled: FormattedDraft?, cursor: NSRange?, inserted: ItemDraft.Inserted?, pictures: [String: PictureFacts]?
    }
    /// What came into the changes of an item from other items, and the pictures of those
    private var inserted: [UUID: ItemDraft.Inserted] = [:]
    private var insertedPictures: [UUID: [String: PictureFacts]] = [:]
    /// What a draft was before the user typed in its plain text. ⌘Z brings the styles back.
    @ObservationIgnored private var styledBefore: [UUID: FormattedDraft] = [:]
    /// The plain text of a formatted one before and after ⌘J. Another view shows the result, and it needs a first step for ⌘Z.
    @ObservationIgnored private var converted: [UUID: (before: String, after: String)] = [:]
    /// The text with the signs of Markdown that ⌘J made a formatted one of. ⌘Z brings it back.
    @ObservationIgnored private var formattedFrom: [UUID: String] = [:]
    /// Where the cursor was in formatted texts
    @ObservationIgnored private(set) var cursors: [UUID: NSRange] = [:]
    /// How to show a draft that became something else than its item, for example JSON out of Base64.
    private(set) var draftTypes: [UUID: ClipType] = [:]
    /// What the text in the preview can be turned into. While typing it is found a moment later.
    private var conversion: (id: UUID, kind: TextConversion?)?
    @ObservationIgnored private var isConverting = false
    /// A large text takes a few seconds.
    private(set) var isConvertingLong = false
    /// What the preview shows. It follows the selection a moment later.
    private(set) var shown: ShownItem?
    /// The same for several chosen items. It has priority over `shown`.
    private(set) var shownGroup: ShownGroup?
    /// How large the copied files in the preview are now. A file that is still being counted is not here.
    private(set) var fileSizes: [URL: FileSize] = [:]
    /// The button "Passwords" in the preview. Another selection hides everything again.
    var showsSecrets = false
    /// The languages and formats that the history has. The "Code" menu shows only them.
    private(set) var languages: Set<ClipLanguage> = []
    /// `nil` while the panel shows the history.
    private(set) var settingsSection: SettingsSection? { didSet { failedChange = nil } }
    private(set) var editor: PanelEditor? { didSet { failedChange = nil } }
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
    /// The enlarged picture of a formatted text. `nil` if it is the image of the item.
    private(set) var enlargedPicture: String?
    /// The enlarged one of several images or a picture among copied files.
    private(set) var enlargedTile: ImageTile?
    /// The editor has the whole panel. The text view is the same as in the column.
    var isWholePanel: Bool { wantsWholePanel && showsStyleRow }
    private var wantsWholePanel = false
    /// The block grows only when the user asks for it, not while the panel is opening.
    @ObservationIgnored private var asksForWholePanel = false
    /// Every step of the way breaks all lines again, which takes too long in a long text.
    var movesWholePanel: Bool { asksForWholePanel && (shown?.text.utf8.count ?? 0) < 20_000 }
    /// Where the user left the whole panel to copy something else. The next opening goes back there.
    @ObservationIgnored private var leftWholePanel: (id: UUID, at: Date, place: TextReturn?)?
    @ObservationIgnored var wholePanelReturnTime: TimeInterval = 10 * 60
    /// The content is on the pasteboard, so the panel closes for good.
    @ObservationIgnored private var hasChosen = false
    /// The content that is on its way to the pasteboard
    @ObservationIgnored private var choosing: Task<Void, Never>?
    /// The panel opened on the whole panel by itself.
    @ObservationIgnored private(set) var hasReturned = false
    /// What the text view has to bring back after such an opening
    private(set) var textReturn: TextReturn?
    /// The user asked for the pictures of these texts.
    private(set) var picturesAsked: (ids: [UUID], isLoading: Bool)?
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
    /// The deleted items that can still be brought back.
    private(set) var deletedItems: Set<UUID> = []
    /// Grows together with the list that lost its deleted row. Only then the rows move smoothly.
    private(set) var removedRows = 0
    private(set) var recording: RecordingState
    private(set) var now = Date()
    private(set) var targetIsTerminal = false
    private(set) var canPaste = false
    private(set) var loginState = LoginItemState.off
    private(set) var loginChangeFailed = false

    var focus = PanelFocus.search {
        didSet {
            if wantsWholePanel, !isEditing { leaveWholePanel() }
            if search.isOpen, !isEditing { search.forget() }
        }
    }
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
    /// Why the history did not open. `nil` for a reason that the user can do nothing about.
    var openingError: ClipRepositoryError?
    var isKeyUnavailable: Bool { openingError == .keyUnavailable }
    /// macOS does not allow reading the pasteboard.
    var accessDenied = false
    /// The user went from the explanation to the history. It is shown again at the next opening.
    var isAccessNoticeHidden = false
    /// Why the chosen item was not copied.
    var copyProblem: PanelBanner?
    var diskError = false
    /// Some copies could not be written. Goes away by itself when they are.
    var hasUnsavedCopies = false
    /// The list on the screen is an old one, because the new one could not be read.
    private var hasReadFailed = false
    /// What the settings or an editor could not write. It is said there: the banners are only in the list.
    private(set) var failedChange: FailedChange?
    enum FailedChange { case saving, deletion }

    /// Save what was copied right before the opening. The pasteboard is checked only a few times a second.
    @ObservationIgnored var onOpening: () async -> Void = {}
    /// Close the panel and return focus to the previous app.
    @ObservationIgnored var onClose: () -> Void = {}
    /// A new copy is in the list.
    @ObservationIgnored var onHistoryChange: () -> Void = {}
    /// Save a text that the user edited in the preview and put on the pasteboard. The pasteboard monitor does not see our own copies.
    /// Returns the new item, or `nil` if it was not saved.
    @ObservationIgnored var onSaveEdited: (ClipCapture) async -> UUID? = { _ in nil }
    /// Save an image that was inside a text and return its item, `nil` if it could not be saved.
    @ObservationIgnored var onSaveImage: (ClipCapture) async -> UUID? = { _ in nil }
    /// Put the content on the pasteboard.
    @ObservationIgnored var onWrite: (ClipCapture.Payload) async -> PasteboardWriter.Outcome = { _ in .written }
    @ObservationIgnored var onWriteImages: ([Data]) async -> PasteboardWriter.Outcome = { _ in .written }
    @ObservationIgnored var onWriteFormats: (ClipFormats) -> PasteboardWriter.Outcome = { _ in .written }
    /// Mark what was just put on the pasteboard as confidential.
    @ObservationIgnored var onConceal: () -> Void = {}
    /// The item is on the pasteboard.
    @ObservationIgnored var onChoose: (PrimaryAction) -> Void = { _ in }
    /// What the hint after copying says
    enum CopyHint { case copied, markdown }
    @ObservationIgnored private(set) var hint = CopyHint.copied
    /// The view of the formatted text in the preview. It knows what is selected.
    @ObservationIgnored weak var textView: FormattedTextView?
    @ObservationIgnored var pasteboard = NSPasteboard.general
    @ObservationIgnored var onOpenSectionMenu: (SectionMenu) -> Void = { _ in }
    /// Open the tags of the item in the preview.
    @ObservationIgnored var onOpenTags: () -> Void = {}
    /// Has the menu that a right click opens.
    @ObservationIgnored weak var selectedRow: RightClickCatcher.CatcherView?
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
    /// Some pictures among copied files have to be read again.
    @ObservationIgnored var onReadFiles: () -> Void = {}
    /// Look for the pictures of formatted texts: which texts, whether to download, whether to try again after a failure.
    @ObservationIgnored var onLoadPictures: ([UUID], Bool, Bool) async -> Void = { _, _, _ in }
    /// Open the database again or write the copies that were not saved.
    @ObservationIgnored var onRetry: () async -> Void = {}
    /// Save the recording state and skip what is already on the pasteboard.
    @ObservationIgnored var onRecordingChange: (RecordingState) -> Void = { _ in }

    /// `nil` means that the database did not open.
    private(set) var repository: (any ClipRepository)?
    @ObservationIgnored private var lastImage: (key: HiddenImage, images: (image: CGImage, hidden: CGImage))?
    /// Those of the rows, about 0.1 MB each
    @ObservationIgnored private let thumbnails = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 50_000_000
        return cache
    }()
    /// Pictures of formatted texts in the size of the preview
    @ObservationIgnored private let pictures = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 150_000_000
        return cache
    }()
    /// The items whose files were compared with what is known about them since the opening.
    @ObservationIgnored private var checkedFiles: Set<UUID> = []
    @ObservationIgnored private var reloadNumber = 0
    /// What a search, a deletion or the opening is going to select when its list comes
    @ObservationIgnored private var nextSelection: Reselection?
    /// The commands that wait for it, in the order of their keys
    @ObservationIgnored private var waitingCommands: [CheckedContinuation<Bool, Never>] = []
    @ObservationIgnored private var isLoadingMore = false
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    /// The clock of the Mac. Only tests replace it.
    @ObservationIgnored var currentTime: () -> Date = { Date() }
    @ObservationIgnored private var deletionTask: Task<Void, Never>?
    /// How long a deleted item can be brought back.
    @ObservationIgnored var undoTime = Duration.seconds(5)
    @ObservationIgnored private var countsTask: Task<Void, Never>?
    @ObservationIgnored private var tagCountsTask: Task<Void, Never>?
    @ObservationIgnored private var shownNumber = 0
    @ObservationIgnored private var showTask: Task<Void, Never>?
    @ObservationIgnored private var isShowScheduled = false
    @ObservationIgnored private var sizeCount: (urls: [URL], task: Task<Void, Never>)?
    /// The check of a long text and the number of its preview.
    @ObservationIgnored private var longCheck: (number: Int, task: Task<Void, Never>)?
    @ObservationIgnored private var textCheck: TextCheck?
    @ObservationIgnored private var lastShow = ContinuousClock.now
    @ObservationIgnored let calendar: Calendar

    init(repository: (any ClipRepository)?, recording: RecordingState = .neverEnabled, calendar: Calendar = .current) {
        self.repository = repository
        self.recording = recording
        self.calendar = calendar
        styles.onFirstStyle = { [weak self] in self?.showStyles() ?? false }
        styles.hidesSecrets = { [weak self] in self?.hidesImageParts ?? true }
        styles.onLink = { [weak self] in self?.linkChanged($0) }
        search.l10n = { [weak self] in self?.l10n ?? L10n(.english) }
        search.onFocus = { [weak self] in self?.focus = $0 == .find ? .find : $0 == .replace ? .replace : .text }
    }

    // MARK: Derived state

    var l10n: L10n { L10n(settings.language) }
    var content: PanelContent {
        .resolve(recording: recording, openFailed: repository == nil, accessDenied: accessDenied && !isAccessNoticeHidden, list: list, query: query)
    }
    var banners: [PanelBanner] {
        [copyProblem, hasReadFailed ? .readFailed : nil].compactMap(\.self)
            + PanelContent.banners(recording: recording, diskError: diskError || hasUnsavedCopies, accessDenied: accessDenied && isAccessNoticeHidden)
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
        if styles.link != nil { return .link }
        if focus == .find || focus == .replace, picker == nil, !isImageEnlarged { return .find(isWholePanel: isWholePanel) }
        if picker != nil { return .picker }
        if isImageEnlarged { return isWholePanel ? .imageOverText : .image }
        if isWholePanel { return .wholePanel(canUndoReset: resetChanges != nil, isInRow: styles.cursor != nil) }
        switch content {
        case .firstRun, .openFailed, .accessDenied: return .other
        case .emptyHistory, .noMatches, .list: return .history(focus, hasQuery: !query.text.isEmpty, canUndoDeletion: !deletedItems.isEmpty, canUndoReset: resetChanges != nil, canStyle: showsStyleRow, isInRow: styles.cursor != nil)
        }
    }

    // MARK: Opening

    /// - Parameter isNarrow: the screen has no room for the whole panel, so the sidebar starts collapsed.
    func prepareForOpening(targetIsTerminal: Bool, isNarrow: Bool = false) async {
        await onOpening()
        await finishDeletion()
        forgetReset()
        AppIcons.forgetMissing()
        lastImage = nil
        pictures.removeAllObjects()
        checkedFiles = []
        stopCountingSizes()
        picturesAsked = nil
        choice.clear()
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
        isCalendarOpen = false
        isImageEnlarged = false
        picker = nil
        styles.forgetLink()
        focus = .search
        search.reset()
        sectionCursor = nil
        self.targetIsTerminal = targetIsTerminal
        hasChosen = false
        asksForWholePanel = false
        leaveWholePanel()
        tick()
        await loadOrganizer()
        await reload(.initial)
        // A copy that was saved meanwhile may have started the list again.
        _ = await selectionIsReady()
        await returnToWholePanel()
    }

    func tick(_ date: Date = Date()) {
        now = date
        canPaste = isPasteAllowed()
        if settingsSection != nil { refreshLoginState() }
        if case .paused(let until?) = recording, until <= date { resume() }
    }

    func replaceRepository(_ repository: (any ClipRepository)?) async {
        await finishDeletion()
        await saveDrafts()
        self.repository = repository
        forgetAllEdits()
        await loadDrafts()
        choice.clear()
        await loadOrganizer()
        await reload(.initial)
    }

    /// A copy was saved in the background. The selection stays where it was.
    func historyChanged() async {
        // The same content was copied again, so its item stays and cannot be undone.
        let deleted = deletedItems
        if !deleted.isEmpty, let waiting = await repository?.waitingDeletion(), deletedItems == deleted, waiting != deleted {
            if waiting.isEmpty { forgetDeletion() } else { deletedItems = waiting }
        }
        await reload(.keep)
        onHistoryChange()
    }

    /// The text of an image or a file was read. It may match the search or have a password to hide.
    func foundTextChanged() async { await reload(.keep) }

    /// Pictures of a formatted text were found, downloaded or checked. Only the preview knows about them.
    func picturesChanged(of id: UUID? = nil) async {
        let ids = shownGroup?.ids ?? shown.map { [$0.item.id] } ?? []
        if id.map(ids.contains) ?? !ids.isEmpty { await show() }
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
        // They were meant for what was typed before.
        dropWaitingCommands()
        nextSelection = .initial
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
        clearChoice()
        setSelection(id)
        isSelectionOwn = true
        focus = .list
    }

    // MARK: Several items

    /// What the actions are about.
    var chosenIDs: [UUID] { choice.isEmpty ? selection.map { [$0] } ?? [] : choice.ids }
    /// The only one of them. `nil` for several items.
    var current: UUID? { choice.isEmpty ? selection : choice.ids.count == 1 ? choice.ids[0] : nil }
    /// How many chosen items the list does not show. It may also have more items than it has loaded.
    var chosenOutside: Int {
        if list.hasMore, query == ClipQuery() { return 0 }
        let visible = Set(list.items.map(\.id))
        return choice.ids.count { !visible.contains($0) }
    }

    /// A click on a row with ⌘ or ⇧ held.
    func addToChoice(_ id: UUID, upTo isRange: Bool = false) {
        copyProblem = nil
        if isRange { choice.extend(from: selection ?? id, to: id, in: list.items) } else { choice.toggle(id, with: isSelectionOwn ? selection : nil) }
        choiceChanged(movingTo: id)
        focus = .list
    }

    private func extendChoice(by offset: Int) async {
        guard let start = selection, list.items.contains(where: { $0.id == start }) else { return }
        copyProblem = nil
        // After a search the first press takes the found item itself.
        if !choice.isEmpty, !choice.contains(start) {
            choice.endRange()
            choice.extend(from: start, to: start, in: list.items)
            return choiceChanged(movingTo: start)
        }
        if offset > 0, start == list.items.last?.id { await loadMore() }
        guard let next = SelectionRules.moved(from: start, by: offset, in: list.items) else { return }
        choice.extend(from: start, to: next, in: list.items)
        choiceChanged(movingTo: next)
    }

    private func choiceChanged(movingTo id: UUID) {
        _ = changeSelection(id)
        isSelectionOwn = true
        showsSecrets = false
        scheduleShow()
    }

    func reverseChoice() {
        choice.reverse()
        scheduleShow()
    }

    func setSeparator(_ separator: ClipSeparator) {
        settings.separator = separator
        scheduleShow()
    }

    func clearChoice() {
        guard !choice.isEmpty else { return }
        choice.clear()
        showsSecrets = false
        scheduleShow()
    }

    /// An action that is only about this item.
    private func selectOnly(_ id: UUID) {
        guard current != id else { return }
        clearChoice()
        setSelection(id)
    }

    private func showGroup(_ number: Int) async {
        var items: [ClipItem] = [], formats: [ClipFormats?] = [], edited = drafts
        for id in choice.ids {
            guard let item = try? await history().item(id) else { continue }
            if let draft = styledDrafts[id] {
                // It is pasted with its changes and its styles.
                let result = await draft.result()
                formats.append(draft.hasStyles ? result.formats : nil)
                edited[id] = result.text
            } else {
                formats.append(drafts[id] != nil || !item.hasFormats ? nil : try? await history().formats(id))
            }
            items.append(item)
            // The choice is another one now.
            guard number == shownNumber else { return }
        }
        guard number == shownNumber else { return }
        choice.keep(Set(items.map(\.id)))
        guard items.count > 1 else { return await show() }
        var group = await Self.group(items, formats, edited, settings.separator)
        if case .text(_, .text(let text, _)) = group.result { group.pictures = await pictures(of: text, in: items) }
        guard number == shownNumber else { return }
        (shown, shownGroup) = (nil, group)
        checkFiles(of: items)
        countSizes(of: items)
        findPictures(group.pictures, of: items)
    }

    private static func group(_ items: [ClipItem], _ formats: [ClipFormats?], _ drafts: [UUID: String], _ separator: ClipSeparator) async -> ShownGroup {
        let files = items.compactMap { if case .files(let urls) = $0.content { urls } else { nil } }
        if files.count == items.count { return ShownGroup(items: items, separator: separator, result: .files(files.flatMap(\.self))) }
        if items.allSatisfy({ $0.type.kind == .image }) { return ShownGroup(items: items, separator: separator, result: .images) }
        guard items.allSatisfy({ $0.text != nil }) else { return ShownGroup(items: items, separator: separator, result: .mixed) }
        let parts = zip(items, formats).map { item, formats in
            JoinedText.Part(drafts[item.id] ?? item.text ?? "", formats: formats, isCode: ClipPresentation(item.type).isMonospaced, isConcealed: item.isConcealed)
        }
        return await Task.detached {
            let joined = JoinedText(parts, separator: separator)
            let formatting: ShownItem.Formatting = switch joined.reading() {
            case .plain: .none
            case .tooLarge: .tooLarge
            // Pieces of code keep the look of code.
            case .formatted(let text) where parts.allSatisfy(\.isCode) && !text.isDocument: .none
            case .formatted(let text): .text(text, secrets: text.secrets(knownIn: joined.text, at: joined.secrets, isConcealed: false))
            }
            return ShownGroup(items: items, separator: separator, result: .text(joined, formatting: formatting))
        }.value
    }

    /// All chosen items as one content. They stay as they are, and the result is not a new item.
    private func putGroup(_ action: PrimaryAction, isPlain: Bool = false) async {
        await waitForPreview()
        guard let group = shownGroup, group.ids == choice.ids else { return }
        let isWritten: Bool, isConcealed = group.items.contains(where: isConcealed)
        switch group.result {
        case .mixed: return
        case .files(let urls): isWritten = await write(action, isConcealed: isConcealed) { [.files(urls)] }
        case .images:
            isWritten = await write(action, isConcealed: isConcealed) {
                var images: [ClipCapture.Payload] = []
                for id in group.ids { images.append(try await history().payload(id)) }
                return images
            }
        case .text(let joined, _):
            guard !joined.text.isEmpty else { return }
            isWritten = await write(action, isConcealed: isConcealed, formats: isPlain ? nil : joined.formats) { [.text(joined.text)] }
        }
        if isWritten { try? await history().markUsed(group.ids, at: Date()) }
    }

    private func setSelection(_ id: UUID?) {
        guard changeSelection(id) else { return }
        scheduleShow()
    }

    /// Whether the selection is another one now.
    private func changeSelection(_ id: UUID?) -> Bool {
        guard id != selection else { return false }
        selection = id
        isSelectionOwn = false
        showsSecrets = false
        // The cursor never gets into the text of another item by itself.
        if [.text, .link, .find, .replace].contains(focus) { focus = .list }
        styles.forgetLink()
        if focusUnderOverlay == .text { focusUnderOverlay = .list }
        if focusInHistory == .text { focusInHistory = .list }
        // The item of the picker or the enlarged image is gone.
        closePicker()
        isImageEnlarged = false
        leaveWholePanel()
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
        if choice.ids.count > 1 { return await showGroup(number) }
        guard let id = current, let item = try? await history().item(id) else {
            if number == shownNumber { (shown, shownGroup) = (nil, nil) }
            return
        }
        guard number == shownNumber else { return }
        let text = drafts[id] ?? item.text ?? item.imageText ?? ""
        // Code from an editor keeps the colors of its syntax. A page with code in it is a document.
        let formats = item.hasFormats && [.text, .code].contains(item.type.kind) ? try? await history().formats(id) : nil
        guard number == shownNumber else { return }
        let isText = item.text != nil
        var secrets = shown?.secrets ?? []
        if shown?.item.id != id || shown?.item.isConcealed != item.isConcealed || shown?.text.isExactly(text) != true {
            // It is not checked on the main thread.
            let check = check(text, isText: isText, isConcealed: item.isConcealed, isRecognized: item.type.kind == .image || !item.filePictures.isEmpty, isMarkdown: shownType(of: item) == .code(.markdown))
            if text.utf8.count > Self.longText {
                // The panel opens without waiting, and meanwhile the preview does not show another item.
                if shown?.item.id != id { (shown, shownGroup) = (nil, nil) }
                longCheck = (number, Task {
                    let (secrets, found) = await check.value
                    guard number == shownNumber else { return }
                    conversion = (id, found)
                    finishShow(await makeShown(item, text, secrets, await Self.formatting(formats, of: item, secrets)), number)
                })
                return
            }
            let found = await check.value
            guard number == shownNumber else { return }
            secrets = found.secrets
            conversion = (id, found.conversion)
        }
        finishShow(await makeShown(item, text, secrets, await Self.formatting(formats, of: item, drafts[id] == nil ? secrets : nil)), number)
    }

    /// What is looked for in a text before it is shown
    private struct TextCheck {
        let text: String, isText: Bool, isConcealed: Bool, isRecognized: Bool, isMarkdown: Bool
        let task: Task<(secrets: [NSRange], conversion: TextConversion?), Never>
    }

    /// Changes in the history load the item again, sometimes faster than a long text is checked. The check of the same text goes on then.
    private func check(_ text: String, isText: Bool, isConcealed: Bool, isRecognized: Bool, isMarkdown: Bool) -> Task<(secrets: [NSRange], conversion: TextConversion?), Never> {
        if let old = textCheck, (old.isText, old.isConcealed, old.isRecognized, old.isMarkdown) == (isText, isConcealed, isRecognized, isMarkdown), old.text.isExactly(text) { return old.task }
        let task = Task.detached {
            (secrets: SecretFinder.ranges(in: text, isConcealed: isConcealed, isRecognized: isRecognized), conversion: isText ? TextConversion.offered(for: text, isMarkdown: isMarkdown) : nil)
        }
        textCheck = TextCheck(text: text, isText: isText, isConcealed: isConcealed, isRecognized: isRecognized, isMarkdown: isMarkdown, task: task)
        return task
    }

    /// Changes are shown in what they were made in, also if the item has no formatting of its own.
    private func formatting(_ read: ShownItem.Formatting, of item: ClipItem) -> ShownItem.Formatting {
        guard let text = item.text else { return read }
        func shown(_ original: FormattedText) -> ShownItem.Formatting { .text(original, secrets: original.secrets(knownIn: text, at: [], isConcealed: item.isConcealed)) }
        if let draft = styledDrafts[item.id] ?? styledBefore[item.id] {
            if case .text(let formatted, _) = read, formatted == draft.original { return read }
            return shown(draft.original)
        }
        if firstStyled == item.id, isEditing, read == .none { return shown(.plain(text)) }
        if firstStyled != nil { firstStyled = nil }
        return read
    }

    private func makeShown(_ item: ClipItem, _ text: String, _ secrets: [NSRange], _ formatting: ShownItem.Formatting) async -> ShownItem {
        let formatting = self.formatting(formatting, of: item)
        var pictures = ShownPictures()
        if case .text(let formatted, _) = formatting { pictures = await self.pictures(of: formatted, in: [item]) }
        // After a restart only the changes are known.
        if let new = inserted[item.id], insertedPictures[item.id] == nil {
            var facts: [String: PictureFacts] = [:]
            for id in new.items { facts.merge(await knownPictures(of: id)) { first, _ in first } }
            insertedPictures[item.id] = facts
        }
        return ShownItem(item: item, text: text, secrets: secrets, formatting: formatting, pictures: pictures)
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

    /// The formats of the shown item. A text that was edited as a plain one has none.
    var formatting: ShownItem.Formatting {
        guard let shown, drafts[shown.item.id] == nil else { return .none }
        return shown.formatting
    }

    /// The cursor is in the text, also while the calendar, the type picker or a question is over it.
    var isEditing: Bool {
        switch focus {
        case .text, .link, .find, .replace: true
        case .picker, .calendar: focusUnderOverlay == .text
        case .elsewhere: focusInHistory == .text
        default: false
        }
    }

    /// The same view is for reading and for editing.
    var showsFormatting: Bool { if case .text = formatting { true } else { false } }

    /// Whether ⇧Enter leaves something out. While editing it is a new line.
    var offersPlain: Bool {
        if let shownGroup { return shownGroup.hasFormats }
        guard let item = shown?.item else { return false }
        guard item.text != nil, drafts[item.id] == nil, !isEditing else { return false }
        return styledDrafts[item.id]?.hasStyles ?? item.hasFormats
    }

    /// The row of styles takes the place of the header. Code, JSON, commands and Markdown as source have their own editor.
    var showsStyleRow: Bool { isEditing && canStyle }

    /// Whether the shown text gets the row as soon as the cursor is in it
    var canStyle: Bool { shownGroup == nil && shown?.item.text != nil && (showsFormatting || canGetStyles) }

    /// A plain text that may get its first style
    private var canGetStyles: Bool {
        guard let item = shown?.item, let text = item.text, item.type.kind == .text, formatting == .none, draftTypes[item.id] == nil else { return false }
        // The plain result of ⌘J. ⌘Z brings the styles back.
        if case .text = shown?.formatting { return false }
        return (drafts[item.id] ?? text).utf8.count <= FormattedText.mostLetters
    }

    /// Whether the shown text had no formatting before it got styles here
    var isPlainOriginal: Bool { shown.map { $0.item.id == firstStyled || !$0.item.hasFormats } ?? false }

    /// The plain text goes to the view that can show styles. Nothing is changed by that.
    private func showStyles() -> Bool {
        guard canGetStyles, let shown, let text = shown.item.text else { return false }
        let id = shown.item.id, original = FormattedText.plain(text)
        let changed = drafts[id].map { EditedText(EditedText(.plain($0)).paragraphs.map { .init($0.content, origin: nil) }) }
        guard (changed ?? EditedText(original)).fits else {
            NSSound.beep()
            return false
        }
        if let changed {
            styledDrafts[id] = makeDraft(changed, of: original, shown.item, isPlain: true)
            drafts[id] = nil
        }
        firstStyled = id
        textReturn = nil
        self.shown = ShownItem(item: shown.item, text: text, secrets: shown.secrets, formatting: formatting(.none, of: shown.item))
        return true
    }

    /// What ⌘Z gives in a view that shows only the result of ⌘J
    func textBeforeConversion(_ id: UUID) -> String? { converted[id].flatMap { drafts[id]?.isExactly($0.after) == true ? $0.before : nil } }

    /// The same in the other direction: what ⌘J made a formatted text of
    func textBeforeFormatting(_ id: UUID) -> EditedText? { formattedFrom[id].map { EditedText(.plain($0)) } }

    func isEdited(_ id: UUID) -> Bool { drafts[id] != nil || styledDrafts[id] != nil }

    /// The plain text of the item with its changes, if it has some
    func editedText(_ id: UUID) -> String? { drafts[id] ?? styledDrafts[id]?.plainText }

    /// The changes of the shown item that keep its styles
    var styledDraft: FormattedDraft? { shown.flatMap { styledDrafts[$0.item.id] } }

    /// The button "Done"
    func leaveText() {
        guard focus == .text else { return }
        focus = .list
        styles.disconnect()
    }

    private func finishShow(_ new: ShownItem, _ number: Int) {
        guard number == shownNumber else { return }
        if shown != new { shown = new }
        shownGroup = nil
        // The text is a source again and has its own editor.
        if wantsWholePanel, !showsStyleRow { leaveWholePanel() }
        checkFiles(of: [new.item])
        countSizes(of: [new.item])
        findPictures(new.pictures, of: [new.item])
    }

    /// Waits until the preview shows the selected item or all the chosen ones.
    func waitForPreview() async {
        while isShowScheduled { await showTask?.value }
        if choice.ids.count > 1 {
            // Another change may come while the items are loaded.
            while choice.ids.count > 1, shownGroup?.ids != choice.ids || shownGroup?.separator != settings.separator { await show() }
            return
        }
        guard shown?.item.id != current || shownGroup != nil else { return }
        if longCheck?.number != shownNumber { await show() }
        await longCheck?.task.value
    }

    func waitForCounts() async {
        await countsTask?.value
        await tagCountsTask?.value
    }

    private enum Reselection { case initial, keep, afterDeletion(UUID?), restored(Set<UUID>) }

    private func reload(_ new: Reselection) async {
        guard let repository else { return finishReload() }
        // A new copy or a text that was read may come before the list of a search. The first match has to be selected anyway.
        let reselection = if case .keep = new, let nextSelection { nextSelection } else { new }
        if case .keep = reselection {} else { nextSelection = reselection }
        reloadNumber += 1
        let number = reloadNumber, text = query.text
        do {
            var limit = ClipList.pageSize
            if case .initial = reselection {
                copyProblem = nil
                choice.endRange()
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
            hasReadFailed = false
            if case .afterDeletion = reselection { removedRows += 1 }
            let words = FoundWords(text)
            if foundWords != words { foundWords = words }
            // There is nothing to choose from any more.
            if list.historyIsEmpty { closeCalendar() }
        } catch {
            guard number == reloadNumber else { return }
            hasReadFailed = true
            // The rows do not follow the search now.
            return finishReload(false)
        }
        let wanted: UUID? = switch reselection {
        case .initial: nil
        case .keep: selection
        case .afterDeletion(let id): id
        // It may not match the search or the section any more.
        case .restored(let ids): list.items.first { ids.contains($0.id) }?.id ?? selection
        }
        // The text on the whole panel may be older than everything in the list.
        var isKept = false
        if case .keep = reselection, isWholePanel, let selection, !list.items.contains(where: { $0.id == selection }) { isKept = (try? await repository.item(selection)) != nil }
        guard number == reloadNumber else { return }
        _ = changeSelection(
            isKept || list.items.contains { $0.id == wanted } ? wanted : SelectionRules.initial(in: list.items, isSearching: !query.text.isEmpty)
        )
        if case .initial = reselection { isSelectionOwn = false }
        finishReload()
        loadCounts()
        await show()
        await loadLanguages()
        await loadDays()
    }

    private func finishReload(_ isDone: Bool = true) {
        nextSelection = nil
        dropWaitingCommands(isDone)
    }

    private func dropWaitingCommands(_ isDone: Bool = false) {
        let waiting = waitingCommands
        waitingCommands = []
        for command in waiting { command.resume(returning: isDone) }
    }

    /// Right after a letter the old row is still selected. `false` if the search failed or the user did something else meanwhile.
    private func selectionIsReady() async -> Bool {
        while nextSelection != nil {
            guard await withCheckedContinuation({ waitingCommands.append($0) }) else { return false }
        }
        return true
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
    func loadMore(_ limit: Int = ClipList.pageSize) async {
        guard let repository, list.hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let number = reloadNumber
        guard let page = try? await repository.list(query, after: list.items.last, limit: limit), number == reloadNumber else { return }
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
        search.close()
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

    /// What the next key depends on: the next letter must already have the style, belong to the field or come after the pasted text.
    /// `false` if the command can wait for its turn.
    func performNow(_ command: PanelCommand) -> Bool {
        switch command {
        case .style(let command): styles.perform(command)
        case .openLink: styles.openLink()
        case .lineBreak: styles.breakLine()
        case .leaveStyles: styles.leaveRow()
        case .pastePlain: NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
        default: return false
        }
        return true
    }

    func perform(_ command: PanelCommand) async {
        if performNow(command) { return }
        if command.needsSelection, await !selectionIsReady() { return }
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
            clearChoice()
            if offset > 0, selection == list.items.last?.id { await loadMore() }
            setSelection(SelectionRules.moved(from: selection, by: offset, in: list.items))
            isSelectionOwn = true
        case .moveToEnd(let offset):
            copyProblem = nil
            clearChoice()
            if offset > 0 { await loadMore(1000) }
            setSelection(offset > 0 ? list.items.last?.id : list.items.first?.id)
            isSelectionOwn = true
        case .openRowMenu: selectedRow?.openMenu()
        case .extendChoice(let offset): await extendChoice(by: offset)
        case .moveSection(let offset): await moveSection(offset)
        case .openSectionMenu:
            if focusedSection == .other { onOpenSectionMenu(.other) } else if focusedSection == .kind(.code) { onOpenSectionMenu(.languages) }
        case .space:
            if focus == .sections, focusedSection == .other { onOpenSectionMenu(.other) } else { toggleSidebar() }
        case .toggleSidebar: toggleSidebar()
        case .toggleCalendar: await toggleCalendar(focusing: true)
        case .moveDay(let offset, let extending): await moveDay(offset, extending: extending)
        case .chooseDay: await chooseDay(dayCursor)
        case .primary: await chooseCurrent(primaryAction)
        case .primaryPlain: await chooseCurrent(primaryAction, isPlain: true)
        case .copy: await chooseCurrent(.copy)
        case .primaryForShortcut(let number):
            if let id = SelectionRules.item(forShortcut: number, in: list.items) { await choose(id, primaryAction) }
        case .confirmMessage:
            switch content {
            case .openFailed: await retry()
            case .accessDenied: isAccessNoticeHidden = true
            // Turning the history on takes a deliberate click.
            default: break
            }
        case .togglePin: await togglePin(chosenIDs)
        case .openTags:
            await waitForPreview()
            if shown != nil || shownGroup != nil { onOpenTags() }
        case .copyOtherForm: await copyOtherForm()
        case .closeImage: closeImage()
        case .nothing, .style, .openLink, .lineBreak, .leaveStyles, .pastePlain: break
        case .convert: await convert()
        case .edit: if let id = current { await startEditing(id) }
        case .delete: await delete(chosenIDs)
        case .undoDeletion: await undoDeletion()
        case .undoReset: await bringBackChanges()
        case .enterStyles: styles.enterRow()
        case .moveStyle(let offset): styles.move(by: offset)
        case .pressStyle: styles.pressCursor()
        case .moveLink(let offset): styles.link?.move(by: offset)
        case .confirmLink: styles.confirmLink()
        case .openFind: openFind()
        case .stepFind(let offset): if search.isOpen { search.step(by: offset) } else { openFind() }
        case .confirmFind: if focus == .replace { search.replace() } else { search.step(by: 1) }
        case .switchFindField: focus = focus == .find ? .replace : .find
        case .toggleWholePanel: await toggleWholePanel()
        case .escape: await escape()
        case .hide: onClose()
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

    func chooseCurrent(_ action: PrimaryAction, isPlain: Bool = false) async {
        if let current { await choose(current, action, isPlain: isPlain) } else { await once { await self.putGroup(action, isPlain: isPlain) } }
    }

    /// The panel closes only after the content is really on the pasteboard.
    /// - Parameter isPlain: only the text, without the formatting it was copied with.
    func choose(_ id: UUID, _ action: PrimaryAction, isPlain: Bool = false) async { await once { await self.put(id, action, isPlain: isPlain) } }

    /// A second Enter while the content is still being read would paste it twice. Closing the panel gives it up.
    private func once(_ put: @escaping () async -> Void) async {
        guard choosing == nil else { return }
        let task = Task { await put() }
        choosing = task
        await task.value
        if choosing == task { choosing = nil }
    }

    /// Nothing that still waits is done later.
    private func giveUp() {
        dropWaitingCommands()
        choosing?.cancel()
        choosing = nil
    }

    private func put(_ id: UUID, _ action: PrimaryAction, isPlain: Bool) async {
        // An item with the mark "Edited" gives its changes, whichever way it is taken.
        if isEdited(id) { selectOnly(id) }
        if let draft = drafts[id] { return await putEdited(draft, of: id, action) }
        if let draft = styledDrafts[id] { return await putEdited(draft, of: id, action, isPlain: isPlain) }
        // Lost formats must not stop the text.
        let formats = isPlain ? nil : try? await history().formats(id)
        selectOnly(id)
        let isConcealed = (try? await history().item(id)).map(isConcealed) ?? false
        if await write(action, isConcealed: isConcealed, formats: formats, { [try await history().payload(id)] }) { try? await history().markUsed(id, at: Date()) }
    }

    // MARK: Editing in the preview

    /// Going back to the original by hand or by undo means that nothing is edited.
    func edit(_ text: String, of item: ClipItem) {
        textReturn = nil
        guard let original = item.text else { return }
        let id = item.id
        if let styled = styledDrafts[id] ?? styledBefore[id], styled.plainText.isExactly(text) {
            // Only the plain text was shown, or the typing in it was taken back.
            (styledDrafts[id], drafts[id]) = (styled, nil)
            return
        }
        if let styled = styledDrafts.removeValue(forKey: id) { styledBefore[id] = styled }
        drafts[id] = text.isExactly(original) ? nil : text
        noteChange(of: id)
        forgetReset()
    }

    /// The same for a text that keeps its styles
    func edit(_ text: EditedText, of item: ClipItem, _ original: FormattedText) {
        textReturn = nil
        let id = item.id
        if item.type.kind != .text, let source = formattedFrom[id], text.isSame(as: .plain(source)) {
            // ⌘J was taken back, so the source has its own editor again.
            styledDrafts[id] = nil
            drafts[id] = source.isExactly(item.text ?? "") ? nil : source
            showSource(of: id)
        } else if text.isSame(as: original) {
            styledDrafts[id] = nil
            if item.type.kind != .text, !original.hasStyles { showSource(of: id) }
            // Nothing else looks at it again: the changes that were looked at are gone.
            if !original.hasStyles, let text = item.text { Task { await findConversion(in: text, of: id) } }
        } else if let draft = styledDrafts[id] {
            draft.change(text)
            noteChange(of: id)
        } else {
            styledDrafts[id] = makeDraft(text, of: original, item, isPlain: firstStyled == id)
        }
        forgetReset()
    }

    private func showSource(of id: UUID) {
        guard let shown, shown.item.id == id else { return }
        self.shown = ShownItem(item: shown.item, text: shown.text, secrets: shown.secrets)
        if !showsStyleRow { leaveWholePanel() }
        // The item may have a formatting of its own.
        scheduleShow()
    }

    /// - Parameter isPlain: the item had no formatting that can be seen.
    private func makeDraft(_ text: EditedText, of original: FormattedText, _ item: ClipItem, isPlain: Bool) -> FormattedDraft {
        let id = item.id, plain = isPlain ? item.text : nil, repository = repository
        let draft = FormattedDraft(text, of: original, isConcealed: isConcealed(item), hasSecrets: shown?.item.id == id && shown?.hasSecrets == true, byteCount: item.text?.utf8.count ?? 0) {
            if let plain { EditedCopy(plain: plain) } else { EditedCopy((try? await repository?.formats(id)) ?? .empty, shown: original) }
        }
        draft.onRest = { [weak self] in await self?.findConversion(in: $0, of: id) }
        return draft
    }

    func rememberCursor(_ range: NSRange, of id: UUID) { cursors[id] = range }

    private func forgetEdit(of id: UUID) {
        (drafts[id], styledDrafts[id]) = (nil, nil)
        forgetInserted(id)
    }
    /// Pinned and tagged items stay after the history is cleared, and their changes stay with them.
    private func forgetEditsOfMissingItems() async {
        forgetReset()
        for id in Set(drafts.keys).union(styledDrafts.keys) {
            do { _ = try await history().item(id) } catch ClipRepositoryError.itemNotFound { forgetEdit(of: id) } catch {}
        }
    }
    private func forgetInserted(_ id: UUID) { if inserted[id] != nil { (inserted[id], insertedPictures[id]) = (nil, nil) } }
    private func forgetAllEdits() {
        (drafts, styledDrafts, cursors) = ([:], [:], [:])
        (inserted, insertedPictures) = ([:], [:])
        firstStyled = nil
        forgetReset()
        // They belong to the history that was open before.
        draftSaving?.cancel()
        unsavedDrafts = [:]
    }

    // MARK: Unfinished changes in the history

    private func draftsChanged(_ new: Set<UUID>, _ old: Set<UUID>) {
        guard new != old else { return }
        // The limits of the history wait for the changes.
        Task { await repository?.keep(Set(drafts.keys).union(styledDrafts.keys)) }
        new.symmetricDifference(old).forEach(noteChange)
    }

    private func noteChange(of id: UUID) {
        lastDraftChange += 1
        unsavedDrafts[id] = lastDraftChange
        draftSaving?.cancel()
        draftSaving = Task { [weak self, draftSavingTime] in
            try? await Task.sleep(for: draftSavingTime)
            guard !Task.isCancelled, let self else { return }
            // From here on nothing cancels it, a cancelled writing would look like a failed disk.
            self.draftSaving = nil
            await saveDrafts()
        }
    }

    private func savedForm(of id: UUID) -> ItemDraft? {
        if let text = drafts[id] { return ItemDraft(.plain(text, type: draftTypes[id]), cursor: cursors[id], inserted: inserted[id]) }
        return styledDrafts[id].map { ItemDraft(.styled($0.text, original: $0.original), cursor: cursors[id], inserted: inserted[id]) }
    }

    /// The changes that still have to be written.
    func takeUnsavedDrafts() -> [UUID: ItemDraft?] {
        draftSaving?.cancel()
        return Dictionary(uniqueKeysWithValues: unsavedDrafts.keys.map { ($0, savedForm(of: $0)) })
    }

    /// A moment after the last key, when the panel closes and when the app quits. On an error the changes stay in memory and are written next time.
    func saveDrafts() async {
        guard let repository, !unsavedDrafts.isEmpty else { return }
        let new = takeUnsavedDrafts(), written = unsavedDrafts
        do {
            try await repository.saveDrafts(new, at: Date())
            // What was changed meanwhile has to be written again.
            unsavedDrafts = unsavedDrafts.filter { written[$0.key] != $0.value }
        } catch {
            // The banner is in the list. The next failure does not take the user away again.
            if !diskError { leaveWholePanel() }
            diskError = true
        }
    }

    private func loadDrafts() async {
        guard let repository, let saved = try? await repository.drafts(), !saved.isEmpty else { return }
        for (id, draft) in saved {
            guard let item = try? await repository.item(id), self.repository != nil else { continue }
            if let cursor = draft.cursor { cursors[id] = cursor }
            if let new = draft.inserted { inserted[id] = new }
            switch draft.content {
            case .plain(let text, let type):
                drafts[id] = text
                if let type { draftTypes[id] = type }
            case .styled(let text, let original):
                styledDrafts[id] = makeDraft(text, of: original, item, isPlain: !EditedText(original).isStyled)
            }
        }
        // They have just come from there.
        draftSaving?.cancel()
        unsavedDrafts = [:]
    }

    // MARK: Reset

    /// The button "Reset". There may be a lot of work in the changes, so they can be brought back for some time.
    func resetEdit(of id: UUID) {
        guard isEdited(id) else { return }
        let old = ResetChanges(id: id, plain: drafts[id], type: draftTypes[id], styled: styledDrafts[id], cursor: cursors[id], inserted: inserted[id], pictures: insertedPictures[id])
        forgetReset()
        forgetEdit(of: id)
        firstStyled = nil
        resetChanges = old
        resetTask = Task { [weak self, undoTime] in
            try? await Task.sleep(for: undoTime)
            if !Task.isCancelled { self?.forgetReset() }
        }
        Task {
            // Only one such note is there at a time.
            await finishDeletion()
            await show()
        }
    }

    func bringBackChanges() async {
        guard let old = resetChanges else { return }
        forgetReset()
        // The item may be gone meanwhile.
        guard (try? await history().item(old.id)) != nil, !isEdited(old.id) else { return }
        (inserted[old.id], insertedPictures[old.id]) = (old.inserted, old.pictures)
        if let styled = old.styled { styledDrafts[old.id] = styled } else if let plain = old.plain {
            drafts[old.id] = plain
            if let type = old.type { draftTypes[old.id] = type }
        }
        cursors[old.id] = old.cursor
        await show()
    }

    private func forgetReset() {
        resetTask?.cancel()
        resetTask = nil
        if resetChanges != nil { resetChanges = nil }
    }

    // MARK: JSON and Base64

    /// What the button under the text offers. An image can only be saved as a new item, so there is none while nothing is saved.
    var offeredConversion: TextConversion? {
        guard let conversion, conversion.id == shown?.item.id, conversion.kind != .decodeImage || recording == .on else { return nil }
        // The signs in a text with styles are only letters.
        return conversion.kind == .formatMarkdown && isStyled ? nil : conversion.kind
    }

    /// Whether what the preview shows has some style
    var isStyled: Bool {
        if case .text(_, .text(let text, _))? = shownGroup?.result { return text.hasStyles }
        guard shownGroup == nil, case .text(let text, _) = formatting else { return false }
        return styledDraft?.hasStyles ?? text.hasStyles
    }

    /// The type that the text in the preview is shown as.
    func shownType(of item: ClipItem) -> ClipType { draftTypes[item.id] ?? item.type }

    /// The text was typed or taken back, so something else may be possible with it.
    func findConversion(in text: String, of id: UUID) async {
        let isMarkdown = shown.map { $0.item.id == id && shownType(of: $0.item) == .code(.markdown) } ?? false
        let found = await Task.detached { TextConversion.offered(for: text, isMarkdown: isMarkdown) }.value
        if !Task.isCancelled, shown?.item.id == id { conversion = (id, found) }
    }

    /// The result is an edit, so the item stays as it is. An image becomes a new item.
    func convert() async {
        guard !isConverting else { return }
        isConverting = true
        let wait = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { isConvertingLong = true }
        }
        defer {
            wait.cancel()
            (isConverting, isConvertingLong) = (false, false)
        }
        await waitForPreview()
        guard shownGroup == nil, let shown, let original = shown.item.text else { return }
        let item = shown.item, id = item.id, text = editedText(id) ?? original, savesImages = recording == .on, isMarkdown = shownType(of: item) == .code(.markdown)
        let work = await Task.detached { () -> (result: TextConversion.Result, secrets: [NSRange], next: TextConversion?)? in
            guard let kind = TextConversion.offered(for: text, isMarkdown: isMarkdown), kind != .decodeImage || savesImages, let result = kind.result(of: text) else { return nil }
            guard case .text(let new, _) = result else { return (result, [], nil) }
            return (result, SecretFinder.ranges(in: new, isConcealed: item.isConcealed), TextConversion.offered(for: new))
        }.value
        // The user may have typed or gone to another item meanwhile.
        guard let work, let now = self.shown, now.item.id == id, (editedText(id) ?? original).isExactly(text) else { return }
        switch work.result {
        case .styled(let new):
            guard !isStyled else { return }
            format(now, original, from: text, as: new)
        case .text(let new, let isJSON):
            let hadStyles = showsFormatting
            // ⌘Z brings the styles back.
            if let styled = styledDrafts.removeValue(forKey: id) { styledBefore[id] = styled }
            drafts[id] = new.isExactly(original) ? nil : new
            if hadStyles, drafts[id] != nil { converted[id] = (text, new) }
            if isJSON, drafts[id] != nil { draftTypes[id] = ClipType(.json) }
            noteChange(of: id)
            forgetReset()
            conversion = (id, work.next)
            // The places of passwords come together with the text, so nothing is visible even for a moment.
            self.shown = ShownItem(item: now.item, text: new, secrets: work.secrets, formatting: now.formatting, pictures: now.pictures)
        case .image(let data):
            guard let new = await onSaveImage(ClipCapture(.image(data), sourceBundleID: Bundle.main.bundleIdentifier, sourceName: "Torbyna", isConcealed: item.isConcealed)) else {
                diskError = true
                return
            }
            await showSaved(new)
        }
    }

    /// ⌘J for Markdown. With the cursor in a formatted view it is one step among the others there.
    private func format(_ now: ShownItem, _ original: String, from source: String, as new: FormattedText) {
        let id = now.item.id
        if let isDone = styles.replaceAll(with: new, name: "Format Markdown") {
            if isDone { conversion = (id, nil) }
            return
        }
        guard let text = EditedText.new(new) else { return NSSound.beep() }
        styledDrafts[id] = makeDraft(text, of: .plain(original), now.item, isPlain: true)
        drafts[id] = nil
        formattedFrom[id] = source
        cursors[id] = nil
        if now.item.type.kind == .text { firstStyled = id }
        noteChange(of: id)
        forgetReset()
        conversion = (id, nil)
        shown = ShownItem(item: now.item, text: now.text, secrets: now.secrets, formatting: formatting(.none, of: now.item))
    }

    /// Selects a new item. The section or the search may not have it, then the whole history is shown.
    private func showSaved(_ id: UUID) async {
        await historyChanged()
        if !list.items.contains(where: { $0.id == id }) {
            (query, selectedDays) = (ClipQuery(), nil)
            await reload(.keep)
        }
        guard list.items.contains(where: { $0.id == id }) else { return }
        select(id)
    }

    /// Puts the cursor into the text of the item.
    func startEditing(_ id: UUID) async {
        selectOnly(id)
        await waitForPreview()
        guard shown?.item.id == id, shown?.item.text != nil else { return }
        // The calendar covers the text.
        closeCalendar()
        selectFoundWord(in: id)
        focus = .text
    }

    /// An item that was found by a search opens at the first found word. After that the cursor is where the user left it.
    private func selectFoundWord(in id: UUID) {
        guard !foundWords.isEmpty, focus != .text, let view = search.view, wordShown?.id != id || wordShown?.query != query.text else { return }
        wordShown = (id, query.text)
        guard let word = view.marks.first else { return }
        cursors[id] = word
        view.showFound(word)
    }

    // MARK: Content of another item

    /// A copy with a part of a confidential one is confidential.
    func isConcealed(_ item: ClipItem) -> Bool { item.isConcealed || inserted[item.id]?.isConcealed == true }

    /// Another item can go into the text that is edited now. Pictures need a text that can have them.
    func canInsert(_ item: ClipSummary) -> Bool {
        guard isEditing, shownGroup == nil, let shown, shown.item.id != item.id else { return false }
        return canStyle || item.type.kind != .image
    }

    /// Puts it at the cursor, the way ⌘V would do it. Files come as their names.
    func insertIntoText(_ id: UUID) async {
        guard isEditing, let target = shown?.item, target.id != id, let item = try? await history().item(id) else { return }
        var content = PastedContent.refused, facts: [String: PictureFacts] = [:]
        switch item.content {
        // The files themselves may be gone.
        case .files: content = .plain(item.fileURLs.map(\.lastPathComponent).joined(separator: "\n"))
        case .image:
            if canStyle, case .image(let data)? = try? await history().payload(id), let picture = await Task.detached(operation: { FormattedText.picture(data, name: nil) }).value {
                content = .styled(picture)
                for (key, own) in picture.embedded { facts[key] = PictureFacts(width: own.size.width, height: own.size.height, secretAreas: item.hiddenAreas) }
            }
        case .text(let text):
            content = .plain(text)
            if canStyle, item.hasFormats, case .text(let formatted, _) = await Self.formatting(try? await history().formats(id), of: item, nil) {
                content = .styled(formatted)
                facts = await knownPictures(of: id)
            }
        }
        guard isEditing, shown?.item.id == target.id, content != .refused else { return NSSound.beep() }
        var new = inserted[target.id] ?? .init(), known = insertedPictures[target.id] ?? [:]
        if !new.items.contains(id) { new.items.append(id) }
        new.isConcealed = new.isConcealed || item.isConcealed
        known.merge(facts) { first, _ in first }
        (inserted[target.id], insertedPictures[target.id]) = (new, known)
        // What is not blurred yet is never seen, not even for a moment.
        if new.isConcealed { showsSecrets = false }
        textView?.expect(known)
        focus = .text
        if styles.canInsert {
            guard styles.insert(content) else { return NSSound.beep() }
        } else if case .plain(let text) = content, let view = search.view {
            view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        if new.isConcealed {
            // The next drawing already comes without the letters.
            if let view = search.view { view.hide([NSRange(location: 0, length: view.string.utf16.count)]) }
            styledDrafts[target.id]?.conceal()
        }
        if isEdited(target.id) { noteChange(of: target.id) }
    }

    private func knownPictures(of id: UUID) async -> [String: PictureFacts] {
        guard let item = try? await history().item(id), item.hasFormats || item.type.kind == .image else { return [:] }
        if item.type.kind == .image {
            guard case .image(let data)? = try? await history().payload(id), let picture = FormattedText.picture(data, name: nil) else { return [:] }
            return picture.embedded.mapValues { PictureFacts(width: $0.size.width, height: $0.size.height, secretAreas: item.hiddenAreas) }
        }
        let facts = (try? await history().pictures(id)) ?? [:]
        return item.isConcealed ? facts.mapValues { PictureFacts(width: $0.width, height: $0.height, secretAreas: [.whole]) } : facts
    }

    /// The old item does not change. The edited text becomes a new one, unless recording is paused. Then the changes wait further.
    private func putEdited(_ text: String, of id: UUID, _ action: PrimaryAction) async {
        guard !text.isEmpty, let item = try? await history().item(id), await write(action, isConcealed: isConcealed(item), { [.text(text)] }) else { return }
        let capture = ClipCapture(.text(text), sourceBundleID: Bundle.main.bundleIdentifier, sourceName: "Torbyna", hint: ClipSourceHint(edited: item.type), isConcealed: isConcealed(item))
        guard recording == .on, await onSaveEdited(capture) != nil, drafts[id]?.isExactly(text) == true else { return }
        drafts[id] = nil
        forgetInserted(id)
    }

    /// - Parameter isPlain: paste only the text. The new item has the styles anyway.
    private func putEdited(_ draft: FormattedDraft, of id: UUID, _ action: PrimaryAction, isPlain: Bool) async {
        guard draft.hasLetters, let item = try? await history().item(id) else { return }
        let text = draft.text, isStyled = draft.hasStyles, result = await draft.result()
        guard await write(action, isConcealed: isConcealed(item), formats: isPlain || !isStyled ? nil : result.formats, { [.text(result.text)] }), recording == .on else { return }
        let capture = ClipCapture(.text(result.text), sourceBundleID: Bundle.main.bundleIdentifier, sourceName: "Torbyna", hint: isStyled ? nil : ClipSourceHint(edited: item.type), isConcealed: isConcealed(item), edit: isStyled ? .init(result.formats, sources: [id] + (inserted[id]?.items ?? [])) : nil)
        guard let new = await onSaveEdited(capture), styledDrafts[id] === draft, draft.text == text else { return }
        // The new item is the first one next time, and ⌘E returns to the same place.
        cursors[new] = cursors.removeValue(forKey: id)
        styledDrafts[id] = nil
        forgetInserted(id)
    }

    private func noteCopiedPart() {
        copiedPartTask?.cancel()
        copiedPart = UUID()
        copiedPartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.copiedPart = nil }
        }
    }

    /// ⇧⌘C: the text of an image or the Markdown of what is visible. Neither is a new item.
    private func copyOtherForm() async { await once { await self.putOtherForm() } }

    private func putOtherForm() async {
        await waitForPreview()
        if shownGroup == nil, let item = shown?.item, item.text == nil { return await putImageText(item) }
        guard isStyled else { return }
        let isConcealed = shownGroup?.items.contains(where: isConcealed) ?? shown.map { self.isConcealed($0.item) } ?? false
        // The panel stays open after copying a part.
        if focus == .text || focus == .preview, let part = textView?.selectedPart {
            guard await onWrite(.text(part.markdown)) == .written else { return copyProblem = .copyFailed }
            if isConcealed { onConceal() }
            return noteCopiedPart()
        }
        let markdown: String, ids: [UUID]
        if let shownGroup, case .text(_, .text(let text, _)) = shownGroup.result {
            (markdown, ids) = (text.markdown, shownGroup.ids)
        } else if let shown, case .text(let text, _) = formatting {
            (markdown, ids) = (styledDraft?.text.markdown ?? text.markdown, [shown.item.id])
        } else { return }
        hint = .markdown
        defer { hint = .copied }
        if await write(.copy, isConcealed: isConcealed, { [.text(markdown)] }) { try? await history().markUsed(ids, at: Date()) }
    }

    /// From the menu of a row, where nothing is selected in the text
    func copyMarkdown(of id: UUID) async {
        select(id)
        if focus == .text || focus == .preview { focus = .list }
        await copyOtherForm()
    }

    /// Copies the text found in the image instead of the image.
    func copyImageText(_ item: ClipItem) async { await once { await self.putImageText(item) } }

    private func putImageText(_ item: ClipItem) async {
        guard let text = item.imageText else { return }
        if await write(.copy, isConcealed: isConcealed(item), { [.text(text)] }) { try? await history().markUsed(item.id, at: Date()) }
    }

    /// - Parameter load: the content without formats. Only images can be several.
    private func write(_ action: PrimaryAction, isConcealed: Bool, formats: ClipFormats? = nil, _ load: () async throws -> [ClipCapture.Payload]) async -> Bool {
        var problem: PanelBanner?
        do {
            let payloads = formats == nil ? try await load() : []
            guard !Task.isCancelled else { return false }
            let outcome = if let formats { onWriteFormats(formats) } else if payloads.count == 1 { await onWrite(payloads[0]) } else {
                await onWriteImages(payloads.compactMap { if case .image(let data) = $0 { data } else { nil } })
            }
            switch outcome {
            case .written: if isConcealed { onConceal() }
            case .fileUnavailable: problem = .fileUnavailable
            case .failed: problem = .copyFailed
            case .cancelled: return false
            }
        } catch {
            guard !Task.isCancelled else { return false }
            problem = error as? ClipRepositoryError == .imageUnavailable ? .imageUnavailable : .copyFailed
        }
        copyProblem = problem
        guard problem == nil else {
            // The banner is in the list.
            isImageEnlarged = false
            leaveWholePanel()
            return false
        }
        hasChosen = true
        // The panel closes now, but the changes still have to be saved.
        choosing = nil
        onChoose(action)
        return true
    }

    func togglePin(_ id: UUID) async { await togglePin([id]) }

    /// Several items are unpinned only if all of them are pinned.
    func togglePin(_ ids: [UUID]) async {
        guard !ids.isEmpty else { return }
        await change {
            var isPinned = true
            for id in ids where isPinned { isPinned = try await self.history().item(id).isPinned }
            try await self.history().setPinned(!isPinned, ids: ids, at: Date())
        }
        await reload(.keep)
    }

    // MARK: Deleting

    func delete(_ id: UUID) async { await delete([id]) }

    /// The items disappear at once, but for some time they can be brought back together.
    func delete(_ ids: [UUID]) async {
        guard !ids.isEmpty else { return }
        let next = selection.map(ids.contains) == true ? SelectionRules.afterRemoving(Set(ids), from: list.items) : selection, previous = deletedItems
        // Its timer must not finish the new deletion.
        forgetDeletion()
        forgetReset()
        nextSelection = .afterDeletion(next)
        // This also finishes the deletion before it. If that fails, nothing new is deleted.
        guard await change({ try await self.history().deleteLater(ids) }) else {
            nextSelection = nil
            return await reload(.keep)
        }
        for id in previous { forgetEdit(of: id) }
        if !choice.isEmpty { choice.keep(Set(choice.ids).subtracting(ids)) }
        deletedItems = Set(ids)
        deletionTask = Task { [weak self, undoTime] in
            try? await Task.sleep(for: undoTime)
            if !Task.isCancelled { await self?.finishDeletion() }
        }
        await reload(.afterDeletion(next))
        showList()
    }

    func undoDeletion() async {
        let ids = deletedItems
        guard !ids.isEmpty else { return }
        forgetDeletion()
        clearChoice()
        await repository?.undoDeletion()
        await reload(.restored(ids))
    }

    /// When the time is over, the panel closes or the app quits.
    func finishDeletion() async {
        let ids = deletedItems
        guard !ids.isEmpty else { return }
        forgetDeletion()
        guard await change({ try await self.history().finishDeletion() }) else { return await reload(.keep) }
        for id in ids { forgetEdit(of: id) }
    }

    private func forgetDeletion() {
        deletionTask?.cancel()
        deletionTask = nil
        deletedItems = []
    }

    func setType(_ type: ClipType?, for id: UUID) async {
        let isSaved = await change { try await self.history().setManualType(type, id: id) }
        // A banner in the list says that it was not saved.
        closePicker()
        if isSaved { await reload(.keep) }
    }

    // MARK: Type picker

    func openPicker(_ id: UUID) async {
        selectOnly(id)
        await waitForPreview()
        guard picker == nil, let item = shown?.item, item.id == id, item.type.isChangeable else { return }
        closeCalendar()
        search.close()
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
        guard await change(noting: .deletion, { try await self.history().clear(includingKept: includingKept) }) else { return await reload(.keep) }
        if includingKept { forgetAllEdits() } else { await forgetEditsOfMissingItems() }
        choice.clear()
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

    func setTag(_ tagID: UUID, _ isOn: Bool, for id: UUID) async { await setTag(tagID, isOn, for: [id]) }

    func setTag(_ tagID: UUID, _ isOn: Bool, for ids: [UUID]) async {
        let next = SelectionRules.afterRemoving(Set(ids), from: list.items), old = selection
        guard await change({ try await self.history().setTag(tagID, isOn, itemIDs: ids) }) else { return }
        await reload(.keep)
        // The item may no longer match the filter.
        if let old, ids.contains(old), selection != old, list.items.contains(where: { $0.id == next }) { setSelection(next) }
    }

    /// Saves a new or a changed tag and puts it on the items that it was made for.
    func save(_ tag: ClipTag, for ids: [UUID] = []) async {
        await organize {
            try await self.history().saveTag(tag)
            if !ids.isEmpty { try await self.history().setTag(tag.id, true, itemIDs: ids) }
        }
    }

    func save(_ collection: ClipCollection) async { await organize { try await self.history().saveCollection(collection) } }
    func deleteTag(_ id: UUID) async { await organize(.deletion) { try await self.history().deleteTag(id) } }
    func deleteCollection(_ id: UUID) async { await organize(.deletion) { try await self.history().deleteCollection(id) } }

    /// Changes tags or collections and closes the editor.
    private func organize(_ kind: FailedChange = .saving, _ body: () async throws -> Void) async {
        guard await change(noting: kind, body) else { return cancelQuestion() }
        await loadOrganizer()
        await reload(.keep)
        question = nil
        editor = nil
        returnFocus()
    }

    /// - Parameter kind: for a change that was asked for in the settings or in an editor
    @discardableResult
    private func change(noting kind: FailedChange? = nil, _ body: () async throws -> Void) async -> Bool {
        if kind != nil { failedChange = nil }
        do {
            try await body()
            return true
        } catch ClipRepositoryError.itemNotFound, ClipRepositoryError.invalidName {
            return false
        } catch {
            if let kind, editor != nil || settingsSection != nil { failedChange = kind } else { diskError = true }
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
        case .lowerLimits(let limits, _):
            cancelQuestion()
            settings.limits = limits
            _ = await change(noting: .deletion) { try await self.history().enforce(limits, at: Date()) }
            await historyChanged()
        }
    }

    /// A lower limit deletes older items for good, so it asks first if there are any.
    func changeLimits(_ new: RetentionLimits) async {
        let now = Date(), old = settings.limits
        let count = (try? await history().count(over: new, at: now)) ?? 0, before = (try? await history().count(over: old, at: now)) ?? 0
        if count > before { ask(.lowerLimits(new, count: count)) } else { settings.limits = new }
    }

    /// The columns give the focus away until everything on top of them is closed.
    private func takeFocus() {
        styles.closeLink()
        search.close()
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
        giveUp()
        switch EscapeAction.resolve(
            hasQuestion: question != nil, hasEditor: editor != nil, hasSettings: settingsSection != nil, hasLink: styles.link != nil, hasPicker: picker != nil,
            hasImage: isImageEnlarged, hasLine: styles.hasChosenLine, hasFind: search.isOpen, hasWholePanel: isWholePanel, isEditing: focus == .text, hasCalendar: isCalendarOpen, hasChoice: !choice.isEmpty, queryText: query.text
        ) {
        case .cancelQuestion: cancelQuestion()
        case .closeEditor: closeEditor()
        case .closeSettings: closeSettings()
        case .closeLink: styles.closeLink()
        case .closePicker: closePicker()
        case .closeImage: closeImage()
        case .forgetLine: styles.forgetChosenLine()
        case .closeFind: search.close()
        case .closeWholePanel: await closeWholePanel()
        case .leaveText: leaveText()
        case .closeCalendar: closeCalendar()
        case .clearChoice: clearChoice()
        case .clearQuery: await search("")
        case .close: onClose()
        }
    }

    /// Only in a text that the user edits
    func openFind() {
        guard isEditing else { return }
        styles.closeLink()
        styles.leaveRow()
        closeCalendar()
        search.open()
    }

    // MARK: The whole panel

    /// ⌃⌘F, the round button and "To Column". The cursor stays in the text in both directions.
    func toggleWholePanel() async {
        // An old item may be only in the preview after a return, and the columns would show another one soon.
        asksForWholePanel = true
        if isWholePanel { return list.items.contains { $0.id == selection } ? leaveWholePanel() : await closeWholePanel() }
        guard let id = current else { return }
        await openWholePanel(id)
    }

    /// Only the shown item is known exactly.
    func offersWholePanel(_ item: ClipSummary) -> Bool { shown?.item.id == item.id && shownGroup == nil ? canStyle : item.type.kind == .text }

    /// Also from the menu of a row. Texts without the row of styles have no whole panel.
    func openWholePanel(_ id: UUID) async {
        selectOnly(id)
        await waitForPreview()
        guard shown?.item.id == id, canStyle else { return }
        await startEditing(id)
        guard showsStyleRow else { return }
        closePicker()
        styles.leaveRow()
        asksForWholePanel = true
        wantsWholePanel = true
    }

    /// Esc. After a return the columns look as at a usual opening, and the changes wait in their item.
    func closeWholePanel() async {
        guard isWholePanel else { return }
        asksForWholePanel = true
        guard hasReturned else { return leaveWholePanel() }
        leaveWholePanel()
        styles.disconnect()
        focus = .search
        await reload(.initial)
    }

    private func leaveWholePanel() {
        hasReturned = false
        if wantsWholePanel { wantsWholePanel = false }
        if textReturn != nil { textReturn = nil }
    }

    /// The panel is closing. The shortcut, a click outside and another app leave the whole panel only for a while.
    func panelClosed() {
        giveUp()
        leftWholePanel = isWholePanel && !hasChosen ? selection.map { ($0, Date(), styles.textReturn) } : nil
    }

    private func returnToWholePanel() async {
        guard let left = leftWholePanel else { return }
        leftWholePanel = nil
        guard Date().timeIntervalSince(left.at) < wholePanelReturnTime, (try? await history().item(left.id)) != nil else { return }
        if changeSelection(left.id) { await show() }
        await waitForPreview()
        guard selection == left.id, shown?.item.id == left.id, canStyle else { return }
        focus = .text
        (wantsWholePanel, hasReturned, textReturn) = (true, true, left.place)
    }

    // MARK: Images

    /// Whether the passwords on the image are blurred.
    var hidesImageParts: Bool { settings.hidesSecrets && !showsSecrets }

    func enlargeImage() {
        guard shown?.item.id == current, shown?.item.type.kind == .image else { return }
        closePicker()
        (isImageEnlarged, enlargedPicture, enlargedTile) = (true, nil, nil)
    }

    /// From the menu of a row
    func enlargeImage(of id: UUID) async {
        selectOnly(id)
        await waitForPreview()
        guard current == id else { return }
        enlargeImage()
    }

    func enlarge(_ tile: ImageTile) {
        closePicker()
        (isImageEnlarged, enlargedPicture, enlargedTile) = (true, nil, tile)
    }

    func enlargePicture(_ key: String) {
        guard shownPictures.facts[key] != nil else { return }
        closePicker()
        (isImageEnlarged, enlargedPicture, enlargedTile) = (true, key, nil)
    }

    func closeImage() { isImageEnlarged = false }

    func thumbnail(_ id: UUID, isFile: Bool = false, hiding areas: [ImageArea] = []) async -> CGImage? {
        let key = "\(id) \(areas.hashValue)" as NSString
        // The user may change a file, so it is not remembered after the panel is closed.
        let thumbnails = isFile ? pictures : thumbnails
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let image = try? await history().thumbnail(id, maxPixelSize: 160), let hidden = await Self.hide(areas, in: image) else { return nil }
        thumbnails.setObject(hidden, forKey: key, cost: hidden.bytesPerRow * hidden.height)
        return hidden
    }

    /// One of several images or a picture among copied files, the way the preview shows it now.
    func image(_ tile: ImageTile, maxPixelSize: Int) async -> CGImage? {
        let areas = hidesImageParts ? tile.areas : [], key = "\(tile.id) \(tile.position ?? -1) \(maxPixelSize) \(areas.hashValue)" as NSString
        if let cached = pictures.object(forKey: key) { return cached }
        let image = if let position = tile.position {
            try? await history().fileImage(tile.id, at: position, maxPixelSize: maxPixelSize)
        } else {
            try? await history().thumbnail(tile.id, maxPixelSize: maxPixelSize)
        }
        guard let image, let hidden = await Self.hide(areas, in: image) else { return nil }
        pictures.setObject(hidden, forKey: key, cost: hidden.bytesPerRow * hidden.height)
        return hidden
    }

    /// The user may have changed a file after it was copied. Its new passwords have to be found.
    private func checkFiles(of items: [ClipItem]) {
        let ids = items.filter { !$0.filePictures.isEmpty }.map(\.id).filter { !checkedFiles.contains($0) }
        guard !ids.isEmpty else { return }
        checkedFiles.formUnion(ids)
        Task {
            var hasChanges = false
            for id in ids where (try? await history().checkFiles(id)) == true { hasChanges = true }
            if hasChanges { onReadFiles() }
        }
    }

    // MARK: Sizes of files

    /// Files may change at any time, so they are counted whenever they are shown. The old numbers stay until the new ones come.
    private func countSizes(of items: [ClipItem]) {
        let urls = items.flatMap(\.fileURLs)
        // A large folder is not started again because something else was copied meanwhile.
        guard sizeCount?.urls != urls else { return }
        stopCountingSizes()
        guard !urls.isEmpty else { return }
        let wanted = Set(urls)
        if fileSizes.contains(where: { !wanted.contains($0.key) }) { fileSizes = fileSizes.filter { wanted.contains($0.key) } }
        sizeCount = (urls, Task { [weak self] in
            for await sizes in FileSize.sizes(of: urls) {
                guard let self, !Task.isCancelled else { return }
                let new = fileSizes.merging(sizes) { $1 }
                if fileSizes != new { fileSizes = new }
            }
            if !Task.isCancelled { self?.sizeCount = nil }
        })
    }

    func stopCountingSizes() {
        sizeCount?.task.cancel()
        sizeCount = nil
    }

    func waitForSizes() async { await sizeCount?.task.value }

    /// "3 files · 12.4 MB". The size of a single file says enough. Nothing is said about its size until it is counted.
    func fileFacts(_ urls: [URL]) -> String? {
        let size = FileSize.total(of: urls, in: fileSizes).map(l10n.byteCount)
        guard urls.count == 1 else { return [l10n.fileCount(urls.count), size].compactMap(\.self).joined(separator: " · ") }
        return size ?? (fileSizes[urls[0]] == nil ? nil : l10n.fileCount(1))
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

    // MARK: Pictures of formatted texts

    var shownPictures: ShownPictures {
        var pictures = shownGroup?.pictures ?? shown?.pictures ?? ShownPictures()
        // The ones that were pasted into the text
        if shownGroup == nil, let id = shown?.item.id, let inserted = insertedPictures[id] { pictures.facts.merge(inserted) { first, _ in first } }
        if shownGroup == nil, let draft = styledDraft { pictures.facts.merge(draft.pictures) { first, _ in first } }
        return pictures
    }

    /// The field of a link has appeared or is gone.
    private func linkChanged(_ link: LinkField?) {
        guard let link else {
            if focus == .link { focus = .text }
            return
        }
        focus = .link
        guard link.isNew else { return }
        guard let repository else { return link.offer([]) }
        Task { link.offer(await LinkField.recent(in: repository)) }
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            link.appear()
        }
    }

    private func pictures(of text: FormattedText, in items: [ClipItem]) async -> ShownPictures {
        let all = text.pictures
        guard !all.isEmpty else { return ShownPictures() }
        var result = ShownPictures(), saved: [String: PictureFacts] = [:]
        for item in items where item.hasFormats {
            for (key, facts) in (try? await history().pictures(item.id)) ?? [:] {
                saved[key] = item.isConcealed ? PictureFacts(width: facts.width, height: facts.height, secretAreas: [.whole]) : facts
            }
        }
        let isConcealed = items.contains(where: \.isConcealed)
        for picture in all {
            guard let key = picture.key else { continue }
            if let known = saved[key] {
                result.facts[key] = known
            } else {
                result.isIncomplete = true
                if let own = text.embedded[key] {
                    result.facts[key] = PictureFacts(own, isConcealed: isConcealed)
                } else {
                    result.hasMissing = true
                }
            }
        }
        return result
    }

    /// The pictures of older items are looked for when the items are shown.
    private func findPictures(_ pictures: ShownPictures, of items: [ClipItem]) {
        guard pictures.isIncomplete else { return }
        let items = items.filter(\.hasFormats)
        Task {
            for item in items { await onLoadPictures([item.id], settings.loadsPictures && !item.isConcealed, false) }
        }
    }

    /// What stands under the text about its pictures
    enum PicturesNote { case offer, loading, failed }
    var picturesNote: PicturesNote? {
        guard shownPictures.hasMissing else { return nil }
        let ids = shownGroup?.ids ?? shown.map { [$0.item.id] } ?? []
        if let picturesAsked, picturesAsked.ids == ids { return picturesAsked.isLoading ? .loading : .failed }
        let isConcealed = shownGroup?.items.contains(where: \.isConcealed) ?? shown?.item.isConcealed ?? false
        return settings.loadsPictures && !isConcealed ? nil : .offer
    }

    /// What the user should know about an edited text
    struct Edited: Equatable {
        /// Recording is on, so the result will be a new item.
        var isSaved = true
        var losesMacros = false, losesPrivateData = false, mayChangeFonts = false
    }

    /// What the line at the bottom of the preview says, in its order
    enum PreviewState: Equatable { case edited(Edited), passwords(isShown: Bool), pictures(PicturesNote), tooLarge }

    var previewStates: [PreviewState] {
        var states: [PreviewState] = [], hasSecrets = false, isTooLarge = false, hasPictures = false
        if let group = shownGroup {
            switch group.result {
            case .text(let joined, let formatting):
                hasPictures = formatting != .none
                hasSecrets = !joined.secrets.isEmpty || hasPictures && group.pictures.hasSecrets
                isTooLarge = formatting == .tooLarge
            case .files, .images: hasSecrets = group.hasHiddenParts
            case .mixed: break
            }
        } else if let shown {
            if let draft = styledDraft {
                states.append(.edited(Edited(isSaved: recording == .on, losesMacros: draft.losesMacros, losesPrivateData: draft.losesPrivateData, mayChangeFonts: draft.isWrittenAnew)))
            } else if drafts[shown.item.id] != nil {
                states.append(.edited(Edited(isSaved: recording == .on)))
            }
            hasPictures = showsFormatting
            hasSecrets = styledDraft.map { $0.hasSecrets || hasPictures && shown.pictures.hasSecrets } ?? shown.hasSecrets(withStyles: hasPictures) || foundLine?.secrets.isEmpty == false
            isTooLarge = formatting == .tooLarge
        }
        if settings.hidesSecrets, hasSecrets { states.append(.passwords(isShown: showsSecrets)) }
        if hasPictures, let picturesNote { states.append(.pictures(picturesNote)) }
        if isTooLarge { states.append(.tooLarge) }
        return states
    }

    /// The line of a file that the search found, the same as in the list. The text of a single picture is shown whole.
    var foundLine: (text: String, secrets: [NSRange])? {
        guard let item = shown?.item, case .files = item.content, item.imageText == nil, let row = list.items.first(where: { $0.id == item.id }), let line = row.fileMatch else { return nil }
        return (line, row.secrets)
    }

    /// The button "Show Images"
    func loadPictures() async {
        let ids = shownGroup?.ids ?? shown.map { [$0.item.id] } ?? []
        guard !ids.isEmpty else { return }
        picturesAsked = (ids, true)
        await onLoadPictures(ids, true, true)
        if picturesAsked?.ids == ids { picturesAsked = (ids, false) }
    }

    func setLoadsPictures(_ isOn: Bool) {
        settings.loadsPictures = isOn
        picturesAsked = nil
        if isOn { scheduleShow() }
    }

    /// The picture the way the preview shows it now, with or without its passwords
    func picture(_ key: String, maxPixelSize: Int) async -> CGImage? {
        let areas = hidesImageParts ? shownPictures.facts[key]?.secretAreas ?? [] : [], name = "\(key) \(maxPixelSize) \(areas.hashValue)" as NSString
        if let cached = pictures.object(forKey: name) { return cached }
        var own: Data?
        let ids: [UUID]
        if let shownGroup {
            if case .text(_, .text(let text, _)) = shownGroup.result { own = text.embedded[key]?.data }
            ids = shownGroup.items.filter(\.hasFormats).map(\.id)
        } else {
            if case .text(let text, _) = shown?.formatting { own = (text.embedded[key] ?? styledDraft?.text.embedded[key])?.data }
            ids = shown.map { [$0.item.id] + (inserted[$0.item.id]?.items ?? []) } ?? []
        }
        if own == nil {
            for id in ids {
                own = try? await history().picture(key, of: id)
                if own != nil { break }
            }
        }
        guard let data = own else { return nil }
        let image = await Task.detached { PictureDecoder.image(data, maxPixelSize: maxPixelSize).flatMap { BlurredImage.hide(areas, in: $0) } }.value
        guard let image else { return nil }
        pictures.setObject(image, forKey: name, cost: image.bytesPerRow * image.height)
        return image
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
        resumeTask = Task { [weak self, currentTime] in
            // The clock may be set back meanwhile, and then the time has not come yet.
            while !Task.isCancelled, currentTime() < until { try? await Task.sleep(for: .seconds(until.timeIntervalSince(currentTime()))) }
            if !Task.isCancelled { self?.tick(currentTime()) }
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
