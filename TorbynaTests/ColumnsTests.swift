import CoreGraphics
import Foundation
import TorbynaCore
import Testing
@testable import Torbyna

/// The selection and the preview, the sidebar and the numbers of sections.
@MainActor
struct ColumnsTests {
    private let now = Date()

    private func makeTexts(_ count: Int) -> [ClipItem] {
        (0..<count).map { ClipItem(content: .text("item \($0)"), type: ClipType(.text), lastCopiedAt: now - Double($0)) }
    }

    private func shownText(_ model: PanelModel) -> String? { model.shown?.item.text }

    // MARK: Preview

    @Test func newestItemIsShownAtOpening() async throws {
        let model = PanelModel(repository: try DatabaseClipRepository.temporary(makeTexts(3)), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(shownText(model) == "item 0")
        await model.search("missing")
        #expect(model.selection == nil && model.shown == nil)
        await model.search("item 2")
        #expect(shownText(model) == "item 2")
    }

    /// The arrow is held for a second: the list moves at once, the preview loads only now and then.
    @Test func heldArrowLoadsFewItems() async throws {
        let repository = SlowRepository(try DatabaseClipRepository.temporary(makeTexts(500)))
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        let before = await repository.loads
        let clock = ContinuousClock(), start = clock.now
        for step in 0..<500 {
            await model.perform(.move(1))
            if step % 5 == 0 { try await Task.sleep(for: .milliseconds(5)) }
        }
        let time = start.duration(to: clock.now)
        #expect(model.selection == model.list.items.last?.id && model.list.items.count == 500)
        await model.waitForPreview()
        #expect(shownText(model) == "item 499")
        let loads = await repository.loads - before
        #expect(loads <= Int(time / .milliseconds(50)) + 3 && loads < 100)
    }

    @Test func slowItemNeverReplacesNewerOne() async throws {
        let items = makeTexts(3), repository = SlowRepository(try DatabaseClipRepository.temporary(items))
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await repository.delay(items[1].id, .milliseconds(250))
        model.select(items[1].id)
        try await Task.sleep(for: .milliseconds(100))
        model.select(items[2].id)
        await model.waitForPreview()
        #expect(shownText(model) == "item 2")
        try await Task.sleep(for: .milliseconds(300))
        #expect(shownText(model) == "item 2" && model.selection == items[2].id)
    }

    /// Texts of images and files are read one after another, and each of them loads the preview again.
    @Test func longTextIsShownInSpiteOfChanges() async throws {
        let long = ClipItem(content: .text(String(repeating: "2026-01-02 10:00:00 made-up line of a long log\n", count: 40_000)), type: ClipType(.text), lastCopiedAt: now)
        let model = PanelModel(repository: try DatabaseClipRepository.temporary([long]), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        let start = ContinuousClock.now
        while model.shown == nil, ContinuousClock.now - start < .seconds(15) {
            try await Task.sleep(for: .milliseconds(50))
            await model.foundTextChanged()
        }
        #expect(model.shown?.item.id == long.id)
    }

    @Test func newCopyKeepsSelectionAndPreview() async throws {
        let repository = try DatabaseClipRepository.temporary(makeTexts(3))
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await model.perform(.move(1))
        await model.perform(.edit)
        try await repository.add(ClipCapture(.text("newest"), date: now + 5), limits: .unlimited)
        await model.historyChanged()
        #expect(shownText(model) == "item 1" && model.focus == .text && model.list.items.first?.snippet == "newest")
    }

    @Test func cursorDoesNotFollowTheSelection() async throws {
        let model = PanelModel(repository: try DatabaseClipRepository.temporary(makeTexts(3)), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await model.perform(.edit)
        #expect(model.focus == .text)
        model.select(try #require(model.list.items.last?.id))
        #expect(model.focus == .list)
        // After a deletion the next item is shown, without the cursor too.
        await model.perform(.edit)
        await model.perform(.delete)
        await model.waitForPreview()
        #expect(model.focus == .list && shownText(model) == "item 1")
    }

    @Test func imagesAndFilesCannotBeEdited() async throws {
        let file = ClipItem(content: .files([URL(filePath: "/made-up/report.pdf")]), type: ClipType(.file), lastCopiedAt: now)
        let model = PanelModel(repository: try DatabaseClipRepository.temporary([file]), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await model.perform(.edit)
        #expect(model.focus == .search && model.shown?.item.id == file.id)
    }

    // MARK: Sections

    private func makeSections() async throws -> (PanelModel, DatabaseClipRepository) {
        let repository = try DatabaseClipRepository.temporary([
            ClipItem(content: .text("deal note"), type: ClipType(.text), lastCopiedAt: now),
            ClipItem(content: .text("func deal()"), type: .code(.go), lastCopiedAt: now - 1),
            ClipItem(content: .text("deal@example.org"), type: ClipType(.email), lastCopiedAt: now - 2, pinnedAt: now),
            ClipItem(content: .text("#8B5CF6"), type: ClipType(.color), lastCopiedAt: now - 3 * 86_400),
        ])
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        await model.waitForCounts()
        return (model, repository)
    }

    @Test func numbersFollowQueryAndDates() async throws {
        let (model, _) = try await makeSections()
        func numbers() -> [Int] { [.all, .pinned, .kind(.text), .kind(.code), .kind(.image), .other].map(model.count(of:)) }
        #expect(numbers() == [4, 1, 1, 1, 0, 2])
        await model.search("deal")
        await model.waitForCounts()
        #expect(numbers() == [3, 1, 1, 1, 0, 1])
        // The chosen section does not change the numbers, only "Other…" counts what it shows.
        await model.apply(.kind(.color))
        await model.waitForCounts()
        #expect(model.section == .other && numbers() == [3, 1, 1, 1, 0, 0])
        await model.search("")
        await model.apply(.language(.go))
        await model.choose(.today)
        await model.waitForCounts()
        #expect(model.section == .kind(.code) && numbers() == [3, 1, 1, 1, 0, 1])
    }

    @Test func arrowsChooseSections() async throws {
        let (model, _) = try await makeSections()
        var menus: [SectionMenu] = []
        model.onOpenSectionMenu = { menus.append($0) }
        await model.perform(.focusNext)
        await model.perform(.moveSection(-1))
        #expect(model.section == .all && model.focus == .sections)
        for _ in 0..<3 { await model.perform(.moveSection(1)) }
        #expect(model.section == .kind(.code) && model.list.items.map(\.snippet) == ["func deal()"] && model.focus == .sections)
        await model.perform(.openSectionMenu)
        #expect(menus == [.languages])
        // "Other…" only gets the focus, Space opens its menu.
        for _ in 0..<6 { await model.perform(.moveSection(1)) }
        #expect(model.focusedSection == .other && model.section == .kind(.file))
        await model.perform(.space)
        #expect(menus == [.languages, .other] && !model.isSidebarCollapsed)
        // There are no tags, so it is the last one.
        await model.perform(.moveSection(1))
        #expect(model.focusedSection == .other)
        await model.perform(.moveSection(-1))
        #expect(model.focusedSection == .kind(.file))
        await model.perform(.space)
        #expect(model.isSidebarCollapsed)
    }

    @Test func emptyHistoryHasOnlyTagsAndCollections() async throws {
        let repository = try DatabaseClipRepository.temporary(), tag = ClipTag(name: "Work", color: .red)
        try await repository.saveTag(tag)
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.content == .emptyHistory && model.sectionStops == [.all, .tag(tag.id)])
        await model.perform(.toggleCalendar)
        #expect(!model.isCalendarOpen)
        await model.perform(.focusNext)
        #expect(model.focus == .sections)
    }

    // MARK: Sidebar

    @Test func sidebarStateIsSavedExceptOnNarrowScreen() async throws {
        let (model, _) = try await makeSections()
        #expect(!model.isSidebarCollapsed)
        await model.perform(.toggleSidebar)
        #expect(model.isSidebarCollapsed && model.settings.collapsesSidebar)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.isSidebarCollapsed)
        await model.perform(.space)
        #expect(!model.isSidebarCollapsed && !model.settings.collapsesSidebar)
        await model.prepareForOpening(targetIsTerminal: false, isNarrow: true)
        #expect(model.isSidebarCollapsed && !model.settings.collapsesSidebar)
        await model.perform(.toggleSidebar)
        await model.perform(.toggleSidebar)
        #expect(model.isSidebarCollapsed && !model.settings.collapsesSidebar)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(!model.isSidebarCollapsed)
    }
}

/// The history with slow items or a full disk. Counts how many items were loaded.
actor SlowRepository: ClipRepository {
    private let base: DatabaseClipRepository
    private var delays: [UUID: Duration] = [:]
    private(set) var loads = 0
    private var payloadDelay = Duration.zero
    private var listDelay: @Sendable (ClipQuery) -> Duration = { _ in .zero }
    private var failsToList = false
    private var failsToDelete = false
    private var failsToSaveDrafts = false, draftDelay: Duration?
    /// The changes in the order they came
    private(set) var changes: [String] = []
    private var failsToChange = false

    init(_ base: DatabaseClipRepository) { self.base = base }

    func failToDelete(_ fails: Bool) { failsToDelete = fails }
    /// Tags, clearing and limits
    func failToChange(_ fails: Bool) { failsToChange = fails }
    private func checkDisk() throws { if failsToChange { throw CocoaError(.fileWriteOutOfSpace) } }
    func failToList(_ fails: Bool) { failsToList = fails }
    func failToSaveDrafts(_ fails: Bool) { failsToSaveDrafts = fails }
    func delayDrafts(_ duration: Duration) { draftDelay = duration }
    func delay(_ id: UUID, _ duration: Duration) { delays[id] = duration }
    func delayPayloads(_ duration: Duration) { payloadDelay = duration }
    func delayLists(_ duration: @escaping @Sendable (ClipQuery) -> Duration) { listDelay = duration }

    func item(_ id: UUID) async throws -> ClipItem {
        loads += 1
        if let delay = delays[id] { try await Task.sleep(for: delay) }
        return try await base.item(id)
    }

    func list(_ query: ClipQuery, after last: ClipSummary?, limit: Int) async throws -> ClipList {
        let list = try await base.list(query, after: last, limit: limit)
        try? await Task.sleep(for: listDelay(query))
        if failsToList { throw CocoaError(.fileReadUnknown) }
        return list
    }
    func dayCounts(_ query: ClipQuery, in dates: Range<Date>, calendar: Calendar) async throws -> [Date: Int] { try await base.dayCounts(query, in: dates, calendar: calendar) }
    func sectionCounts(_ query: ClipQuery) async throws -> SectionCounts { try await base.sectionCounts(query) }
    func firstCopyDate() async throws -> Date? { try await base.firstCopyDate() }
    func fileImage(_ id: UUID, at position: Int, maxPixelSize: Int) async throws -> CGImage { try await base.fileImage(id, at: position, maxPixelSize: maxPixelSize) }
    func checkFiles(_ id: UUID) async throws -> Bool { try await base.checkFiles(id) }
    func payload(_ id: UUID) async throws -> ClipCapture.Payload {
        let payload = try await base.payload(id)
        try? await Task.sleep(for: payloadDelay)
        return payload
    }
    func formats(_ id: UUID) async throws -> ClipFormats? { try await base.formats(id) }
    func keep(_ ids: Set<UUID>) async { await base.keep(ids) }
    func drafts() async throws -> [UUID: ItemDraft] { try await base.drafts() }
    func saveDrafts(_ drafts: [UUID: ItemDraft?], at date: Date) async throws {
        changes.append("drafts")
        if failsToSaveDrafts { throw CocoaError(.fileWriteOutOfSpace) }
        if let draftDelay { try await Task.sleep(for: draftDelay) }
        try await base.saveDrafts(drafts, at: date)
    }
    func setFormats(_ formats: ClipFormats, id: UUID) async throws { try await base.setFormats(formats, id: id) }
    func thumbnail(_ id: UUID, maxPixelSize: Int) async throws -> CGImage { try await base.thumbnail(id, maxPixelSize: maxPixelSize) }
    func pictures(_ id: UUID) async throws -> [String: PictureFacts] { try await base.pictures(id) }
    func picture(_ key: String, of id: UUID) async throws -> Data { try await base.picture(key, of: id) }
    func add(_ capture: ClipCapture, limits: RetentionLimits) async throws -> UUID? { try await base.add(capture, limits: limits) }
    func enforce(_ limits: RetentionLimits, at date: Date) async throws { try checkDisk(); try await base.enforce(limits, at: date) }
    func count(over limits: RetentionLimits, at date: Date) async throws -> Int { try await base.count(over: limits, at: date) }
    func detectTypesAgain() async throws -> Bool { try await base.detectTypesAgain() }
    func updateTitles() async throws -> Bool { try await base.updateTitles() }
    func languages() async throws -> Set<ClipLanguage> { try await base.languages() }
    func markUsed(_ ids: [UUID], at date: Date) async throws { try await base.markUsed(ids, at: date) }
    func setPinned(_ pinned: Bool, ids: [UUID], at date: Date) async throws { try await base.setPinned(pinned, ids: ids, at: date) }
    func setManualType(_ type: ClipType?, id: UUID) async throws { try await base.setManualType(type, id: id) }
    func delete(_ id: UUID) async throws { try await base.delete(id) }
    func deleteLater(_ ids: [UUID]) async throws { try await base.deleteLater(ids) }
    func waitingDeletion() async -> Set<UUID> { await base.waitingDeletion() }
    func undoDeletion() async { await base.undoDeletion() }
    func finishDeletion() async throws {
        changes.append("deletion")
        if failsToDelete {
            await base.undoDeletion()
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try await base.finishDeletion()
    }
    func clear(includingKept: Bool) async throws { try checkDisk(); try await base.clear(includingKept: includingKept) }
    func tags() async throws -> [ClipTag] { try await base.tags() }
    func saveTag(_ tag: ClipTag) async throws { try checkDisk(); try await base.saveTag(tag) }
    func deleteTag(_ id: UUID) async throws { try checkDisk(); try await base.deleteTag(id) }
    func setTag(_ tagID: UUID, _ isOn: Bool, itemIDs: [UUID]) async throws { try await base.setTag(tagID, isOn, itemIDs: itemIDs) }
    func collections() async throws -> [ClipCollection] { try await base.collections() }
    func saveCollection(_ collection: ClipCollection) async throws { try await base.saveCollection(collection) }
    func deleteCollection(_ id: UUID) async throws { try await base.deleteCollection(id) }
    func sources() async throws -> [ClipSource] { try await base.sources() }
}
