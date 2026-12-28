import Foundation
import Observation
import TorbynaCore

/// How large the copied files in the preview are now
@MainActor @Observable
final class FileSizes {
    /// A file that is still being counted is not here.
    private(set) var known: [URL: FileSize] = [:]
    @ObservationIgnored private var count: (urls: [URL], task: Task<Void, Never>)?

    /// Files may change at any time, so they are counted whenever they are shown. The old numbers stay until the new ones come.
    func start(_ urls: [URL]) {
        // A large folder is not started again because something else was copied meanwhile.
        guard count?.urls != urls else { return }
        stop()
        guard !urls.isEmpty else { return }
        let wanted = Set(urls)
        if known.contains(where: { !wanted.contains($0.key) }) { known = known.filter { wanted.contains($0.key) } }
        count = (
            urls,
            Task { [weak self] in
                for await new in FileSize.sizes(of: urls) {
                    guard let self, !Task.isCancelled else { return }
                    let all = known.merging(new) { $1 }
                    if known != all { known = all }
                }
                if !Task.isCancelled { self?.count = nil }
            }
        )
    }

    func stop() {
        count?.task.cancel()
        count = nil
    }

    func wait() async { await count?.task.value }

    /// "3 files · 12.4 MB". The size of a single file says enough. Nothing is said about its size until it is counted.
    func facts(_ urls: [URL], _ l10n: L10n) -> String? {
        let size = FileSize.total(of: urls, in: known).map(l10n.byteCount)
        guard urls.count == 1 else { return [l10n.fileCount(urls.count), size].compactMap(\.self).joined(separator: " · ") }
        return size ?? (known[urls[0]] == nil ? nil : l10n.fileCount(1))
    }
}
