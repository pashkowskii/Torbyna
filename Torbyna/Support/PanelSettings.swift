import Foundation
import TorbynaCore

enum AppTheme: CaseIterable { case system, light, dark }

/// The language and the limits are saved.
struct PanelSettings: Equatable {
    /// `nil` means unlimited.
    static let countLimits: [Int?] = [500, 200, 100, nil]
    static let dayLimits: [Int?] = [30, 7, 1, nil]

    var autoPaste = false
    var launchAtLogin = false
    var limits = RetentionLimits(count: 500, days: 30)
    var theme = AppTheme.system
    var language = AppLanguage.system
}

extension RetentionLimits {
    private static let countKey = "historyCountLimit"
    private static let daysKey = "historyDayLimit"

    /// Unlimited is stored as 0, a missing value means the initial limit.
    static func load(from defaults: UserDefaults = .standard) -> RetentionLimits {
        func value(_ key: String, _ initial: Int?) -> Int? {
            guard let saved = defaults.object(forKey: key) as? Int else { return initial }
            return saved > 0 ? saved : nil
        }
        let initial = PanelSettings().limits
        return RetentionLimits(count: value(countKey, initial.count), days: value(daysKey, initial.days))
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(count ?? 0, forKey: Self.countKey)
        defaults.set(days ?? 0, forKey: Self.daysKey)
    }
}
