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
    /// In the order of copying. A copy stays here until it is written.
    private var unsaved: [Int: ClipCapture] = [:]
    private var lastNumber = 0
    private var writing: Set<Int> = [], failed: Set<Int> = []
    private var unsavedFormats: [UUID: ClipFormats] = [:]
    /// The formats of a text come after it. `false` means that they were not written.
    var onFormats: (UUID, Bool) async -> Void = { _, _ in }
    private(set) var repository: DatabaseClipRepository?
    /// Why the history did not open, if there is something to say about it
    private(set) var openingError: ClipRepositoryError?

    init(folder: URL, keys: any HistoryKeyStore, limits: @escaping () -> RetentionLimits) {
        self.folder = folder
        self.keys = keys
        self.limits = limits
    }

    /// `false` means that the database did not open. Its files stay as they are.
    func open() async -> Bool {
        if repository == nil {
            let folder = folder
            let keys = keys
            openingError = nil
            do {
                repository = try await Task.detached { try DatabaseClipRepository(folder: folder, keys: keys) }.value
            } catch {
                openingError = error as? ClipRepositoryError
            }
        }
        return repository != nil
    }

    func applyLimits() async -> Bool {
        guard let repository else { return false }
        return (try? await repository.enforce(limits(), at: Date())) != nil
    }

    /// Some copies could not be written and wait for the next try.
    var hasFailed: Bool { !failed.isEmpty || !unsavedFormats.isEmpty }

    func save(_ capture: ClipCapture) async {
        lastNumber += 1
        unsaved[lastNumber] = capture
        await saveWaiting()
    }

    /// Tries every waiting copy once, so one that cannot be written does not hold up the others.
    func saveWaiting() async {
        guard let repository else { return }
        for number in unsaved.keys.sorted() {
            guard let capture = unsaved[number], writing.insert(number).inserted else { continue }
            defer { writing.remove(number) }
            do {
                if let id = try await repository.add(capture, limits: limits()), let formats = capture.formats {
                    wait(for: formats, of: id)
                }
                unsaved[number] = nil
                failed.remove(number)
            } catch {
                failed.insert(number)
            }
        }
        for id in unsavedFormats.keys { await saveFormats(of: id) }
    }

    /// Writes what still waits when the app quits. It does not need the main thread. `nil` if nothing waits.
    func lastTry() -> (@Sendable () async -> Void)? {
        guard let repository, !unsaved.isEmpty || !unsavedFormats.isEmpty else { return nil }
        let copies = unsaved.sorted { $0.key < $1.key }.map(\.value)
        let formats = unsavedFormats
        let limits = limits()
        return {
            for copy in copies { _ = try? await repository.add(copy, limits: limits) }
            for (id, formats) in formats { try? await repository.setFormats(formats, id: id) }
        }
    }

    private func wait(for formats: AsyncStream<ClipFormats>, of id: UUID) {
        Task {
            for await formats in formats {
                unsavedFormats[id] = formats
                await onFormats(id, await saveFormats(of: id))
            }
        }
    }

    @discardableResult
    private func saveFormats(of id: UUID) async -> Bool {
        guard let repository, let formats = unsavedFormats.removeValue(forKey: id) else { return false }
        do {
            try await repository.setFormats(formats, id: id)
            return true
        } catch {
            // Newer formats of the same text may have come meanwhile.
            if unsavedFormats[id] == nil { unsavedFormats[id] = formats }
            return false
        }
    }
}
