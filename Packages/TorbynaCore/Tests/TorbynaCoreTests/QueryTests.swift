import Foundation
import Testing

@testable import TorbynaCore

/// The Cyrillic item is test data: search must ignore case in Ukrainian too.
struct QueryTests {
    // swiftlint:disable:next force_try
    let repository = try! DatabaseClipRepository.temporary([
        makeItem("docker compose up -d", ClipType(.command), minutesAgo: 4000, source: "Terminal", pinnedMinutesAgo: 10),
        makeItem("func ListDealHistory()", .code(.go), minutesAgo: 1, source: "GoLand"),
        makeItem("const x = 42;", .code(nil), minutesAgo: 2, source: "GoLand"),
        makeItem("{\"url\": \"https://example.org\"}", ClipType(.json), minutesAgo: 3),
        makeItem("ДІЛЯНКА Їжак std::vector", minutesAgo: 4, source: "Нотатки"),
        makeItem("SELECT id FROM deals;", .code(.sql), minutesAgo: 5, pinnedMinutesAgo: 20)
    ])

    func found(_ text: String = "", _ filter: ClipFilter = .all) async -> [String] {
        // swiftlint:disable:next force_try
        try! await repository.list(ClipQuery(text: text, filter: filter)).items.map(\.snippet)
    }

    @Test func pinnedComeFirstThenNewest() async {
        #expect(
            await found() == [
                "docker compose up -d", "SELECT id FROM deals;", "func ListDealHistory()",
                "const x = 42;", "{\"url\": \"https://example.org\"}", "ДІЛЯНКА Їжак std::vector"
            ]
        )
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
