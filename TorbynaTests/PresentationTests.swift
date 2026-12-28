import AppKit
import Foundation
import Testing
import TorbynaCore

@testable import Torbyna

/// Ukrainian strings here are expected interface texts, not comments.
@MainActor
struct LocalizationTests {
    private let english = L10n(locale: Locale(identifier: "en_US"))
    private let ukrainian = L10n(locale: Locale(identifier: "uk_UA"))
    private let now = Date(timeIntervalSince1970: 0)

    @Test(arguments: [
        (0, "0 записів"), (1, "1 запис"), (2, "2 записи"), (4, "4 записи"), (5, "5 записів"), (11, "11 записів"),
        (12, "12 записів"), (14, "14 записів"), (21, "21 запис"), (22, "22 записи"), (25, "25 записів"), (111, "111 записів")
    ])
    func ukrainianItemCount(_ count: Int, _ expected: String) {
        #expect(ukrainian.itemCount(count) == expected)
    }

    @Test(arguments: [(0, "0 items"), (1, "1 item"), (2, "2 items"), (21, "21 items")])
    func englishItemCount(_ count: Int, _ expected: String) {
        #expect(english.itemCount(count) == expected)
    }

    @Test(arguments: [
        (1, "Item deleted", "Запис видалено"), (2, "2 items deleted", "Видалено 2 записи"), (5, "5 items deleted", "Видалено 5 записів"),
        (21, "21 items deleted", "Видалено 21 запис")
    ])
    func deletedCount(_ count: Int, _ inEnglish: String, _ inUkrainian: String) {
        #expect(L10n(.english).deletedCount(count) == inEnglish && L10n(.ukrainian).deletedCount(count) == inUkrainian)
    }

    @Test(arguments: [
        (1, "1 day ago", "1 день тому"), (3, "3 days ago", "3 дні тому"), (5, "5 days ago", "5 днів тому"),
        (21, "21 days ago", "21 день тому")
    ])
    func daysAgo(_ count: Int, _ inEnglish: String, _ inUkrainian: String) {
        #expect(english.time(.days(count)) == inEnglish)
        #expect(ukrainian.time(.days(count)) == inUkrainian)
    }

    @Test(arguments: [
        (900.0, "Resumes in 15 minutes.", "Відновиться через 15 хвилин."), (841, "Resumes in 15 minutes.", "Відновиться через 15 хвилин."),
        (120, "Resumes in 2 minutes.", "Відновиться через 2 хвилини."), (5, "Resumes in 1 minute.", "Відновиться через 1 хвилину."),
        (3600, "Resumes in 1 hour.", "Відновиться через 1 годину.")
    ])
    func pauseBanner(_ seconds: Double, _ inEnglish: String, _ inUkrainian: String) {
        let end = now.addingTimeInterval(seconds)
        #expect(english.pauseDetails(until: end, now: now) == inEnglish + " Older items are still available.")
        #expect(ukrainian.pauseDetails(until: end, now: now) == inUkrainian + " Старі записи доступні.")
        #expect(
            english.pauseDetails(until: end, now: now, hasItems: false) == inEnglish
                && english.pauseDetails(until: nil, now: now, hasItems: false).isEmpty
        )
    }

    @Test func byteCounts() {
        let counts = [
            0, 377, 999, 1_000, 1_536, 999_499, 999_500, 12_440_000, 999_949_999, 999_950_000, 1_234_567_890, 999_995_000_000,
            1_500_000_000_000
        ]
        #expect(
            counts.map(english.byteCount) == [
                "0 B", "377 B", "999 B", "1 KB", "2 KB", "999 KB", "1 MB", "12.4 MB", "999.9 MB", "1 GB", "1.23 GB", "1 TB", "1.5 TB"
            ]
        )
        #expect(
            counts.map(ukrainian.byteCount) == [
                "0 Б", "377 Б", "999 Б", "1 КБ", "2 КБ", "999 КБ", "1 МБ", "12,4 МБ", "999,9 МБ", "1 ГБ", "1,23 ГБ", "1 ТБ", "1,5 ТБ"
            ]
        )
    }

    @Test func datesFollowInterfaceLanguage() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let day = Date(timeIntervalSince1970: 1_797_552_000)  // 18 December 2026
        #expect(english.sectionTitle(.day(day), now: day, calendar: calendar) == "December 18")
        #expect(ukrainian.sectionTitle(.day(day), now: day, calendar: calendar) == "18 грудня")
    }

    @Test func languageChoiceControlsTexts() {
        #expect(L10n(.english)("Settings") == "Settings")
        #expect(L10n(.ukrainian)("Settings") == "Налаштування")
        #expect(Set(Bundle.main.localizations).isSuperset(of: ["en", "uk"]))
        #expect(["en", "uk"].contains(AppLanguage.system.locale.language.languageCode?.identifier))
        #expect(AppLanguage.allCases.map(english.name) == ["System", "English", "Українська"])
        #expect(AppLanguage.allCases.map(ukrainian.name) == ["Системна", "English", "Українська"])
    }

    @Test func languageIsSavedAndDefaultsToSystem() throws {
        let suite = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppLanguage.load(from: defaults) == .system)
        AppLanguage.ukrainian.save(to: defaults)
        #expect(AppLanguage.load(from: defaults) == .ukrainian)
        defaults.set("unknown", forKey: "interfaceLanguage")
        #expect(AppLanguage.load(from: defaults) == .system)
    }

    @Test func limitsAreSavedIncludingUnlimited() throws {
        let suite = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(RetentionLimits.load(from: defaults) == RetentionLimits(count: 500, days: 30))
        for limits in [RetentionLimits(count: nil, days: 7), RetentionLimits(count: 100, days: nil), .unlimited] {
            limits.save(to: defaults)
            #expect(RetentionLimits.load(from: defaults) == limits)
        }
    }

    @Test func excludedAppsAreEmptyAtFirstAndSaved() throws {
        let suite = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var apps = ExcludedApps.load(from: defaults)
        #expect(apps.ids.isEmpty)
        for id in ["com.example.a", "com.example.b", "com.example.a"] { apps.add(id) }
        apps.save(to: defaults)
        #expect(ExcludedApps.load(from: defaults).ids == ["com.example.a", "com.example.b"])
        apps.remove("com.example.a")
        apps.save(to: defaults)
        #expect(ExcludedApps.load(from: defaults).ids == ["com.example.b"])
    }

    @Test func modelSwitchesLanguageAtOnce() {
        let model = PanelModel(repository: nil)
        #expect(model.settings.language == .system)
        model.settings.language = .ukrainian
        #expect(model.l10n("Settings") == "Налаштування")
        model.settings.language = .english
        #expect(model.l10n("Settings") == "Settings")
    }
}

@MainActor
struct PresentationTests {
    @Test func everyTypeHasUniqueSignLabelAndColor() {
        let all = (ClipType.allOptions + [ClipType(.image), ClipType(.file)]).map { ClipPresentation($0) }
        for language in [AppLanguage.english, .ukrainian] {
            #expect(Set(all.map { $0.label(L10n(language)) }).count == all.count)
        }
        #expect(Set(all.map { "\($0.sign)" }).count == all.count)
        for presentation in all {
            #expect(NSColor(named: presentation.colorName) != nil, "\(presentation.colorName)")
            if case .symbol(let name) = presentation.sign {
                #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
            }
        }
    }

    @Test func copiedFileShowsItsType() {
        let l10n = L10n(.english)
        func label(_ names: String...) -> String { ClipPresentation(ClipType(.file), fileNames: names).label(l10n) }
        #expect(label("main.go") == "File · Go" && label("a.yml", "b.yaml") == "File · YAML" && label("a.json") == "File · JSON")
        #expect(label("Report.pdf") == "File · PDF" && label("a.go", "b.rb") == "File" && label("folder") == "File" && label() == "File")
        #expect(ClipPresentation(ClipType(.file), fileNames: ["main.go"]).sign == .monogram("GO"))
    }

    @Test func severalFilesHaveTheirOwnSigns() {
        func show(_ files: Int, _ images: Int, _ names: String..., language: AppLanguage = .english) -> (String, ClipPresentation.Sign) {
            let presentation = ClipPresentation(ClipType(.file), fileNames: names, fileSet: FileSet(files: files, images: images))
            return (presentation.label(L10n(language)), presentation.sign)
        }
        #expect(
            show(2, 2, "a.png", "b.png") == ("Images · PNG", .symbol("photo.on.rectangle.angled"))
                && show(2, 2, "a.png", "b.jpg").0 == "Images"
        )
        #expect(show(2, 0, "a.go", "b.go") == ("Files · Go", .symbol("doc.on.doc")) && show(2, 0, "a.go", "b.pdf").0 == "Files")
        #expect(show(3, 1, "a.go", "b.png", "c.go") == ("Files, images", .symbol("doc.richtext")))
        #expect(show(1, 1, "a.png") == ("File · PNG", .symbol("photo")) && show(1, 0, "a.pdf") == ("File · PDF", .symbol("doc")))
        #expect(
            show(2, 2, "a.png", "b.jpg", language: .ukrainian).0 == "Зображення"
                && show(2, 1, "a.png", "b.go", language: .ukrainian).0 == "Файли, зображення"
        )
        for name in ["photo.on.rectangle.angled", "doc.on.doc", "doc.richtext"] {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil)
        }
    }

    @Test func typeSearchFindsNamesAndExtensions() {
        let l10n = L10n(.english)
        func found(_ search: String) -> [ClipType] { ClipType.options(matching: search, l10n) }
        #expect(Set(found(" ")) == Set(ClipType.allOptions) && found("").count == ClipType.allOptions.count)
        #expect(found("yml") == [.code(.yaml)] && found("rs").first == .code(.rust) && found("C").first == .code(.c))
        #expect(found("docker") == [.code(.dockerfile), .code(.dockercompose)])
        #expect(found("qqq").isEmpty)
        #expect(ClipType.options(matching: "посил", L10n(.ukrainian)) == [ClipType(.url)])
    }

    @Test func sourceAppHasIconOnlyIfInstalled() throws {
        let finder = try #require(AppIcons.icon(of: "com.apple.finder"))
        #expect(finder.isValid && finder.size == NSSize(width: 16, height: 16))
        // Loaded once.
        #expect(AppIcons.icon(of: "com.apple.finder") === finder)
        #expect(AppIcons.icon(of: "dev.example.missing") == nil && AppIcons.icon(of: nil) == nil)
        AppIcons.forgetMissing()
        #expect(AppIcons.icon(of: "dev.example.missing") == nil && AppIcons.icon(of: "com.apple.finder") === finder)
    }

    @Test func appHasItsOwnIcons() {
        #expect(NSImage(named: "AppIcon") != nil)
        for name in ["MenuBar", "MenuBarPaused"] {
            let image = NSImage(named: name)
            #expect(image?.isTemplate == true && image?.size == NSSize(width: 18, height: 18), "\(name)")
        }
    }

    @Test func monospacedOnlyForCodeLikeTypes() {
        let proportional = ClipType.allOptions.filter { !ClipPresentation($0).isMonospaced }.map(\.kind)
        #expect(proportional == [.text, .url, .email])
    }
}
