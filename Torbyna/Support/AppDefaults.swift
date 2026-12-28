import Foundation

extension UserDefaults {
    /// Debug builds keep their own settings, like their own history.
    /// Consent given to made-up data must not turn on recording of the real pasteboard.
    static var app: UserDefaults {
        #if DEBUG
            UserDefaults(suiteName: "io.github.pashkowskii.Torbyna.debug" + TestRun.suffix) ?? .standard
        #else
            .standard
        #endif
    }
}
