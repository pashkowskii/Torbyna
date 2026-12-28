import Foundation
import GRDB
import Testing

@testable import TorbynaCore

struct OrganizerTests {
    private let goland = ClipSource(bundleID: "dev.example.goland", name: "GoLand")
    private let browser = ClipSource(bundleID: "dev.example.browser", name: "Browser")

    private func add(
        _ text: String,
        _ repository: DatabaseClipRepository,
        source: ClipSource? = nil,
        daysAgo: Double = 0,
        limits: RetentionLimits = .unlimited
    ) async throws -> UUID {
        let capture = ClipCapture(
            .text(text),
            sourceBundleID: source?.bundleID,
            sourceName: source?.name,
            date: noon.addingTimeInterval(-daysAgo * 86_400)
        )
        return try #require(await repository.add(capture, limits: limits))
    }

    private func snippets(_ repository: DatabaseClipRepository, _ filter: ClipFilter = .all, _ text: String = "") async throws -> [String] {
        try await repository.list(ClipQuery(text: text, filter: filter)).items.map(\.snippet)
    }

    @Test func itemHasSeveralTags() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let work = ClipTag(name: "  Робота\n", color: .blue)
        let idea = ClipTag(name: "Idea", color: .yellow)
        try await repository.saveTag(work)
        try await repository.saveTag(idea)
        #expect(try await repository.tags().map(\.name).sorted() == ["Idea", "Робота"])
        let first = try await add("first", repository, daysAgo: 1)
        let second = try await add("second", repository)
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
            if name.count < 3 {
                await #expect(throws: ClipRepositoryError.invalidName) { try await repository.saveCollection(ClipCollection(name: name)) }
            }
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
        #expect(try await repository.count(over: limits, at: noon) == 1)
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
            ClipCollection(name: "Browser", source: browser),
            ClipCollection(name: "Tagged Go", type: .language(.go), source: goland, tagID: tag.id)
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
            let tag = ClipTag(name: "Work", color: .purple)
            let collection = ClipCollection(name: "Mine", type: .kind(.text), source: goland, tagID: tag.id)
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

    /// Every number is the same as the number of rows in that section.
    @Test func numbersOfSections() async throws {
        let repository = try DatabaseClipRepository.temporary()
        #expect(try await repository.sectionCounts(ClipQuery()) == SectionCounts())
        let work = ClipTag(name: "Work", color: .blue)
        let empty = ClipTag(name: "Empty", color: .red)
        for tag in [work, empty] { try await repository.saveTag(tag) }
        let collections = [
            ClipCollection(name: "Go", type: .language(.go)), ClipCollection(name: "Tagged from GoLand", source: goland, tagID: work.id),
            ClipCollection(name: "Code", type: .kind(.code)), ClipCollection(name: "Nothing", type: .kind(.uuid))
        ]
        for collection in collections { try await repository.saveCollection(collection) }
        let first = try await add("func deal() { return }", repository, source: goland)
        _ = try await add("package main\n\nfunc угода() {}", repository, source: browser, daysAgo: 1)
        let note = try await add("a deal note", repository, source: goland, daysAgo: 1)
        _ = try await add("https://example.org/deal", repository, daysAgo: 2)
        _ = try await repository.add(ClipCapture(.image(pngData()), date: noon), limits: .unlimited)
        for id in [first, note] { try await repository.setTag(work.id, true, itemID: id) }
        try await repository.setPinned(true, id: note, at: noon)
        // A second copy of the same text on another day is still one item.
        #expect(try await add("a deal note", repository, source: goland) == note)

        let yesterday = noon.addingTimeInterval(-1.5 * 86_400)..<noon.addingTimeInterval(-43_200)
        for query in [
            ClipQuery(), ClipQuery(text: "deal"), ClipQuery(text: "УГОДА"), ClipQuery(text: "de"), ClipQuery(dates: yesterday),
            ClipQuery(text: "deal", dates: yesterday), ClipQuery(text: "missing")
        ] {
            // The chosen section does not matter.
            var asked = query
            asked.filter = .kind(.json)
            let counts = try await repository.sectionCounts(asked)
            func total(_ filter: ClipFilter) async throws -> Int {
                try await repository.list(ClipQuery(text: query.text, filter: filter, dates: query.dates)).total
            }
            #expect(try await counts.all == total(.all))
            #expect(try await counts.pinned == total(.pinned))
            for kind in ClipKind.allCases { #expect(try await counts.kinds[kind] ?? 0 == total(.kind(kind))) }
            for language in ClipLanguage.allCases.map(Optional.some) + [nil] {
                #expect(try await counts.languages[language] ?? 0 == total(.language(language)))
            }
            for tag in [work, empty] { #expect(try await counts.tags[tag.id] ?? 0 == total(.tag(tag.id))) }
            for collection in collections { #expect(try await counts.collections[collection.id] ?? 0 == total(.collection(collection))) }
        }
        let counts = try await repository.sectionCounts(ClipQuery())
        #expect(
            counts.all == 5 && counts.pinned == 1 && counts.tags == [work.id: 2] && counts.collections.count == 3
                && counts.languages.values.reduce(0, +) == 2
        )
    }

    @Test func countsWhatTheLimitsWouldDelete() async throws {
        let repository = try DatabaseClipRepository.temporary()
        for number in 1...6 { _ = try await add("item \(number)", repository, daysAgo: Double(number * 10)) }
        for limits in [
            RetentionLimits(count: 4, days: nil), .init(count: nil, days: 35), .init(count: 2, days: 35), .init(count: 5, days: 35),
            .init(count: 1, days: 1), .unlimited, .init(count: 6, days: 90)
        ] {
            let copy = try DatabaseClipRepository.temporary()
            for number in 1...6 { _ = try await add("item \(number)", copy, daysAgo: Double(number * 10)) }
            let count = try await repository.count(over: limits, at: noon)
            try await copy.enforce(limits, at: noon)
            #expect(try await count == 6 - snippets(copy).count)
        }
    }

    @Test func countingFiveThousandItemsIsFast() async throws {
        let repository = try DatabaseClipRepository.temporary((0..<5_000).map { makeItem("made-up item \($0)", minutesAgo: Double($0)) })
        for index in 0..<30 { try await repository.saveCollection(ClipCollection(name: "\(index)", type: .kind(.code))) }
        for text in ["", "item", "4"] {
            // Other tests keep the processor busy, so one measurement may be mostly waiting.
            var best = Duration.seconds(60)
            for _ in 0..<3 {
                best = min(best, try await ContinuousClock().measure { _ = try await repository.sectionCounts(ClipQuery(text: text)) })
            }
            #expect(best < allowed(.milliseconds(200)))
        }
    }
}
