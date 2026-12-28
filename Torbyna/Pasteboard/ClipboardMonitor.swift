import AppKit
import TorbynaCore

/// Watches the change counter. Reads only while recording is on, macOS allows it and the active app is not excluded.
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
    private let now: () -> ContinuousClock.Instant
    private var isDenied = false
    private var lastCount: Int
    /// The apps that were active lately, the current one is the last.
    private var recentApps: [(app: SourceApp, seen: ContinuousClock.Instant)]
    private var change: Change?
    /// The formats of the last copied text, while they are being read.
    private var formatReader: FormatReader?
    private var polling: Task<Void, Never>?

    static let interval = Duration.milliseconds(200)
    /// How long an excluded app counts after the user has left it.
    static let exclusionTime = Duration.milliseconds(500)
    /// How long a cleared pasteboard may stay empty before its content comes.
    static let contentTime = Duration.seconds(3)

    /// A change whose content has not been read yet, and the apps that were active when it was noticed.
    private struct Change {
        let count: Int
        let apps: [SourceApp]
        let deadline: ContinuousClock.Instant
    }

    struct SourceApp {
        var bundleID: String?
        var name: String?
        var pid: pid_t?

        @MainActor private static var last: SourceApp?

        /// The names are slow to get, so they are asked only when the app changes.
        @MainActor static func current() -> SourceApp {
            let app = NSWorkspace.shared.frontmostApplication
            if let last, let pid = app?.processIdentifier, last.pid == pid { return last }
            let new = SourceApp(bundleID: app?.bundleIdentifier, name: app?.localizedName, pid: app?.processIdentifier)
            last = new
            return new
        }
    }

    private let formatLimit: Int

    /// The content that is already on the pasteboard is never read.
    init(
        pasteboard: NSPasteboard,
        isRecording: @escaping () -> Bool,
        isExcluded: @escaping (String) -> Bool = { _ in false },
        activeApp: @escaping () -> SourceApp = { .current() },
        windowTitle: @escaping (pid_t) -> String? = { _ in nil },
        access: (() -> NSPasteboard.AccessBehavior)? = nil,
        onAccessChange: @escaping (Bool) -> Void = { _ in },
        now: @escaping () -> ContinuousClock.Instant = { .now },
        formatLimit: Int = FormatReader.limit,
        onCapture: @escaping (ClipCapture) -> Void
    ) {
        self.formatLimit = formatLimit
        self.pasteboard = pasteboard
        self.isRecording = isRecording
        self.isExcluded = isExcluded
        self.activeApp = activeApp
        self.windowTitle = windowTitle
        self.access = access ?? { pasteboard.accessBehavior }
        self.onAccessChange = onAccessChange
        self.onCapture = onCapture
        self.now = now
        recentApps = [(activeApp(), now())]
        lastCount = pasteboard.changeCount
    }

    func start() {
        polling?.cancel()
        skipCurrent()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.interval, tolerance: .milliseconds(50))
                guard let self else { return }
                poll()
            }
        }
    }

    /// Remembers the counter without reading. Call it on every change of the recording state.
    func skipCurrent() {
        lastCount = pasteboard.changeCount
        change = nil
        stopFormats()
    }

    private func stopFormats() {
        formatReader?.stop()
        formatReader = nil
    }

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
        let apps = appsNow()
        let count = pasteboard.changeCount
        // The formats obey the same rules as the text, also when they are slow.
        if count != lastCount || !isRecording() || isDenied || apps.last?.bundleID.map(isExcluded) == true { stopFormats() }
        formatReader?.check()
        if count != lastCount {
            lastCount = count
            change = Change(count: count, apps: apps, deadline: now() + Self.contentTime)
        }
        guard let change else { return }
        self.change = nil
        guard isRecording(), !isDenied else { return }
        // The user may copy and switch to another app between two checks, so the apps before it count too.
        guard !(change.apps + apps).compactMap(\.bundleID).contains(where: isExcluded) else { return }
        let payloads = PasteboardReader.readAll(pasteboard)
        guard !payloads.isEmpty else {
            // Some apps clear the pasteboard first and write a little later, and the counter does not change again.
            if pasteboard.changeCount == count, now() < change.deadline { self.change = change }
            return
        }
        var hint: ClipSourceHint?
        var isText = false
        if case .text = payloads[0] { (hint, isText) = (self.hint(from: change.apps + apps), true) }
        let isConcealed = PasteboardReader.isConcealed(pasteboard)
        checkAccess()
        // A new copy arrived while reading. The next check takes it whole.
        guard pasteboard.changeCount == count else { return }
        let app = change.apps.last
        // After a refusal nothing more is asked for.
        if isText, !isDenied { formatReader = FormatReader(pasteboard, count: count, limit: formatLimit) }
        let date = Date()
        for (index, payload) in payloads.enumerated() {
            // The first of several images is the newest, so the list keeps their order.
            onCapture(
                ClipCapture(
                    payload,
                    sourceBundleID: app?.bundleID,
                    sourceName: app?.name,
                    hint: hint,
                    isConcealed: isConcealed,
                    date: date.addingTimeInterval(-0.002 * Double(index)),
                    formats: formatReader?.formats
                )
            )
        }
    }

    /// The active app and the ones before it: those of the last half a second and always the one of the previous check.
    private func appsNow() -> [SourceApp] {
        let time = now()
        let app = activeApp()
        let previous = recentApps.last
        recentApps.removeAll { $0.seen + Self.exclusionTime < time }
        if recentApps.isEmpty, let previous { recentApps = [previous] }
        let apps = recentApps.map(\.app) + [app]
        if let last = recentApps.last, last.app.pid == app.pid, last.app.bundleID == app.bundleID { recentApps.removeLast() }
        recentApps.append((app, time))
        return apps
    }

    /// What the editor or the window says about the type of the text. Only the type is kept, not the title.
    private func hint(from apps: [SourceApp]) -> ClipSourceHint? {
        if let language = PasteboardReader.editorLanguage(pasteboard) { return ClipSourceHint(editorLanguage: language) }
        // After a switch between apps it is not known whose window the text comes from.
        guard let pid = apps.last?.pid, apps.allSatisfy({ $0.pid == pid }) else { return nil }
        return windowTitle(pid).flatMap(ClipSourceHint.init(windowTitle:))
    }
}
