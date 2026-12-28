import Foundation
import GRDB
import Testing

@testable import TorbynaCore

/// A deleted item can be brought back until its deletion is finished.
struct DeletionTests {
    private let unlimited = RetentionLimits.unlimited

    private func snippets(_ repository: DatabaseClipRepository, _ query: ClipQuery = ClipQuery()) async throws -> [String] {
        try await repository.list(query).items.map(\.snippet)
    }

    @Test func waitingItemIsNowhereAndComesBackWhole() async throws {
        let repository = try DatabaseClipRepository.temporary([
            makeItem("func a()", .code(.go), minutesAgo: 60, pinnedMinutesAgo: 5), makeItem("a note", minutesAgo: 5)
        ])
        let id = try #require(await repository.list(ClipQuery()).items.first).id
        let tag = ClipTag(name: "Work", color: .blue)
        try await repository.saveTag(tag)
        try await repository.setTag(tag.id, true, itemID: id)
        let item = try await repository.item(id)
        let counts = try await repository.sectionCounts(ClipQuery())
        let list = try await repository.list(ClipQuery())
        let day = noon.addingTimeInterval(-86_400)..<noon.addingTimeInterval(86_400)

        try await repository.deleteLater(id)
        #expect(await repository.waitingDeletion() == [id])
        #expect(try await snippets(repository) == ["a note"])
        #expect(try await snippets(repository, ClipQuery(text: "func")).isEmpty)
        #expect(try await snippets(repository, ClipQuery(filter: .tag(tag.id))).isEmpty)
        #expect(try await snippets(repository, ClipQuery(dates: day)) == ["a note"])
        #expect(try await repository.list(ClipQuery()).total == 1)
        #expect(try await repository.languages().isEmpty)
        #expect(try await repository.firstCopyDate() == noon.addingTimeInterval(-300))
        #expect(try await repository.dayCounts(ClipQuery(), in: day, calendar: kyiv).values.reduce(0, +) == 1)
        let fewer = try await repository.sectionCounts(ClipQuery())
        #expect(fewer.all == 1 && fewer.pinned == 0 && fewer.tags.isEmpty && fewer.languages.isEmpty)

        await repository.undoDeletion()
        #expect(await repository.waitingDeletion().isEmpty)
        #expect(try await repository.item(id) == item && item.tags == [tag] && item.isPinned)
        #expect(try await repository.sectionCounts(ClipQuery()) == counts)
        #expect(try await repository.list(ClipQuery()) == list)
        // There is nothing left to finish.
        try await repository.finishDeletion()
        #expect(try await repository.list(ClipQuery()) == list)
    }

    @Test func finishingDeletesOnlyTheWaitingItem() async throws {
        let repository = try DatabaseClipRepository.temporary([
            makeItem("one"), makeItem("two", minutesAgo: 1), makeItem("three", minutesAgo: 2)
        ])
        let ids = try await repository.list(ClipQuery()).items.map(\.id)
        try await repository.deleteLater(ids[0])
        // Another deletion finishes the first one.
        try await repository.deleteLater(ids[1])
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.item(ids[0]) }
        await repository.undoDeletion()
        #expect(try await snippets(repository) == ["two", "three"])
        try await repository.deleteLater(ids[1])
        try await repository.finishDeletion()
        try await repository.finishDeletion()
        #expect(try await snippets(repository) == ["three"])
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.deleteLater(ids[1]) }
        #expect(await repository.waitingDeletion().isEmpty)
    }

    @Test func lastItemLeavesAnEmptyHistory() async throws {
        let repository = try DatabaseClipRepository.temporary([makeItem("one")])
        try await repository.deleteLater(try #require(await repository.list(ClipQuery()).items.first).id)
        #expect(try await repository.list(ClipQuery()).historyIsEmpty)
        await repository.undoDeletion()
        #expect(try await !repository.list(ClipQuery()).historyIsEmpty)
    }

    @Test func sameContentKeepsTheItem() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(capture("again", minutesAgo: 9), limits: unlimited))
        try await repository.add(capture("other", minutesAgo: 5), limits: unlimited)
        try await repository.setPinned(true, id: id, at: noon)
        try await repository.deleteLater(id)
        // Another copy changes nothing.
        try await repository.add(capture("again ", minutesAgo: 3), limits: unlimited)
        #expect(await repository.waitingDeletion() == [id])
        #expect(try await repository.add(capture("again"), limits: unlimited) == id)
        #expect(await repository.waitingDeletion().isEmpty)
        try await repository.finishDeletion()
        #expect(try await snippets(repository) == ["again", "again", "other"])
        #expect(try await repository.item(id).isPinned)
    }

    @Test func limitsLeaveTheWaitingItemAlone() async throws {
        let two = RetentionLimits(count: 2, days: 1)
        let repository = try DatabaseClipRepository.temporary([
            makeItem("one", minutesAgo: 3), makeItem("two", minutesAgo: 2), makeItem("old", minutesAgo: 3000)
        ])
        let id = try #require(await repository.list(ClipQuery(text: "old")).items.first).id
        try await repository.deleteLater(id)
        try await repository.enforce(two, at: noon)
        #expect(try await snippets(repository) == ["two", "one"])
        try await repository.add(capture("three"), limits: two)
        #expect(try await snippets(repository) == ["three", "two"])
        await repository.undoDeletion()
        #expect(try await snippets(repository) == ["three", "two", "old"])
        try await repository.enforce(two, at: noon)
        #expect(try await snippets(repository) == ["three", "two"])
    }

    @Test func clearingFinishesTheDeletion() async throws {
        let repository = try DatabaseClipRepository.temporary([
            makeItem("kept", pinnedMinutesAgo: 1), makeItem("pinned", pinnedMinutesAgo: 2), makeItem("one")
        ])
        let id = try #require(await repository.list(ClipQuery(text: "pinned")).items.first).id
        try await repository.deleteLater(id)
        try await repository.clear(includingKept: false)
        await repository.undoDeletion()
        #expect(try await snippets(repository) == ["kept"])
    }

    @Test func originalOfAnImageWaitsToo() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let data = pngData()
            let storage = folder.appending(path: "Storage")
            let id = try #require(await repository.add(ClipCapture(.image(data), date: noon), limits: unlimited))
            #expect(files(in: storage).count == 1)
            try await repository.deleteLater(id)
            #expect(files(in: storage).count == 1)
            await repository.undoDeletion()
            #expect(try await repository.payload(id) == .image(data))
            try await repository.deleteLater(id)
            try await repository.finishDeletion()
            #expect(files(in: storage).isEmpty)
        }
    }

    /// If the app is killed meanwhile, the item stays: one too many is better than one lost.
    @Test func killedAppKeepsTheItem() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("one"), limits: unlimited))
            try await repository.deleteLater(id)
            try await repository.close()
            #expect(try await snippets(DatabaseClipRepository(folder: folder, keys: keys)) == ["one"])
        }
    }

    @Test func failedDeletionBringsTheItemBack() async throws {
        let database = try DatabaseManager.temporary()
        let repository = try DatabaseClipRepository(database)
        let id = try #require(await repository.add(capture("one"), limits: unlimited))
        try await repository.deleteLater(id)
        try await database.writer.write {
            try $0.execute(sql: "CREATE TRIGGER failing BEFORE DELETE ON clipboard_items BEGIN SELECT RAISE(ABORT, 'made up'); END")
        }
        await #expect(throws: (any Error).self) { try await repository.finishDeletion() }
        #expect(await repository.waitingDeletion().isEmpty)
        #expect(try await snippets(repository) == ["one"])
        try await database.writer.write { try $0.execute(sql: "DROP TRIGGER failing") }
        try await repository.deleteLater(id)
        try await repository.finishDeletion()
        #expect(try await repository.list(ClipQuery()).historyIsEmpty)
    }
}
