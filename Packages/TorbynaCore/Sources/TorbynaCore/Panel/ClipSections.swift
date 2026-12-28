import Foundation

public struct ClipSection: Equatable, Sendable, Identifiable {
    public enum Title: Hashable, Sendable {
        case pinned, today, yesterday
        case day(Date)
    }

    public let title: Title
    public let items: [ClipSummary]
    public var id: Title { title }

    /// Splits an already sorted list into groups and keeps the order.
    public static func split(_ items: [ClipSummary], now: Date, calendar: Calendar) -> [ClipSection] {
        var sections: [(Title, [ClipSummary])] = []
        for item in items {
            let title = title(for: item, now: now, calendar: calendar)
            if sections.last?.0 == title {
                sections[sections.count - 1].1.append(item)
            } else {
                sections.append((title, [item]))
            }
        }
        return sections.map { ClipSection(title: $0.0, items: $0.1) }
    }

    private static func title(for item: ClipSummary, now: Date, calendar: Calendar) -> Title {
        if item.isPinned { return .pinned }
        let day = calendar.startOfDay(for: item.lastCopiedAt)
        let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day ?? 0
        return days <= 0 ? .today : days == 1 ? .yesterday : .day(day)
    }
}

/// The time label of a row. The interface builds the text.
public enum ClipTimeLabel: Equatable, Sendable {
    case justNow
    case minutes(Int)
    case hours(Int)
    case days(Int)
    case clock(Date)

    /// Pinned items stand apart, so their time is always relative. Others older than an hour show the time of day, their group has the day.
    public static func make(for item: ClipSummary, now: Date, calendar: Calendar) -> ClipTimeLabel {
        make(copiedAt: item.lastCopiedAt, isPinned: item.isPinned, now: now, calendar: calendar)
    }

    public static func make(copiedAt: Date, isPinned: Bool, now: Date, calendar: Calendar) -> ClipTimeLabel {
        let minutes = Int(now.timeIntervalSince(copiedAt) / 60)
        if minutes < 1 { return .justNow }
        if minutes < 60 { return .minutes(minutes) }
        guard isPinned else { return .clock(copiedAt) }
        let days =
            calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: copiedAt),
                to: calendar.startOfDay(for: now)
            ).day ?? 0
        return days < 1 ? .hours(minutes / 60) : .days(days)
    }
}
