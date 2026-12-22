import ApplicationServices

/// The Accessibility permission. It is needed to press ⌘V in another app and to recognize its window.
@MainActor
enum PastePermission {
    static func isGranted() -> Bool { AXIsProcessTrusted() }

    /// macOS shows its own question and adds the app to the list in System Settings.
    static func request() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}
