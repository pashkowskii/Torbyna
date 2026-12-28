import Foundation
import GRDB
import Synchronization
import Testing

@testable import TorbynaCore

struct SearchAndPagesTests {
    /// The same data with the FTS5 index and without it.
    private func repositories(_ texts: [String]) async throws -> [DatabaseClipRepository] {
        let indexed = try DatabaseManager.temporary()
        let plain = try DatabaseManager.temporary()
        try await plain.writer.write { db in
            for name in ["insert", "delete", "update"] { try db.execute(sql: "DROP TRIGGER clipboard_search_\(name)") }
            try db.execute(sql: "DROP TABLE clipboard_search")
        }
        let result = [try DatabaseClipRepository(indexed), try DatabaseClipRepository(plain)]
        for repository in result {
            for (index, text) in texts.enumerated() {
                try await repository.add(capture(text, minutesAgo: Double(index), source: "GoLand"), limits: .unlimited)
            }
        }
        return result
    }

    private func found(_ text: String, in repository: DatabaseClipRepository) async throws -> [String] {
        try await repository.list(ClipQuery(text: text)).items.map(\.snippet)
    }

    @Test func searchIsTheSameWithAndWithoutIndex() async throws {
        let texts = [
            "func ListDealHistory()", "std::vector", "say \"hi\" AND NOT 100%_*", "МІЙ ЇЖАК у лісі", "a b\tc", "👩‍💻 emoji", "x\u{0}yz word",
            "e\u{301}clair"
        ]
        let both = try await repositories(texts)
        let queries = [
            "DealHist", "dealhistory()", "::", "std::", "\"hi\"", "AND NOT", "hi\" OR \"x", "%_*", "їжак", "ЇЖАК У", "ї", "b\tc", "👩‍💻",
            "\u{0}yz", "éclair", "goland", "missing", "*", "-", "vector*"
        ]
        for query in queries {
            let (indexed, plain) = (try await found(query, in: both[0]), try await found(query, in: both[1]))
            #expect(indexed == plain, "\(query.debugDescription)")
        }
        #expect(try await found("їжак", in: both[0]) == ["МІЙ ЇЖАК у лісі"])
        #expect(try await found("::", in: both[0]) == ["std::vector"])
        #expect(try await found("goland", in: both[0]).count == texts.count)
        #expect(try await found("missing", in: both[0]).isEmpty)
    }

    @Test func indexFollowsChanges() async throws {
        let repository = try await repositories(["alpha text", "beta text"])[0]
        let id = try #require(await repository.list(ClipQuery(text: "alpha")).items.first?.id)
        try await repository.add(ClipCapture(.text("alpha text"), sourceName: "Slack", date: noon), limits: .unlimited)
        #expect(try await found("slack", in: repository) == ["alpha text"])
        #expect(try await found("goland", in: repository) == ["beta text"])
        try await repository.delete(id)
        #expect(try await found("alpha", in: repository).isEmpty)
        try await repository.clear(includingKept: true)
        #expect(try await found("text", in: repository).isEmpty)
    }

    /// An index made for the history of the previous version.
    @Test func migrationIndexesExistingItems() async throws {
        try await withFolder { folder in
            let file = folder.appending(path: "Database/clipboard.sqlite")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let queue = try DatabaseQueue(path: file.path, configuration: DatabaseManager.configuration(#require(try keys.load())))
            try Migrations.migrator.migrate(queue, upTo: "2-attachments")
            try await queue.write { db in
                try db.execute(
                    sql: """
                        INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                        VALUES ('\(UUID().uuidString)', 'Old Item', 'Old Item', 'old item', 'h', 'text', '2026-12-22 10:00:00.000', '2026-12-22 10:00:00.000', '2026-12-22 10:00:00.000')
                        """
                )
            }
            try queue.close()
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await found("old item", in: repository) == ["Old Item"])
        }
    }

    /// The history of the previous version kept every apostrophe as it was.
    @Test func migrationMakesApostrophesEqual() async throws {
        try await withFolder { folder in
            let file = folder.appending(path: "Database/clipboard.sqlite")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let queue = try DatabaseQueue(path: file.path, configuration: DatabaseManager.configuration(#require(try keys.load())))
            try Migrations.migrator.migrate(queue, upTo: "13-image-files")
            try await queue.write { db in
                for (index, text) in ["Об\u{2019}єкт", "П\u{02BC}ять об\u{2018}єктів", "Garden"].enumerated() {
                    try db.execute(
                        sql: """
                            INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                            VALUES (?, ?, ?, ?, ?, 'text', '2026-12-22 10:00:00.000', '2026-12-22 10:00:00.000', '2026-12-22 10:00:00.000')
                            """,
                        arguments: [UUID().uuidString, text, text, text.lowercased(), "h\(index)"]
                    )
                }
            }
            try queue.close()
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            for query in ["об'єкт", "об\u{2019}єкт", "об\u{02BC}єкт"] { #expect(try await found(query, in: repository).count == 2) }
            // The text itself stays.
            #expect(try await found("п'ять", in: repository) == ["П\u{02BC}ять об\u{2018}єктів"])
            #expect(try await found("garden", in: repository) == ["Garden"])
        }
    }

    @Test func pagesHaveNoGapsOrRepeats() async throws {
        let repository = try DatabaseClipRepository.temporary()
        // 120 regular items and 60 pinned ones, all with the same time.
        for index in 0..<180 {
            let id = try #require(await repository.add(capture("item \(index)"), limits: .unlimited))
            if index.isMultiple(of: 3) { try await repository.setPinned(true, id: id, at: noon) }
        }
        for query in [ClipQuery(), ClipQuery(text: "item"), ClipQuery(filter: .pinned), ClipQuery(filter: .kind(.text))] {
            let all = try await repository.list(query)
            var pages: [ClipSummary] = []
            while true {
                let page = try await repository.list(query, after: pages.last, limit: 50)
                #expect(page.total == all.items.count)
                guard !page.items.isEmpty else { break }
                pages += page.items
            }
            #expect(pages == all.items)
            #expect(Set(pages.map(\.id)).count == (query.filter == .pinned ? 60 : 180))
        }
        #expect(try await repository.list(ClipQuery(text: "item 178"), after: nil, limit: 50).items.map(\.snippet) == ["item 178"])
    }

    @Test func usageDoesNotMoveItem() async throws {
        let database = try DatabaseManager.temporary()
        let repository = try DatabaseClipRepository(database)
        let old = try #require(await repository.add(capture("old", minutesAgo: 5), limits: .unlimited))
        try await repository.add(capture("new"), limits: .unlimited)
        for _ in 0..<2 { try await repository.markUsed(old, at: noon) }
        #expect(try await repository.list(ClipQuery()).items.map(\.snippet) == ["new", "old"])
        #expect(
            try await database.writer.read {
                try Int.fetchOne($0, sql: "SELECT usageCount FROM clipboard_items WHERE id = ?", arguments: [old.uuidString])
            } == 2
        )
    }

    @Test func largeHistoryStaysFast() async throws {
        let database = try DatabaseManager.temporary()
        try await database.writer.write { db in
            try db.execute(
                sql: """
                    WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 20000)
                    INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                    SELECT printf('00000000-0000-0000-0000-%012d', i), 'made-up item ' || i, 'made-up item ' || i, 'made-up item ' || i || iif(i % 1000, '', replace(hex(zeroblob(100000)), '00', ' long')), i, 'text',
                        '2026-12-22', datetime('2026-12-22', '+' || i || ' seconds') || '.000', '2026-12-22' FROM n
                    """
            )
        }
        let repository = try DatabaseClipRepository(database)
        let clock = ContinuousClock()
        for query in ["", "item 19", "em"] {
            // Other tests run at the same time and can only make it slower, so the best of three counts.
            var best = Duration.seconds(100)
            for _ in 1...3 {
                best = min(best, try await clock.measure { _ = try await repository.list(ClipQuery(text: query), after: nil, limit: 50) })
            }
            #expect(best < allowed(.milliseconds(200)), "\(query)")
        }
        // Every copy looks for items that are too old or too many.
        for limits in [RetentionLimits(count: nil, days: 30), RetentionLimits(count: 20_100, days: nil)] {
            var best = Duration.seconds(100)
            for number in 1...3 {
                best = min(
                    best,
                    try await clock.measure { _ = try await repository.add(capture("short \(limits) \(number)"), limits: limits) }
                )
            }
            #expect(best < allowed(.milliseconds(60)), "\(limits)")
        }
        // A 3 MB text is indexed together with the rest.
        let text = String(repeating: "made up words and numbers 12345 ", count: 100_000)
        #expect(try await clock.measure { try await repository.add(capture(text), limits: .unlimited) } < allowed(.seconds(3)))
    }

    /// Otherwise SQLite reads and sorts the whole history for every page.
    @Test func pageComesFromTheIndex() async throws {
        let database = try DatabaseManager.temporary()
        let repository = try DatabaseClipRepository(database)
        for index in 0..<3 { try await repository.add(capture("item \(index)", minutesAgo: Double(index)), limits: .unlimited) }
        let statements = Mutex<[String]>([])
        try await database.writer.write { $0.trace { event in statements.withLock { $0.append(event.expandedDescription) } } }
        _ = try await repository.list(ClipQuery(), after: repository.list(ClipQuery()).items.first, limit: 1)
        try await database.writer.write { $0.trace(options: []) }
        let pages = statements.withLock(\.self).filter { $0.contains("ORDER BY lastCopiedAt DESC") }
        #expect(pages.count == 2)
        for page in pages {
            let plan = try await database.writer.read {
                try Row.fetchAll($0, sql: "EXPLAIN QUERY PLAN " + page).map { $0["detail"] as String }
            }
            #expect(
                plan.contains { $0.contains("USING INDEX clipboard_items_copied") } && !plan.contains("USE TEMP B-TREE FOR ORDER BY"),
                "\(plan)"
            )
        }
    }
}
