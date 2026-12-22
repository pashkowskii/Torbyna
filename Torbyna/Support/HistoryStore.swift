import Foundation
import TorbynaCore

/// Opens the saved history and writes copies to it. Copies that could not be written wait for another try.
@MainActor
final class HistoryStore {
    /// Debug builds have their own folder, so made-up data never mixes with the real history.
    static var defaultFolder: URL {
        #if DEBUG
        let name = "Torbyna Debug"
        #else
        let name = "Torbyna"
        #endif
        return .applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
    }

    private let folder: URL
    private let limits: () -> RetentionLimits
    private var unsaved: [ClipCapture] = []
    private(set) var repository: DatabaseClipRepository?

    init(folder: URL, limits: @escaping () -> RetentionLimits) {
        self.folder = folder
        self.limits = limits
    }

    /// `false` means that the database did not open. Its files stay as they are.
    func open() async -> Bool {
        if repository == nil {
            let folder = folder
            repository = try? await Task.detached { try DatabaseClipRepository(folder: folder) }.value
        }
        return repository != nil
    }

    func applyLimits() async -> Bool {
        guard let repository else { return false }
        return (try? await repository.enforce(limits(), at: Date())) != nil
    }

    /// `false` means that the copy was not written.
    func save(_ capture: ClipCapture) async -> Bool {
        unsaved.append(capture)
        return await saveWaiting()
    }

    func saveWaiting() async -> Bool {
        guard let repository else { return false }
        while let capture = unsaved.first {
            unsaved.removeFirst()
            do {
                try await repository.add(capture, limits: limits())
            } catch {
                unsaved.insert(capture, at: 0)
                return false
            }
        }
        return true
    }
}
