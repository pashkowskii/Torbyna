import Foundation

/// The days chosen in the calendar. All dates are starts of days.
public struct DaySelection: Hashable, Sendable {
    /// The day where the choice began. An extension keeps it.
    public let anchor: Date
    public let end: Date

    public init(_ anchor: Date, _ end: Date? = nil) {
        self.anchor = anchor
        self.end = end ?? anchor
    }

    public var first: Date { min(anchor, end) }
    public var last: Date { max(anchor, end) }
    public var isOneDay: Bool { anchor == end }
    public func contains(_ day: Date) -> Bool { first <= day && day <= last }

    /// The moments from the start of the first day to the start of the day after the last one.
    /// A day may last 23 or 25 hours, so the calendar counts it.
    public func moments(_ calendar: Calendar) -> Range<Date> { first..<calendar.day(last, offset: 1) }
}

public enum DayPreset: CaseIterable, Sendable {
    case today, yesterday, lastSevenDays, thisMonth, lastMonth

    public func selection(today: Date, calendar: Calendar) -> DaySelection {
        let month = calendar.month(of: today)
        return switch self {
        case .today: DaySelection(today)
        case .yesterday: DaySelection(calendar.day(today, offset: -1))
        case .lastSevenDays: DaySelection(calendar.day(today, offset: -6), today)
        case .thisMonth: DaySelection(month, today)
        case .lastMonth: DaySelection(calendar.month(month, offset: -1), calendar.day(month, offset: -1))
        }
    }
}

/// One month of the calendar.
public struct MonthGrid: Equatable, Sendable {
    public let days: [Date]
    /// Empty cells before the first day.
    public let leadingBlanks: Int

    /// The first weekday comes from the calendar, which follows the settings of the Mac.
    public init(month: Date, calendar: Calendar) {
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
        days = (0..<count).map { calendar.day(month, offset: $0) }
        leadingBlanks = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
    }

    public var rows: Int { (leadingBlanks + days.count + 6) / 7 }

    /// The day in a cell. `nil` outside the month.
    public func day(row: Int, column: Int) -> Date? {
        guard (0..<7).contains(column), row >= 0 else { return nil }
        let index = row * 7 + column - leadingBlanks
        return days.indices.contains(index) ? days[index] : nil
    }
}

extension Calendar {
    /// The start of the day that is `offset` days away.
    public func day(_ day: Date, offset: Int) -> Date {
        // Noon exists on every day, midnight may be skipped by a clock change.
        let noon = date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        return startOfDay(for: date(byAdding: .day, value: offset, to: noon) ?? noon)
    }

    /// The start of the month that contains the date.
    public func month(of date: Date) -> Date { dateInterval(of: .month, for: date)?.start ?? startOfDay(for: date) }

    public func month(_ month: Date, offset: Int) -> Date { self.month(of: date(byAdding: .month, value: offset, to: month) ?? month) }
}
