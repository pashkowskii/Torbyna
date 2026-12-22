import AppKit
import TorbynaCore

/// Watches the change counter of the given pasteboard.
/// Content is read only while recording is on and the active app is not excluded.
@MainActor
final class ClipboardMonitor {
    private let pasteboard: NSPasteboard
    private let isRecording: () -> Bool
    private let isExcluded: (String) -> Bool
    private let activeApp: () -> SourceApp
    private let onCapture: (ClipCapture) -> Void
    private var lastCount: Int
    private var lastApp: SourceApp
    private var polling: Task<Void, Never>?

    struct SourceApp {
        var bundleID: String?
        var name: String?

        @MainActor static func current() -> SourceApp {
            let app = NSWorkspace.shared.frontmostApplication
            return SourceApp(bundleID: app?.bundleIdentifier, name: app?.localizedName)
        }
    }

    /// The content that is already on the pasteboard is never read.
    init(
        pasteboard: NSPasteboard,
        isRecording: @escaping () -> Bool,
        isExcluded: @escaping (String) -> Bool = { _ in false },
        activeApp: @escaping () -> SourceApp = { .current() },
        onCapture: @escaping (ClipCapture) -> Void
    ) {
        self.pasteboard = pasteboard
        self.isRecording = isRecording
        self.isExcluded = isExcluded
        self.activeApp = activeApp
        self.onCapture = onCapture
        lastApp = activeApp()
        lastCount = pasteboard.changeCount
    }

    func start() {
        polling?.cancel()
        skipCurrent()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.poll()
            }
        }
    }

    /// Remembers the counter without reading. Call it on every change of the recording state.
    func skipCurrent() { lastCount = pasteboard.changeCount }

    func poll() {
        let app = activeApp()
        let apps = [lastApp, app]
        lastApp = app
        let count = pasteboard.changeCount
        guard count != lastCount else { return }
        lastCount = count
        guard isRecording() else { return }
        // The user may copy and switch to another app between two checks, so the previous app counts too.
        guard !apps.compactMap(\.bundleID).contains(where: isExcluded) else { return }
        let payload = PasteboardReader.read(pasteboard)
        // A new copy arrived while reading. The next check takes it whole.
        guard pasteboard.changeCount == count, let payload else { return }
        onCapture(ClipCapture(payload, sourceBundleID: app.bundleID, sourceName: app.name))
    }
}
