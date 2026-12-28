import Foundation

/// Interface language. `system` follows the language order in System Settings.
enum AppLanguage: String, CaseIterable {
    case system, english, ukrainian

    private static let defaultsKey = "interfaceLanguage"

    static func load(from defaults: UserDefaults = .app) -> AppLanguage {
        defaults.string(forKey: defaultsKey).flatMap(AppLanguage.init) ?? .system
    }

    func save(to defaults: UserDefaults = .app) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }

    /// The language decides the texts, the region from System Settings decides date and number formats.
    var locale: Locale {
        let code =
            switch self {
            case .system: Bundle.main.preferredLocalizations.first ?? "en"
            case .english: "en"
            case .ukrainian: "uk"
            }
        var components = Locale.Components(locale: .current)
        components.languageComponents = Locale.Language.Components(
            languageCode: Locale.LanguageCode(code),
            region: Locale.current.region
        )
        return Locale(components: components)
    }
}
