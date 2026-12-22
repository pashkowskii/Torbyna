import AppKit
import TorbynaCore

/// Watches the change counter of the given pasteboard. Content is read only while recording is on.
@MainActor
final class ClipboardMonitor {
    private let pasteboard: NSPasteboard
    private let isRecording: () -> Bool
    private let onCapture: (ClipCapture) -> Void
    private var lastCount: Int
    private var polling: Task<Void, Never>?

    /// The content that is already on the pasteboard is never read.
    init(pasteboard: NSPasteboard, isRecording: @escaping () -> Bool, onCapture: @escaping (ClipCapture) -> Void) {
        self.pasteboard = pasteboard
        self.isRecording = isRecording
        self.onCapture = onCapture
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
        let count = pasteboard.changeCount
        guard count != lastCount else { return }
        lastCount = count
        guard isRecording() else { return }
        let app = NSWorkspace.shared.frontmostApplication
        let payload = PasteboardReader.read(pasteboard)
        // A new copy arrived while reading. The next check takes it whole.
        guard pasteboard.changeCount == count, let payload else { return }
        onCapture(ClipCapture(payload, sourceBundleID: app?.bundleIdentifier, sourceName: app?.localizedName))
    }
}
