import Foundation
import TorbynaCore

/// Texts in the chosen interface language. Plural forms live in the string catalog.
/// SwiftUI literals such as `Text("Back")` get the same language from the `\.locale` environment value.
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

    func time(_ label: ClipTimeLabel) -> String {
        switch label {
        case .justNow: self("just now")
        case .minutes(let count): self("\(count) min ago")
        case .hours(let count): self("\(count) hr ago")
        case .days(let count): self("\(count) days ago")
        case .clock(let date): date.formatted(.dateTime.hour().minute().locale(locale))
        }
    }

    func sectionTitle(_ title: ClipSection.Title, now: Date, calendar: Calendar) -> String {
        switch title {
        case .pinned: return self("Pinned")
        case .today: return self("Today")
        case .yesterday: return self("Yesterday")
        case .day(let date):
            let style = Date.FormatStyle(locale: locale, calendar: calendar).day().month(.wide)
            let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
            return date.formatted(sameYear ? style : style.year())
        }
    }

    func pauseDetails(until: Date?, now: Date) -> String {
        guard let until else { return self("Older items are still available.") }
        let minutes = max(1, Int((until.timeIntervalSince(now) / 60).rounded(.up)))
        return minutes == 60
            ? self("Resumes in 1 hour. Older items are still available.")
            : self("Resumes in \(minutes) minutes. Older items are still available.")
    }

    func byteCount(_ count: Int) -> String {
        let number = FloatingPointFormatStyle<Double>(locale: locale).precision(.fractionLength(0...1))
        return switch count {
        case ..<1024: self("\(count) B")
        case ..<(1024 * 1024): self("\((Double(count) / 1024).formatted(number)) KB")
        default: self("\((Double(count) / 1_048_576).formatted(number)) MB")
        }
    }

    /// Every language is listed under its own name.
    func name(of language: AppLanguage) -> String {
        guard language != .system else { return self("System") }
        let own = language.locale
        guard let code = own.language.languageCode?.identifier, let name = own.localizedString(forLanguageCode: code) else { return language.rawValue }
        return name.prefix(1).uppercased(with: own) + name.dropFirst()
    }
}
