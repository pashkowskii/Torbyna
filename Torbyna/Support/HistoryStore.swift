import Foundation
import TorbynaCore

/// Opens the saved history and writes copies to it. Copies that could not be written wait for another try.
@MainActor
final class HistoryStore {
    /// Debug builds have their own folder, so made-up data never mixes with the real history.
    static var defaultFolder: URL {
        #if DEBUG
        let name = "Torbyna Debug" + TestRun.suffix
        #else
        let name = "Torbyna"
        #endif
        return .applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
    }

    /// The encryption key has the same separation.
    static var defaultKeys: KeychainKeyStore {
        #if DEBUG
        KeychainKeyStore(service: "io.github.pashkowskii.Torbyna.debug\(TestRun.suffix).history")
        #else
        KeychainKeyStore(service: "io.github.pashkowskii.Torbyna.history")
        #endif
    }

    private let folder: URL
    private let keys: any HistoryKeyStore
    private let limits: () -> RetentionLimits
    private var unsaved: [ClipCapture] = []
    private var unsavedFormats: [UUID: ClipFormats] = [:]
    /// The formats of a text come after it. `false` means that they were not written.
    var onFormats: (UUID, Bool) async -> Void = { _, _ in }
    private(set) var repository: DatabaseClipRepository?
    /// The history did not open because of the keychain, not because of the database.
    private(set) var isKeyUnavailable = false

    init(folder: URL, keys: any HistoryKeyStore, limits: @escaping () -> RetentionLimits) {
        self.folder = folder
        self.keys = keys
        self.limits = limits
    }

    /// `false` means that the database did not open. Its files stay as they are.
    func open() async -> Bool {
        if repository == nil {
            let folder = folder, keys = keys
            isKeyUnavailable = false
            do {
                repository = try await Task.detached { try DatabaseClipRepository(folder: folder, keys: keys) }.value
            } catch {
                isKeyUnavailable = error as? ClipRepositoryError == .keyUnavailable
            }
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
                if let id = try await repository.add(capture, limits: limits()), let formats = capture.formats { wait(for: formats, of: id) }
            } catch {
                unsaved.insert(capture, at: 0)
                return false
            }
        }
        return await saveFormats()
    }

    private func wait(for formats: AsyncStream<ClipFormats>, of id: UUID) {
        Task {
            for await formats in formats {
                unsavedFormats[id] = formats
                await onFormats(id, await saveFormats())
            }
        }
    }

    private func saveFormats() async -> Bool {
        guard let repository else { return false }
        while let (id, formats) = unsavedFormats.popFirst() {
            do {
                try await repository.setFormats(formats, id: id)
            } catch {
                // Newer formats of the same text may have come meanwhile.
                if unsavedFormats[id] == nil { unsavedFormats[id] = formats }
                return false
            }
        }
        return true
    }
}
