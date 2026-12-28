import Foundation
import TorbynaCore

extension String {
    /// "Copy ↵" is "Copy" for VoiceOver.
    var withoutKey: String { lastIndex(of: " ").map { String(self[..<$0]) } ?? self }
}

/// Texts in the chosen interface language. Plural forms live in the string catalog.
/// SwiftUI literals such as `Text("Settings")` get the same language from the `\.locale` environment value.
struct L10n: Equatable {
    let locale: Locale

    init(_ language: AppLanguage) { locale = language.locale }
    init(locale: Locale) { self.locale = locale }

    func callAsFunction(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = locale
        return String(localized: resource)
    }

    func itemCount(_ count: Int) -> String { self("\(count) items") }
    func deletedCount(_ count: Int) -> String { count == 1 ? self("Item deleted") : self("\(count) items deleted") }

    /// "245 words · 1,532 characters", with a selection "12 of 245 words"
    func lengths(_ lengths: StyleControls.Lengths) -> String {
        if let selected = lengths.selected { return self("\(selected.words) of \(lengths.text.words) words") }
        return self("\(lengths.text.words) words") + " · " + self("\(lengths.text.letters) characters")
    }

    func time(_ label: ClipTimeLabel) -> String {
        switch label {
        case .justNow: self("just now")
        case .minutes(let count): self("\(count) min ago")
        case .hours(let count): self("\(count) hr ago")
        case .days(let count): self("\(count) days ago")
        case .clock(let date): date.formatted(.dateTime.hour().minute().locale(locale))
        }
    }

    /// Without "ago", for the rows of the list.
    func shortTime(_ label: ClipTimeLabel) -> String {
        switch label {
        case .minutes(let count): self("\(count) min")
        case .hours(let count): self("\(count) hr")
        case .days(let count): self("\(count) days")
        case .justNow, .clock: time(label)
        }
    }

    func fileCount(_ count: Int) -> String { self("\(count) files") }

    func sectionTitle(_ title: ClipSection.Title, now: Date, calendar: Calendar) -> String {
        switch title {
        case .pinned: return self("Pinned")
        case .today: return self("Today")
        case .yesterday: return self("Yesterday")
        case .day(let date):
            return self.date(date, now: now, calendar: calendar)
        }
    }

    /// "Yesterday, 22 December" or "14 December – 18 December".
    func days(_ days: DaySelection, now: Date, calendar: Calendar) -> String {
        guard days.isOneDay else {
            return "\(date(days.first, now: now, calendar: calendar)) – \(date(days.last, now: now, calendar: calendar))"
        }
        let day = date(days.first, now: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        if days.first == today { return "\(self("Today")), \(day)" }
        return days.first == calendar.day(today, offset: -1) ? "\(self("Yesterday")), \(day)" : day
    }

    /// "Yesterday" or "14.12 – 18.12", for a place without room for the full names.
    func shortDays(_ days: DaySelection, now: Date, calendar: Calendar) -> String {
        guard days.isOneDay else {
            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.defaultDigits)
            return "\(days.first.formatted(style)) – \(days.last.formatted(style))"
        }
        let today = calendar.startOfDay(for: now)
        if days.first == today { return self("Today") }
        return days.first == calendar.day(today, offset: -1) ? self("Yesterday") : date(days.first, now: now, calendar: calendar)
    }

    /// Without the year for the current one.
    func date(_ date: Date, now: Date, calendar: Calendar) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.wide)
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    /// The name of a month that stands alone: "Грудень 2026", not "грудня".
    func month(_ month: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "LLLL yyyy"
        let text = formatter.string(from: month)
        return text.prefix(1).uppercased(with: locale) + text.dropFirst()
    }

    /// Short names from the first weekday of the calendar.
    func weekdays(_ calendar: Calendar) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = locale
        let names = formatter.shortStandaloneWeekdaySymbols ?? []
        return (0..<names.count).map { names[($0 + calendar.firstWeekday - 1) % names.count] }
    }

    func pauseDetails(until: Date?, now: Date, hasItems: Bool = true) -> String {
        let minutes = until.map { max(1, Int(($0.timeIntervalSince(now) / 60).rounded(.up))) }
        let end = minutes.map { $0 == 60 ? self("Resumes in 1 hour.") : self("Resumes in \($0) minutes.") }
        return [end, hasItems ? self("Older items are still available.") : nil].compactMap(\.self).joined(separator: " ")
    }

    /// The same numbers as in Finder: 1 KB is 1000 bytes.
    func byteCount(_ count: Int) -> String {
        func number(_ unit: Double, _ digits: Int) -> String {
            (Double(count) / unit).formatted(
                FloatingPointFormatStyle<Double>(locale: locale).precision(.fractionLength(0...digits)).rounded(
                    rule: .toNearestOrAwayFromZero
                )
            )
        }
        // The limits are where the rounded number would become 1000.
        return switch count {
        case ..<1000: self("\(count) B")
        case ..<999_500: self("\(number(1e3, 0)) KB")
        case ..<999_950_000: self("\(number(1e6, 1)) MB")
        case ..<999_995_000_000: self("\(number(1e9, 2)) GB")
        default: self("\(number(1e12, 2)) TB")
        }
    }

    /// Every language is listed under its own name.
    func name(of language: AppLanguage) -> String {
        guard language != .system else { return self("System") }
        let own = language.locale
        guard let code = own.language.languageCode?.identifier, let name = own.localizedString(forLanguageCode: code) else {
            return language.rawValue
        }
        return name.prefix(1).uppercased(with: own) + name.dropFirst()
    }
}
