import Foundation
import GRDB
import Testing
@testable import TorbynaCore

struct OrganizerTests {
    private let goland = ClipSource(bundleID: "dev.example.goland", name: "GoLand")
    private let browser = ClipSource(bundleID: "dev.example.browser", name: "Browser")

    private func add(_ text: String, _ repository: DatabaseClipRepository, source: ClipSource? = nil, daysAgo: Double = 0, limits: RetentionLimits = .unlimited) async throws -> UUID {
        let capture = ClipCapture(.text(text), sourceBundleID: source?.bundleID, sourceName: source?.name, date: noon.addingTimeInterval(-daysAgo * 86_400))
        return try #require(await repository.add(capture, limits: limits))
    }

    private func snippets(_ repository: DatabaseClipRepository, _ filter: ClipFilter = .all, _ text: String = "") async throws -> [String] {
        try await repository.list(ClipQuery(text: text, filter: filter)).items.map(\.snippet)
    }

    @Test func itemHasSeveralTags() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let work = ClipTag(name: "  Робота\n", color: .blue), idea = ClipTag(name: "Idea", color: .yellow)
        try await repository.saveTag(work)
        try await repository.saveTag(idea)
        #expect(try await repository.tags().map(\.name).sorted() == ["Idea", "Робота"])
        let first = try await add("first", repository, daysAgo: 1), second = try await add("second", repository)
        for tag in [work, idea, work] { try await repository.setTag(tag.id, true, itemID: first) }
        try await repository.setTag(work.id, true, itemID: second)

        #expect(try await Set(repository.item(first).tags.map(\.name)) == ["Idea", "Робота"])
        #expect(try await repository.list(ClipQuery()).items.map(\.tags.count) == [1, 2])
        #expect(try await snippets(repository, .tag(work.id)) == ["second", "first"])
        #expect(try await snippets(repository, .tag(work.id), "fir") == ["first"])
        #expect(try await snippets(repository, .tag(idea.id)) == ["first"])

        // Renaming keeps the relations, a repeated copy keeps the tags.
        try await repository.saveTag(ClipTag(id: work.id, name: "Project", color: .red))
        #expect(try await add("first", repository) == first)
        #expect(try await repository.item(first).tags.contains(ClipTag(id: work.id, name: "Project", color: .red)))
        try await repository.setTag(work.id, false, itemID: first)
        #expect(try await repository.item(first).tags == [idea])
    }

    @Test func namesAreNotEmptyAndNotRepeated() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let tag = ClipTag(name: "Їжа", color: .green)
        try await repository.saveTag(tag)
        try await repository.saveTag(ClipTag(id: tag.id, name: "їжа", color: .green))
        for name in ["", " \n", "ЇЖА", " їжа "] {
            await #expect(throws: ClipRepositoryError.invalidName) { try await repository.saveTag(ClipTag(name: name, color: .red)) }
            if name.count < 3 { await #expect(throws: ClipRepositoryError.invalidName) { try await repository.saveCollection(ClipCollection(name: name)) } }
        }
        // A collection may be called like a tag.
        try await repository.saveCollection(ClipCollection(name: "Їжа", tagID: tag.id))
        #expect(try await repository.tags().count == 1)
    }

    @Test func taggedItemsStayOutsideLimitsAndClearing() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let tag = ClipTag(name: "Keep", color: .teal)
        try await repository.saveTag(tag)
        let old = try await add("tagged", repository, daysAgo: 90)
        try await repository.setTag(tag.id, true, itemID: old)
        _ = try await add("old", repository, daysAgo: 80)
        let limits = RetentionLimits(count: 2, days: 30)
        for number in 1...3 { _ = try await add("new \(number)", repository, daysAgo: 4 - Double(number), limits: limits) }
        #expect(try await snippets(repository) == ["new 3", "new 2", "tagged"])

        try await repository.clear(includingKept: false)
        #expect(try await snippets(repository) == ["tagged"])
        // Without the tag the usual limits apply at the next cleanup.
        try await repository.setTag(tag.id, false, itemID: old)
        #expect(try await snippets(repository) == ["tagged"])
        try await repository.enforce(limits, at: noon)
        #expect(try await snippets(repository).isEmpty)

        let last = try await add("last", repository)
        try await repository.setTag(tag.id, true, itemID: last)
        try await repository.clear(includingKept: true)
        #expect(try await snippets(repository).isEmpty)
        #expect(try await repository.tags() == [tag])
    }

    @Test func collectionFillsItself() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let tag = ClipTag(name: "Work", color: .blue)
        try await repository.saveTag(tag)
        let go = ClipCollection(name: "Go from GoLand", type: .language(.go), source: goland)
        let all = [
            go, ClipCollection(name: "Code", type: .kind(.code)), ClipCollection(name: "Unknown", type: .language(nil)),
            ClipCollection(name: "Browser", source: browser), ClipCollection(name: "Tagged Go", type: .language(.go), source: goland, tagID: tag.id),
        ]
        for collection in all { try await repository.saveCollection(collection) }
        #expect(try await Set(repository.collections()) == Set(all))

        let code = "func main() { fmt.Println(\"Hi\") }"
        let id = try await add(code, repository, source: goland)
        _ = try await add("package main\n\nfunc other() {}", repository, source: browser)
        _ = try await add("just words", repository, source: goland)
        let unknown = try await add("some fragment", repository)
        try await repository.setManualType(.code(nil), id: unknown)

        #expect(try await snippets(repository, .collection(go)) == [code])
        #expect(try await snippets(repository, .collection(all[1])).count == 3)
        #expect(try await snippets(repository, .collection(all[2])) == ["some fragment"])
        #expect(try await snippets(repository, .collection(all[3])) == ["func other() {}"])
        #expect(try await snippets(repository, .collection(all[4])).isEmpty)
        try await repository.setTag(tag.id, true, itemID: id)
        #expect(try await snippets(repository, .collection(all[4])) == [code])
        #expect(try await snippets(repository, .collection(go), "missing").isEmpty)
        #expect(try await repository.sources() == [browser, goland])
    }

    @Test func deletingTagKeepsItems() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let tag = ClipTag(name: "Work", color: .blue)
        try await repository.saveTag(tag)
        let id = try await add("text", repository)
        try await repository.setTag(tag.id, true, itemID: id)
        try await repository.saveCollection(ClipCollection(name: "Tagged", tagID: tag.id))
        let other = ClipCollection(name: "Links", type: .kind(.url))
        try await repository.saveCollection(other)

        try await repository.deleteTag(tag.id)
        #expect(try await repository.item(id).tags.isEmpty)
        // A collection without its tag would suddenly show much more.
        #expect(try await repository.collections() == [other])
        // The tag is already gone.
        try await repository.setTag(tag.id, true, itemID: id)
        #expect(try await repository.item(id).tags.isEmpty)
        try await repository.deleteCollection(other.id)
        #expect(try await repository.collections().isEmpty)
        #expect(try await snippets(repository) == ["text"])
    }

    @Test func tagsSurviveReopening() async throws {
        try await withFolder { folder in
            let tag = ClipTag(name: "Work", color: .purple), collection = ClipCollection(name: "Mine", type: .kind(.text), source: goland, tagID: tag.id)
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try await add("text", repository, source: goland)
            try await repository.saveTag(tag)
            try await repository.setTag(tag.id, true, itemID: id)
            try await repository.saveCollection(collection)
            try await repository.close()
            let reopened = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await reopened.collections() == [collection])
            #expect(try await snippets(reopened, .collection(collection)) == ["text"])
        }
    }
}
