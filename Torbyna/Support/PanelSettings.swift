import Foundation
import TorbynaCore

enum AppTheme: String, CaseIterable { case system, light, dark }

/// Everything here is saved. Launch at login is not here, because macOS keeps it.
struct PanelSettings: Equatable {
    /// `nil` means unlimited.
    static let countLimits: [Int?] = [500, 200, 100, nil]
    static let dayLimits: [Int?] = [30, 7, 1, nil]

    var autoPaste = false
    var findsTextInImages = true
    var findsTextInFiles = true
    /// Blur passwords, tokens and keys on the screen.
    var hidesSecrets = true
    /// The preview shows a formatted text the way it was copied. It does not change what is pasted.
    var showsFormatting = true
    /// Pictures that a formatted text only refers to are downloaded by themselves, otherwise a button does it.
    var loadsPictures = true
    /// What stands between several texts pasted together
    var separator = ClipSeparator.newLine
    /// The sidebar of the panel shows only icons.
    var collapsesSidebar = false
    var limits = RetentionLimits(count: 500, days: 30)
    /// Empty at first: everything is saved until the user adds an app.
    var excludedApps = ExcludedApps()
    var theme = AppTheme.system
    var language = AppLanguage.system
    /// The panel opens from any app by `shortcut`.
    var opensByShortcut = true
    var shortcut = Shortcut.initial
}

extension PanelSettings {
    static func load(from defaults: UserDefaults = .app) -> PanelSettings {
        PanelSettings(
            autoPaste: loadAutoPaste(from: defaults), findsTextInImages: defaults.object(forKey: imageTextKey) as? Bool ?? true,
            findsTextInFiles: defaults.object(forKey: fileTextKey) as? Bool ?? true,
            hidesSecrets: defaults.object(forKey: secretsKey) as? Bool ?? true,
            showsFormatting: defaults.object(forKey: formattingKey) as? Bool ?? true,
            loadsPictures: defaults.object(forKey: picturesKey) as? Bool ?? true,
            separator: defaults.string(forKey: separatorKey).flatMap(ClipSeparator.init) ?? .newLine,
            collapsesSidebar: defaults.bool(forKey: sidebarKey), limits: .load(from: defaults), excludedApps: .load(from: defaults),
            theme: .load(from: defaults), language: .load(from: defaults),
            opensByShortcut: defaults.object(forKey: shortcutKey) as? Bool ?? true, shortcut: .load(from: defaults)
        )
    }

    func save(to defaults: UserDefaults = .app) {
        saveAutoPaste(to: defaults)
        defaults.set(findsTextInImages, forKey: Self.imageTextKey)
        defaults.set(findsTextInFiles, forKey: Self.fileTextKey)
        defaults.set(hidesSecrets, forKey: Self.secretsKey)
        defaults.set(showsFormatting, forKey: Self.formattingKey)
        defaults.set(loadsPictures, forKey: Self.picturesKey)
        defaults.set(separator.rawValue, forKey: Self.separatorKey)
        defaults.set(collapsesSidebar, forKey: Self.sidebarKey)
        limits.save(to: defaults)
        excludedApps.save(to: defaults)
        theme.save(to: defaults)
        language.save(to: defaults)
        defaults.set(opensByShortcut, forKey: Self.shortcutKey)
        shortcut.save(to: defaults)
    }

    private static let shortcutKey = "opensByShortcut"
    private static let sidebarKey = "collapsesSidebar"
    private static let formattingKey = "showsFormatting"
    private static let picturesKey = "loadsPictures"
    private static let separatorKey = "separatorOfTexts"
    private static let secretsKey = "hidesSecrets"
    private static let fileTextKey = "findsTextInFiles"
    private static let imageTextKey = "findsTextInImages"
    private static let autoPasteKey = "pastesAutomatically"
    static func loadAutoPaste(from defaults: UserDefaults = .app) -> Bool { defaults.bool(forKey: autoPasteKey) }
    func saveAutoPaste(to defaults: UserDefaults = .app) { defaults.set(autoPaste, forKey: Self.autoPasteKey) }
}

extension AppTheme {
    private static let key = "appearanceTheme"
    static func load(from defaults: UserDefaults = .app) -> AppTheme { defaults.string(forKey: key).flatMap(AppTheme.init) ?? .system }
    func save(to defaults: UserDefaults = .app) { defaults.set(rawValue, forKey: Self.key) }
}

/// Bundle identifiers of apps whose copies are not read.
struct ExcludedApps: Equatable {
    private static let key = "excludedBundleIDs"
    private(set) var ids: [String] = []

    mutating func add(_ id: String) { if !ids.contains(id) { ids.append(id) } }
    mutating func remove(_ id: String) { ids.removeAll { $0 == id } }

    static func load(from defaults: UserDefaults = .app) -> ExcludedApps {
        ExcludedApps(ids: defaults.stringArray(forKey: key) ?? [])
    }

    func save(to defaults: UserDefaults = .app) { defaults.set(ids, forKey: Self.key) }
}

extension RetentionLimits {
    private static let countKey = "historyCountLimit"
    private static let daysKey = "historyDayLimit"

    /// Unlimited is stored as 0, a missing value means the initial limit.
    static func load(from defaults: UserDefaults = .app) -> RetentionLimits {
        func value(_ key: String, _ initial: Int?) -> Int? {
            guard let saved = defaults.object(forKey: key) as? Int else { return initial }
            return saved > 0 ? saved : nil
        }
        let initial = PanelSettings().limits
        return RetentionLimits(count: value(countKey, initial.count), days: value(daysKey, initial.days))
    }

    func save(to defaults: UserDefaults = .app) {
        defaults.set(count ?? 0, forKey: Self.countKey)
        defaults.set(days ?? 0, forKey: Self.daysKey)
    }
}
