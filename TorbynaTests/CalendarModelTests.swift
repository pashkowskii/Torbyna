import AppKit
import Foundation
import Testing
import TorbynaCore

@testable import Torbyna

@MainActor
struct CalendarModelTests {
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: Date()) }

    private func day(_ ago: Int) -> Date { calendar.day(today, offset: -ago) }

    /// "today" now, "deal" and "note" 40 days ago, "deal" again 42 days ago.
    private func makeModel() async throws -> PanelModel {
        let repository = try DatabaseClipRepository.temporary()
        for (text, ago) in [("deal", 42), ("deal", 40), ("note", 40), ("today", 0)] {
            let date = ago == 0 ? Date() : day(ago).addingTimeInterval(12 * 3600)
            try await repository.add(ClipCapture(.text(text), date: date), limits: .unlimited)
        }
        let model = PanelModel(repository: repository, recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        return model
    }

    private func snippets(_ model: PanelModel) -> [String] { model.list.items.map(\.snippet).sorted() }

    @Test func choosingDayFiltersAtOnce() async throws {
        let model = try await makeModel()
        await model.toggleCalendar()
        #expect(model.isCalendarOpen && model.focus == .search && model.dayCounts[today] == 1)
        #expect(!model.canShowNextMonth && model.canShowPreviousMonth)
        while model.month > calendar.month(of: day(40)) { await model.showMonth(-1) }
        #expect(model.dayCounts[day(40)] == 2)
        await model.chooseDay(day(40))
        #expect(snippets(model) == ["deal", "note"] && model.isCalendarOpen)
        #expect(model.list.items.contains { $0.id == model.selection })

        // The search narrows both the list and the calendar.
        await model.search("not")
        #expect(snippets(model) == ["note"] && model.dayCounts[day(40)] == 1)
        await model.search("")
        await model.chooseDay(day(42), extending: true)
        #expect(model.selectedDays == DaySelection(day(40), day(42)))
        await model.chooseDay(day(42))
        #expect(snippets(model) == ["deal"])
        // The second click on the same day takes the choice off.
        await model.chooseDay(day(42))
        #expect(model.selectedDays == nil && model.query.dates == nil && model.list.items.count == 3)
    }

    @Test func emptyAndFutureDaysAreNotChosen() async throws {
        let model = try await makeModel()
        await model.toggleCalendar()
        await model.chooseDay(calendar.day(today, offset: 1))
        #expect(model.selectedDays == nil)
        while model.month > calendar.month(of: day(41)) { await model.showMonth(-1) }
        await model.chooseDay(day(41))
        #expect(model.selectedDays == nil)
        while model.canShowPreviousMonth { await model.showMonth(-1) }
        #expect(model.month == calendar.month(of: day(42)))
    }

    @Test func presetWithoutItemsCanBeReset() async throws {
        let model = try await makeModel()
        await model.toggleCalendar()
        await model.choose(.yesterday)
        #expect(model.content == .noMatches(canClearQuery: false, canResetFilter: true))
        await model.resetFilters()
        #expect(model.list.items.count == 3 && model.selectedDays == nil)
        await model.choose(.today)
        #expect(snippets(model) == ["today"])
    }

    @Test func keyboardControlsCalendar() async throws {
        let model = try await makeModel()
        await model.perform(.toggleCalendar)
        #expect(model.keyPlace == .history(.calendar, hasQuery: false) && model.dayCursor == today)
        await model.perform(.moveDay(7, extending: false))
        #expect(model.dayCursor == today)
        await model.perform(.moveDay(-7, extending: false))
        #expect(model.dayCursor == day(7) && model.month == calendar.month(of: day(7)) && model.selectedDays == nil)
        await model.perform(.moveDay(7, extending: true))
        #expect(model.selectedDays == DaySelection(day(7), today) && snippets(model) == ["today"])
        for _ in 0..<10 { await model.perform(.moveDay(-7, extending: false)) }
        #expect(model.dayCursor == calendar.month(of: day(42)))

        var seen: [PanelFocus] = []
        for _ in 0..<5 {
            await model.perform(.focusNext)
            seen.append(model.focus)
        }
        #expect(seen == [.list, .preview, .search, .sections, .calendar])

        // Esc closes the calendar and keeps the dates. The next opening starts from everything.
        await model.perform(.escape)
        #expect(!model.isCalendarOpen && model.focus == .search && model.selectedDays != nil)
        await model.perform(.focusPrevious)
        #expect(model.focus == .preview)
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.selectedDays == nil && model.query.dates == nil && model.list.items.count == 3)
    }

    @Test func newCopyAppearsInOpenCalendar() async throws {
        let model = try await makeModel()
        await model.toggleCalendar()
        try await model.repository?.add(ClipCapture(.text("one more")), limits: .unlimited)
        await model.historyChanged()
        #expect(model.dayCounts[today] == 2)
    }

    /// Seven days in a row, 10 pt each. The last one cannot be chosen.
    @Test func mouseChoosesDays() {
        let first = today
        var log: [String] = []
        func number(_ day: Date) -> Int { calendar.dateComponents([.day], from: first, to: day).day! }
        let view = DayMouseArea.AreaView(frame: NSRect(x: 0, y: 0, width: 70, height: 10))
        view.area = DayMouseArea { point in
            (0..<60).contains(point.x) && (0..<10).contains(point.y) ? calendar.day(first, offset: Int(point.x / 10)) : nil
        } onClick: {
            log.append("click \(number($0))\($1 ? " shift" : "")")
        } onDrag: {
            log.append("drag \(number($0.anchor))-\(number($0.end))")
        }
        func event(_ type: NSEvent.EventType, _ x: Double, _ y: Double = 5, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(
                with: type,
                location: NSPoint(x: x, y: y),
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )!
        }
        func gesture(_ points: [(Double, Double)], _ flags: NSEvent.ModifierFlags = []) -> [String] {
            log = []
            view.mouseDown(with: event(.leftMouseDown, points[0].0, points[0].1, flags))
            for (x, y) in points.dropFirst() { view.mouseDragged(with: event(.leftMouseDragged, x, y, flags)) }
            view.mouseUp(with: event(.leftMouseUp, points.last!.0, points.last!.1, flags))
            return log
        }
        #expect(gesture([(15, 5)]) == ["click 1"])
        #expect(gesture([(15, 5), (17, 6)]) == ["click 1"])
        #expect(gesture([(15, 5)], .shift) == ["click 1 shift"])
        #expect(gesture([(65, 5)]).isEmpty)
        // Leaving the days changes nothing, and going back to the first day keeps only it.
        #expect(gesture([(35, 5), (25, 5), (24, 5), (5, 5), (5, -40), (65, 5), (35, 5)]) == ["drag 3-2", "drag 3-0", "drag 3-3"])
    }

    @Test func textsOfDates() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        calendar.firstWeekday = 2
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day))!
        }
        let now = date(2026, 12, 23).addingTimeInterval(3600)
        let uk = L10n(.ukrainian)
        let en = L10n(.english)
        #expect(
            uk.month(date(2026, 12, 1), calendar: calendar) == "Грудень 2026"
                && en.month(date(2026, 12, 1), calendar: calendar) == "December 2026"
        )
        #expect(
            uk.weekdays(calendar).first?.lowercased() == "пн" && en.weekdays(calendar) == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        )
        #expect(uk.days(DaySelection(date(2026, 12, 22)), now: now, calendar: calendar) == "Вчора, 22 грудня")
        #expect(uk.days(DaySelection(date(2026, 12, 18), date(2026, 12, 14)), now: now, calendar: calendar) == "14 грудня – 18 грудня")
        #expect(en.days(DaySelection(date(2025, 12, 14)), now: now, calendar: calendar).contains("2025"))
        #expect([0, 1, 3, 4, 7, 8, 500].map(CalendarView.dots) == [0, 1, 1, 2, 2, 3, 3])
    }
}
