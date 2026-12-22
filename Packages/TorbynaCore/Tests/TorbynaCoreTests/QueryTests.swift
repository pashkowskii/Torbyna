import Foundation
import Testing
@testable import TorbynaCore

/// The Cyrillic item is test data: search must ignore case in Ukrainian too.
struct QueryTests {
    let repository = InMemoryClipRepository([
        makeItem("docker compose up -d", ClipType(.command), minutesAgo: 4000, source: "Terminal", pinnedMinutesAgo: 10),
        makeItem("func ListDealHistory()", .code(.go), minutesAgo: 1, source: "GoLand"),
        makeItem("const x = 42;", .code(nil), minutesAgo: 2, source: "GoLand"),
        makeItem("{\"url\": \"https://example.org\"}", ClipType(.json), minutesAgo: 3),
        makeItem("ДІЛЯНКА Їжак std::vector", minutesAgo: 4, source: "Нотатки"),
        makeItem("SELECT id FROM deals;", .code(.sql), minutesAgo: 5, pinnedMinutesAgo: 20),
    ])

    func found(_ text: String = "", _ filter: ClipFilter = .all) async -> [String] {
        await repository.list(ClipQuery(text: text, filter: filter)).items.map(\.snippet)
    }

    @Test func pinnedComeFirstThenNewest() async {
        #expect(await found() == [
            "docker compose up -d", "SELECT id FROM deals;", "func ListDealHistory()",
            "const x = 42;", "{\"url\": \"https://example.org\"}", "ДІЛЯНКА Їжак std::vector",
        ])
    }

    @Test func codeFilterCoversAllLanguagesAndPinned() async {
        #expect(await found("", .kind(.code)) == ["SELECT id FROM deals;", "func ListDealHistory()", "const x = 42;"])
        #expect(await found("", .language(.go)) == ["func ListDealHistory()"])
        #expect(await found("", .language(nil)) == ["const x = 42;"])
    }

    @Test func pinnedAndKindFilters() async {
        #expect(await found("", .pinned) == ["docker compose up -d", "SELECT id FROM deals;"])
        #expect(await found("", .kind(.json)).count == 1)
        #expect(await found("", .kind(.url)).isEmpty)
    }

    @Test(arguments: ["ділянка", "ДІЛЯНКА", "їжак", "::", "нотатки"])
    func searchIgnoresCaseInUkrainian(_ text: String) async {
        #expect(await found(text) == ["ДІЛЯНКА Їжак std::vector"])
    }

    @Test func searchCombinesWithFilter() async {
        #expect(await found("deal") == ["SELECT id FROM deals;", "func ListDealHistory()"])
        #expect(await found("deal", .language(.sql)) == ["SELECT id FROM deals;"])
        #expect(await found("goland", .kind(.code)).count == 2)
        #expect(await found("\"%_*").isEmpty)
    }
}

struct RepositoryTests {
    @Test func manualTypeWinsAndResets() async throws {
        let item = makeItem("const x = 42;", .code(nil))
        let repository = InMemoryClipRepository([item])
        try await repository.setManualType(.code(.typescript), id: item.id)
        #expect(try await repository.item(item.id).type == .code(.typescript))
        try await repository.setManualType(nil, id: item.id)
        #expect(try await repository.item(item.id).type == .code(nil))
    }

    @Test func clearKeepsPinnedUnlessAsked() async {
        let repository = InMemoryClipRepository([makeItem("a", pinnedMinutesAgo: 1), makeItem("b")])
        await repository.clear(includingPinned: false)
        #expect(await repository.list(ClipQuery()).items.map(\.snippet) == ["a"])
        await repository.clear(includingPinned: true)
        #expect(await repository.list(ClipQuery()).historyIsEmpty)
    }

    @Test func contentStaysExact() async throws {
        let text = "\n\t  if x {\r\n\t\treturn  \n}\n"
        let item = makeItem(text)
        let repository = InMemoryClipRepository([item])
        #expect(try await Array(repository.item(item.id).content.utf8) == Array(text.utf8))
        #expect(await repository.list(ClipQuery()).items.first?.snippet == "if x {")
    }
}
