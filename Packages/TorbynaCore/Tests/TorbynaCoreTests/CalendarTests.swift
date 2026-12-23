import Foundation
import GRDB
import Testing
@testable import TorbynaCore

struct CalendarTests {
    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0, year: Int = 2026) -> Date {
        kyiv.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    private func add(_ text: String, _ date: Date, _ repository: DatabaseClipRepository) async throws -> UUID {
        try #require(await repository.add(ClipCapture(.text(text), sourceName: "GoLand", date: date), limits: .unlimited))
    }

    private func query(_ first: Date, _ last: Date? = nil, text: String = "", filter: ClipFilter = .all) -> ClipQuery {
        ClipQuery(text: text, filter: filter, dates: DaySelection(first, last).moments(kyiv))
    }

    private func snippets(_ query: ClipQuery, _ repository: DatabaseClipRepository) async throws -> [String] {
        try await repository.list(query).items.map(\.snippet)
    }

    @Test func itemIsFoundOnEveryDayItWasCopied() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try await add("deal", date(12, 14, 10), repository)
        _ = try await add("deal", date(12, 16, 9), repository)
        _ = try await add("deal", date(12, 16, 18), repository)
        _ = try await add("deal", date(12, 22, 11), repository)
        _ = try await add("other", date(12, 16, 12), repository)

        #expect(try await snippets(query(date(12, 14)), repository) == ["deal"])
        #expect(try await snippets(query(date(12, 15)), repository).isEmpty)
        let day = try await repository.list(query(date(12, 16)))
        // One row dated by its latest copy on that day.
        #expect(day.items.map(\.snippet) == ["deal", "other"] && day.total == 2)
        #expect(day.items.first?.lastCopiedAt == date(12, 16, 18))
        #expect(try await snippets(query(date(12, 16), date(12, 14)), repository) == ["deal", "other"])
        #expect(try await repository.list(ClipQuery()).items.first?.lastCopiedAt == date(12, 22, 11))

        // Using an item from the history is not a copy.
        try await repository.markUsed(id, at: date(12, 20))
        #expect(try await snippets(query(date(12, 20)), repository).isEmpty)
        #expect(try await repository.firstCopyDate() == date(12, 14, 10))
        try await repository.delete(id)
        #expect(try await repository.firstCopyDate() == date(12, 16, 12))
        #expect(try await snippets(query(date(12, 14)), repository).isEmpty)
    }

    @Test func dayStartsAndEndsAtLocalMidnight() async throws {
        let repository = try DatabaseClipRepository.temporary()
        _ = try await add("last second", date(12, 14, 23, 59, 59), repository)
        _ = try await add("midnight", date(12, 15), repository)
        _ = try await add("next midnight", date(12, 16), repository)
        #expect(try await snippets(query(date(12, 15)), repository) == ["midnight"])
        #expect(try await snippets(query(date(12, 14)), repository) == ["last second"])
        let counts = try await repository.dayCounts(ClipQuery(), in: date(12, 1)..<date(1, 1, year: 2027), calendar: kyiv)
        #expect(counts == [date(12, 14): 1, date(12, 15): 1, date(12, 16): 1])
    }

    /// Kyiv: 29 March 2026 lasts 23 hours, 25 October 25 hours.
    @Test func clockChangesDoNotMoveDays() async throws {
        #expect(DaySelection(date(3, 29)).moments(kyiv) == date(3, 29)..<date(3, 30))
        #expect(DaySelection(date(10, 25)).moments(kyiv).upperBound.timeIntervalSince(date(10, 25)) == 25 * 3600)
        #expect(MonthGrid(month: date(3, 1), calendar: kyiv).days.last == date(3, 31))
        #expect(Set(MonthGrid(month: date(10, 1), calendar: kyiv).days).count == 31)
        let repository = try DatabaseClipRepository.temporary()
        _ = try await add("late", date(10, 25, 23, 30), repository)
        #expect(try await snippets(query(date(10, 25)), repository) == ["late"])
        #expect(try await snippets(query(date(10, 26)), repository).isEmpty)
    }

    @Test func datesWorkTogetherWithFiltersAndText() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let tag = ClipTag(name: "Work", color: .blue)
        try await repository.saveTag(tag)
        let link = try await add("https://example.org/deal", date(12, 14, 10), repository)
        _ = try await add("the deal text", date(12, 14, 11), repository)
        _ = try await add("https://example.org/deal/2", date(12, 15, 11), repository)
        try await repository.setTag(tag.id, true, itemID: link)
        try await repository.setPinned(true, id: link, at: date(12, 20))

        #expect(try await snippets(query(date(12, 14), text: "deal"), repository) == ["https://example.org/deal", "the deal text"])
        #expect(try await snippets(query(date(12, 14), text: "de", filter: .kind(.url)), repository) == ["https://example.org/deal"])
        #expect(try await snippets(query(date(12, 15), filter: .pinned), repository).isEmpty)
        #expect(try await snippets(query(date(12, 14), date(12, 15), filter: .tag(tag.id)), repository) == ["https://example.org/deal"])

        let month = date(12, 1)..<date(1, 1, year: 2027)
        for (text, filter, expected) in [
            ("", ClipFilter.all, [date(12, 14): 2, date(12, 15): 1]), ("text", .all, [date(12, 14): 1]),
            ("deal", .kind(.url), [date(12, 14): 1, date(12, 15): 1]), ("", .pinned, [date(12, 14): 1]), ("missing", .all, [:]),
        ] {
            // The dates of the query itself do not limit the calendar.
            let counts = try await repository.dayCounts(query(date(12, 14), text: text, filter: filter), in: month, calendar: kyiv)
            #expect(counts == expected)
        }
    }

    @Test func pagesOfDatesHaveNoGapsAndRepeats() async throws {
        let repository = try DatabaseClipRepository.temporary()
        for index in 0..<120 {
            let id = try await add("item \(index)", date(12, 14, 8).addingTimeInterval(Double(index / 3) * 60), repository)
            _ = try await add("item \(index)", date(12, 20, 8).addingTimeInterval(Double(-index)), repository)
            if index % 30 == 0 { try await repository.setPinned(true, id: id, at: date(12, 21)) }
        }
        var loaded: [ClipSummary] = []
        while true {
            let page = try await repository.list(query(date(12, 14)), after: loaded.last, limit: 7)
            loaded += page.items
            #expect(page.total == 120)
            if page.items.isEmpty { break }
        }
        #expect(loaded.map(\.id) == (try await repository.list(query(date(12, 14)))).items.map(\.id))
        #expect(Set(loaded.map(\.id)).count == 120)
    }

    @Test func migrationKeepsKnownCopies() throws {
        let queue = try DatabaseQueue()
        try Migrations.migrator.migrate(queue, upTo: "5-organizer")
        try queue.write { db in
            for (id, created, last) in [("a", date(12, 1), date(12, 9)), ("b", date(12, 3), date(12, 3))] {
                try db.execute(sql: """
                    INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                    VALUES (?, 'x', 'x', 'x', ?, 'text', ?, ?, ?)
                    """, arguments: [id, id, created, last, last])
            }
        }
        for _ in 0..<2 { try Migrations.migrator.migrate(queue) }
        let copies = try queue.read { try Row.fetchAll($0, sql: "SELECT itemID, copiedAt FROM clipboard_copies ORDER BY copiedAt").map { ($0["itemID"] as String, $0["copiedAt"] as Date) } }
        #expect(copies.map(\.0) == ["a", "b", "a"] && copies.map(\.1) == [date(12, 1), date(12, 3), date(12, 9)])
    }

    @Test func monthGridFollowsFirstWeekday() {
        var monday = kyiv, sunday = kyiv
        monday.firstWeekday = 2
        sunday.firstWeekday = 1
        // 1 December 2026 is a Tuesday.
        let grid = MonthGrid(month: date(12, 1), calendar: monday)
        #expect(grid.leadingBlanks == 1 && grid.rows == 5 && grid.days.count == 31)
        #expect(grid.day(row: 0, column: 0) == nil && grid.day(row: 0, column: 1) == date(12, 1))
        #expect(grid.day(row: 4, column: 3) == date(12, 31) && grid.day(row: 4, column: 4) == nil && grid.day(row: 1, column: 7) == nil)
        #expect(MonthGrid(month: date(12, 1), calendar: sunday).leadingBlanks == 2)
        #expect(MonthGrid(month: date(2, 1, year: 2027), calendar: monday).rows == 4)
    }

    @Test func presets() {
        func days(_ preset: DayPreset, _ today: Date) -> [Date] {
            let selection = preset.selection(today: today, calendar: kyiv)
            return [selection.first, selection.last]
        }
        let today = date(1, 3, year: 2027)
        #expect(days(.today, today) == [today, today])
        #expect(days(.yesterday, today) == [date(1, 2, year: 2027), date(1, 2, year: 2027)])
        #expect(days(.lastSevenDays, today) == [date(12, 28), today])
        #expect(days(.thisMonth, today) == [date(1, 1, year: 2027), today])
        #expect(days(.lastMonth, today) == [date(12, 1), date(12, 31)])
    }

    @Test func escapeClosesCalendarBeforeSearch() {
        #expect(EscapeAction.resolve(hasScreen: true, hasCalendar: true, queryText: "x") == .back)
        #expect(EscapeAction.resolve(hasScreen: false, hasCalendar: true, queryText: "x") == .closeCalendar)
    }
}
