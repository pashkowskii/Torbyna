import TorbynaCore

enum AppTheme: CaseIterable { case system, light, dark }

/// Only the language is saved, the rest lives in memory.
struct PanelSettings: Equatable {
    static let countLimits = [500, 200, 100]
    static let dayLimits = [30, 7, 1]

    var autoPaste = false
    var launchAtLogin = false
    var countLimit = 500
    var dayLimit = 30
    /// The example from the design snapshot. The initial list still has to be agreed on.
    var excludedBundleIDs = ["com.apple.Passwords"]
    var theme = AppTheme.system
    var language = AppLanguage.system
}
