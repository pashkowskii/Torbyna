import Foundation
import TorbynaCore
import Testing
@testable import Torbyna

@MainActor
struct PanelModelTests {
    private let now = Date()

    private func makeModel(_ recording: RecordingState = .on) async -> PanelModel {
        let items = [
            ClipItem(content: "docker ps", detectedType: ClipType(.command), lastCopiedAt: now - 500, pinnedAt: now - 500),
            ClipItem(content: "func a()", detectedType: .code(.go), lastCopiedAt: now - 10),
            ClipItem(content: "let b", detectedType: .code(nil), lastCopiedAt: now - 20),
            ClipItem(content: "a note", detectedType: ClipType(.text), lastCopiedAt: now - 30),
        ]
        let model = PanelModel(repository: InMemoryClipRepository(items), recording: recording)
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
        #expect(model.screens.isEmpty)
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
        #expect(selected(model) == "let b")
        await model.perform(.move(1))
        await model.perform(.delete)
        #expect(selected(model) == "let b")
        #expect(model.focus == .list)
    }

    @Test func escapeClosesPreviewThenClearsQueryThenClosesPanel() async {
        let model = await makeModel()
        var closed = 0
        model.onClose = { closed += 1 }
        await model.search("func")
        await model.perform(.preview)
        #expect(model.screens.count == 1)
        await model.perform(.escape)
        #expect(model.screens.isEmpty && model.query.text == "func" && model.focus == .list)
        await model.perform(.escape)
        #expect(model.query.text.isEmpty && closed == 0)
        await model.perform(.escape)
        #expect(closed == 1)
    }

    @Test func manualTypeAppliesAndResets() async throws {
        let model = await makeModel()
        await model.perform(.move(1))
        let id = try #require(model.selection)
        await model.open(.changeType(id))
        await model.setType(.code(.typescript), for: id)
        #expect(model.screens.isEmpty && model.selection == id)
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
        var actions: [PrimaryAction] = []
        model.onChoose = { actions.append($0) }
        await model.perform(.primary)
        model.settings.autoPaste = true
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
        await model.clearHistory(includingPinned: false)
        #expect(model.query == ClipQuery())
        #expect(model.list.items.map(\.snippet) == ["docker ps"])
        await model.clearHistory(includingPinned: true)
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

    @Test func tabCyclesThroughSearchFiltersAndList() async {
        let model = await makeModel()
        var seen: [PanelFocus] = []
        for _ in 0..<3 { await model.perform(.focusNext); seen.append(model.focus) }
        #expect(seen == [.filters, .list, .search])
        await model.perform(.focusPrevious)
        #expect(model.focus == .list)
    }
}
