import AppKit
import TorbynaCore

/// Watches the change counter of the given pasteboard.
/// Content is read only while recording is on, macOS allows it and the active app is not excluded.
@MainActor
final class ClipboardMonitor {
    private let pasteboard: NSPasteboard
    private let isRecording: () -> Bool
    private let isExcluded: (String) -> Bool
    private let activeApp: () -> SourceApp
    private let windowTitle: (pid_t) -> String?
    private let access: () -> NSPasteboard.AccessBehavior
    private let onAccessChange: (Bool) -> Void
    private let onCapture: (ClipCapture) -> Void
    private var isDenied = false
    private var lastCount: Int
    private var lastApp: SourceApp
    private var polling: Task<Void, Never>?

    struct SourceApp {
        var bundleID: String?
        var name: String?
        var pid: pid_t?

        @MainActor static func current() -> SourceApp {
            let app = NSWorkspace.shared.frontmostApplication
            return SourceApp(bundleID: app?.bundleIdentifier, name: app?.localizedName, pid: app?.processIdentifier)
        }
    }

    /// The content that is already on the pasteboard is never read.
    init(
        pasteboard: NSPasteboard,
        isRecording: @escaping () -> Bool,
        isExcluded: @escaping (String) -> Bool = { _ in false },
        activeApp: @escaping () -> SourceApp = { .current() },
        windowTitle: @escaping (pid_t) -> String? = { _ in nil },
        access: (() -> NSPasteboard.AccessBehavior)? = nil,
        onAccessChange: @escaping (Bool) -> Void = { _ in },
        onCapture: @escaping (ClipCapture) -> Void
    ) {
        self.pasteboard = pasteboard
        self.isRecording = isRecording
        self.isExcluded = isExcluded
        self.activeApp = activeApp
        self.windowTitle = windowTitle
        self.access = access ?? { pasteboard.accessBehavior }
        self.onAccessChange = onAccessChange
        self.onCapture = onCapture
        lastApp = activeApp()
        lastCount = pasteboard.changeCount
    }

    func start() {
        polling?.cancel()
        skipCurrent()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500), tolerance: .milliseconds(100))
                self?.poll()
            }
        }
    }

    /// Remembers the counter without reading. Call it on every change of the recording state.
    func skipCurrent() { lastCount = pasteboard.changeCount }

    /// "Ask" also counts as denied: macOS would show a question about every copy.
    /// In the initial state one read is allowed, so that macOS asks and lists the app in System Settings.
    private func checkAccess() {
        let isDenied = isRecording() && [.ask, .alwaysDeny].contains(access())
        guard isDenied != self.isDenied else { return }
        self.isDenied = isDenied
        onAccessChange(isDenied)
    }

    func poll() {
        checkAccess()
        let app = activeApp()
        let apps = [lastApp, app]
        lastApp = app
        let count = pasteboard.changeCount
        guard count != lastCount else { return }
        lastCount = count
        guard isRecording(), !isDenied else { return }
        // The user may copy and switch to another app between two checks, so the previous app counts too.
        guard !apps.compactMap(\.bundleID).contains(where: isExcluded) else { return }
        let payload = PasteboardReader.read(pasteboard)
        var hint: ClipSourceHint?
        if case .text = payload { hint = self.hint(from: apps) }
        let isConcealed = PasteboardReader.isConcealed(pasteboard)
        checkAccess()
        // A new copy arrived while reading. The next check takes it whole.
        guard pasteboard.changeCount == count, let payload else { return }
        onCapture(ClipCapture(payload, sourceBundleID: app.bundleID, sourceName: app.name, hint: hint, isConcealed: isConcealed))
    }

    /// What the editor or the window says about the type of the text. Only the type is kept, not the title.
    private func hint(from apps: [SourceApp]) -> ClipSourceHint? {
        if let language = PasteboardReader.editorLanguage(pasteboard) { return ClipSourceHint(editorLanguage: language) }
        // After a switch between apps it is not known whose window the text comes from.
        guard let pid = apps[1].pid, apps[0].pid == pid else { return nil }
        return windowTitle(pid).flatMap(ClipSourceHint.init(windowTitle:))
    }
}
