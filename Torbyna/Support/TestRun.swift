#if DEBUG
    import AppKit

    /// A debug build started with `-testRun <name>` for checks by hand.
    /// It has its own history, key and settings, and its own pasteboard instead of the real one.
    enum TestRun {
        static let name = UserDefaults.standard.string(forKey: "testRun")
        /// Tools that click for the tester see only apps from the Dock: `-testRunInDock YES`.
        static let isInDock = name != nil && UserDefaults.standard.bool(forKey: "testRunInDock")

        static var suffix: String { name.map { ".\($0)" } ?? "" }
        @MainActor static var pasteboard: NSPasteboard {
            name == nil ? .general : NSPasteboard(name: .init("io.github.pashkowskii.Torbyna.debug\(suffix)"))
        }
    }
#endif
