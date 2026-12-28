import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// Deleting with "Undo", and the menu of the icon.
@MainActor
struct DeletionModelTests {
    private func makeRepository(_ texts: [String] = ["one", "two", "three"]) throws -> DatabaseClipRepository {
        try .temporary(
            texts.enumerated().map { ClipItem(content: .text($1), type: ClipType(.text), lastCopiedAt: Date() - Double($0 * 60 + 60)) }
        )
    }

    private func makeModel(_ repository: any ClipRepository) async -> PanelModel {
        let model = PanelModel(repository: repository, recording: .on)
        // Five seconds are not enough for a test on a busy Mac.
        model.undoTime = .seconds(60)
        await model.prepareForOpening(targetIsTerminal: false)
        return model
    }

    private func texts(_ model: PanelModel) -> [String] { model.list.items.map(\.snippet) }
    private func selected(_ model: PanelModel) -> String? { model.list.items.first { $0.id == model.selection }?.snippet }

    @Test func undoReturnsTheItemItsPlaceAndItsEdit() async throws {
        let model = await makeModel(try makeRepository())
        await model.perform(.move(1))
        await model.waitForPreview()
        let item = try #require(model.shown?.item)
        model.edit("two, edited", of: item)
        await model.perform(.delete)
        await model.waitForCounts()
        #expect(texts(model) == ["one", "three"] && selected(model) == "three" && model.deletedItems == [item.id] && model.counts.all == 2)
        await model.perform(.undoDeletion)
        await model.waitForCounts()
        #expect(texts(model) == ["one", "two", "three"] && selected(model) == "two" && model.deletedItems.isEmpty && model.counts.all == 3)
        #expect(model.drafts[item.id] == "two, edited")
        // There is nothing more to undo.
        await model.undoDeletion()
        #expect(texts(model).count == 3)
    }

    @Test func timeRunsOut() async throws {
        let repository = try makeRepository()
        let model = await makeModel(repository)
        model.undoTime = .milliseconds(60)
        let id = try #require(model.selection)
        await model.delete(id)
        for _ in 0..<100 where !model.deletedItems.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(60))
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.item(id) }
        await model.undoDeletion()
        #expect(texts(model) == ["two", "three"] && !model.diskError)
    }

    @Test func onlyTheLastOfTwoDeletionsCanBeUndone() async throws {
        let repository = try makeRepository()
        let model = await makeModel(repository)
        model.undoTime = .seconds(1)
        let first = try #require(model.selection)
        await model.perform(.delete)
        model.undoTime = .seconds(60)
        await model.perform(.delete)
        // The time of the first one must not end the second.
        try await Task.sleep(for: .milliseconds(1_300))
        #expect(!model.deletedItems.isEmpty)
        await model.perform(.undoDeletion)
        #expect(texts(model) == ["two", "three"] && selected(model) == "two")
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.item(first) }
    }

    @Test func copyingTheSameTextKeepsTheItem() async throws {
        let repository = try makeRepository()
        let model = await makeModel(repository)
        let id = try #require(model.list.items.last?.id)
        await model.delete(id)
        try await repository.add(ClipCapture(.text("other")), limits: .unlimited)
        await model.historyChanged()
        #expect(model.deletedItems == [id])
        try await repository.add(ClipCapture(.text("three"), date: Date() + 1), limits: .unlimited)
        await model.historyChanged()
        #expect(model.deletedItems.isEmpty && texts(model) == ["three", "other", "one", "two"])
        await model.finishDeletion()
        #expect(try await repository.item(id).text == "three")
    }

    @Test func closingThePanelFinishesTheDeletion() async throws {
        let repository = try makeRepository()
        let model = await makeModel(repository)
        let id = try #require(model.selection)
        await model.perform(.delete)
        await model.finishDeletion()
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.deletedItems.isEmpty && texts(model) == ["two", "three"])
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.item(id) }
    }

    @Test func restoredItemOutsideTheSearchChangesNothing() async throws {
        let model = await makeModel(try makeRepository())
        await model.perform(.delete)
        await model.search("three")
        await model.perform(.undoDeletion)
        #expect(texts(model) == ["three"] && selected(model) == "three")
        await model.search("")
        #expect(texts(model) == ["one", "two", "three"])
    }

    @Test func lastItemCanBeBroughtBackToo() async throws {
        let model = await makeModel(try makeRepository(["one"]))
        await model.perform(.delete)
        #expect(model.content == .emptyHistory && model.keyPlace == .history(.list, hasQuery: false, canUndoDeletion: true))
        await model.perform(.undoDeletion)
        #expect(model.content == .list && selected(model) == "one")
    }

    @Test func fullDiskBringsTheItemBack() async throws {
        let repository = SlowRepository(try makeRepository())
        let model = await makeModel(repository)
        await repository.failToDelete(true)
        await model.perform(.delete)
        #expect(texts(model) == ["two", "three"] && !model.diskError)
        await model.finishDeletion()
        #expect(texts(model) == ["one", "two", "three"] && model.banners == [.diskError] && model.deletedItems.isEmpty)
        await repository.failToDelete(false)
        await model.retry()
        #expect(texts(model) == ["one", "two", "three"] && model.banners.isEmpty)
    }

    @Test func clearingLeavesNothingToUndo() async throws {
        let repository = try makeRepository()
        let model = await makeModel(repository)
        try await repository.setPinned(true, id: try #require(model.selection), at: Date())
        await model.perform(.delete)
        await model.clearHistory(includingKept: false)
        await model.undoDeletion()
        #expect(model.deletedItems.isEmpty && model.content == .emptyHistory)
    }

    @Test func clearingKeepsTheChangesOfPinnedItems() async throws {
        let repository = try makeRepository()
        let model = await makeModel(repository)
        let pinned = try #require(model.selection)
        try await repository.setPinned(true, id: pinned, at: Date())
        await model.waitForPreview()
        model.edit("one, edited", of: try #require(model.shown?.item))
        await model.perform(.move(1))
        await model.waitForPreview()
        let other = try #require(model.shown?.item)
        model.edit("two, edited", of: other)
        await model.clearHistory(includingKept: false)
        #expect(texts(model) == ["one"] && model.drafts == [pinned: "one, edited"])
        await model.saveDrafts()
        #expect(try await repository.drafts().keys.map(\.self) == [pinned])
        await model.clearHistory(includingKept: true)
        #expect(model.drafts.isEmpty && model.content == .emptyHistory)
    }

    @Test func lowerLimitAsksBeforeItDeletes() async throws {
        let repository = try makeRepository((1...5).map { "item \($0)" })
        let model = await makeModel(repository)
        model.settings.limits = .unlimited
        // Nothing is over this limit.
        await model.changeLimits(RetentionLimits(count: 5, days: nil))
        #expect(model.settings.limits.count == 5 && model.question == nil)
        let two = RetentionLimits(count: 2, days: nil)
        await model.changeLimits(two)
        #expect(model.question == .lowerLimits(two, count: 3) && model.settings.limits.count == 5)
        await model.perform(.escape)
        #expect(model.question == nil && model.settings.limits.count == 5 && texts(model).count == 5)
        await model.changeLimits(two)
        await model.confirm(try #require(model.question))
        #expect(model.question == nil && model.settings.limits == two && texts(model) == ["item 1", "item 2"])
        // A higher limit never asks.
        await model.changeLimits(.unlimited)
        #expect(model.question == nil && model.settings.limits == .unlimited)
    }

    /// The banners of the list cannot be seen from the settings.
    @Test func settingsTellThatNothingWasDeleted() async throws {
        let repository = SlowRepository(try makeRepository())
        let model = await makeModel(repository)
        model.openSettings()
        await repository.failToChange(true)
        model.ask(.clearHistory)
        await model.confirm(.clearHistory)
        #expect(
            model.failedChange == .deletion && model.settingsSection != nil && model.question == nil && model.banners.isEmpty
                && texts(model).count == 3
        )
        // It belongs to the place and to the last try.
        model.showSettings(.history)
        #expect(model.failedChange == nil)
        await model.confirm(.lowerLimits(RetentionLimits(count: 1, days: nil), count: 2))
        #expect(model.failedChange == .deletion && texts(model).count == 3)
        await repository.failToChange(false)
        await model.confirm(.lowerLimits(RetentionLimits(count: 1, days: nil), count: 2))
        #expect(model.failedChange == nil && texts(model) == ["one"])
    }

    @Test func iconTellsWhenNothingIsRecorded() {
        let l10n = L10n(.english)
        let labels = [RecordingState.on, .paused(until: nil), .off, .neverEnabled].map { MenuBarController.label($0, l10n) }
        #expect(labels == ["Torbyna", "Torbyna, recording paused", "Torbyna, recording off", "Torbyna, recording off"])
        #expect(MenuBarController.label(.off, L10n(.ukrainian)) == "Torbyna, запис вимкнено")
    }

    @Test func iconTellsWhenRecordingIsNotPossible() async throws {
        let model = PanelModel(repository: try DatabaseClipRepository.temporary([]), recording: .on)
        model.settings.language = .english
        #expect(MenuBarController.icon(of: model) == ("MenuBar", "Torbyna"))
        model.accessDenied = true
        #expect(MenuBarController.icon(of: model) == ("MenuBarPaused", "Torbyna, no clipboard access"))
        model.showRecording(.off)
        #expect(MenuBarController.icon(of: model) == ("MenuBarPaused", "Torbyna, recording off"))
        model.showRecording(.on)
        await model.replaceRepository(nil)
        #expect(MenuBarController.icon(of: model) == ("MenuBarPaused", "Torbyna, history not opened"))
    }

    @Test func quittingFinishesTheDeletion() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)")
        let suite = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(suite))
        let keys = MemoryKeyStore()
        defer {
            defaults.removePersistentDomain(forName: suite)
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = AppController(folder: folder, defaults: defaults, keys: keys, pasteboard: pasteboard)
        await app.start(showsMenuBar: false)
        _ = await app.model.onSaveEdited(ClipCapture(.text("made up")))
        for _ in 0..<100 where app.model.list.items.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        await app.model.delete(try #require(app.model.selection))
        app.prepareToQuit()
        let next = AppController(folder: folder, defaults: defaults, keys: keys, pasteboard: pasteboard)
        await next.start(showsMenuBar: false)
        #expect(next.model.list.historyIsEmpty && next.model.repository != nil)
    }

    // MARK: Menu of the icon

    private func titles(_ menu: NSMenu) -> [String] { menu.items.map { $0.isSeparatorItem ? "-" : $0.title } }

    private func press(_ title: String, in menu: NSMenu) throws {
        let index = menu.indexOfItem(withTitle: title)
        try #require(index >= 0)
        menu.performActionForItem(at: index)
    }

    @Test func iconMenuFollowsTheRecording() async throws {
        let model = PanelModel(repository: try makeRepository(), recording: .on)
        model.settings.language = .english
        var events: [String] = []
        func menu() -> ActionMenu {
            StatusMenu.make(for: model, openSettings: { events.append("settings") }, quit: { events.append("quit") })
        }

        #expect(titles(menu()) == ["Pause Recording", "Settings…", "-", "Quit Torbyna"])
        let periods = try #require(menu().items[0].submenu)
        #expect(titles(periods) == ["For 15 Minutes", "For 1 Hour", "Until Resumed"])
        try press("For 1 Hour", in: periods)
        guard case .paused(let until?) = model.recording else {
            Issue.record("Not paused")
            return
        }
        #expect(abs(until.timeIntervalSinceNow - 3600) < 5)
        #expect(titles(menu())[0] == "Resume Recording")
        try press("Resume Recording", in: menu())
        #expect(model.recording == .on)
        for state in [RecordingState.off, .neverEnabled] {
            model.showRecording(state)
            #expect(titles(menu())[0] == "Turn On History")
            try press("Turn On History", in: menu())
            #expect(model.recording == .on)
        }
        try press("Settings…", in: menu())
        try press("Quit Torbyna", in: menu())
        #expect(events == ["settings", "quit"])
        #expect(menu().items.map(\.keyEquivalent) == ["", ",", "", "q"])
        model.settings.language = .ukrainian
        #expect(titles(menu()) == ["Призупинити запис", "Налаштування…", "-", "Завершити Torbyna"])
    }
}
