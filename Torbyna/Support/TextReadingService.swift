import Foundation
import TorbynaCore

/// Reads the text of saved images or files in the background, one at a time, from the newest to the oldest.
@MainActor
final class TextReadingService {
    /// What to read and where to keep the result.
    struct Work: Sendable {
        /// Reads the next one and returns how to save it. `nil` if everything has been read.
        let readNext: @Sendable (DatabaseClipRepository) async throws -> (@Sendable () async throws -> Void)?
        let forgetAll: @Sendable (DatabaseClipRepository) async throws -> Void
    }

    private let work: Work
    private let isEnabled: () -> Bool
    private let onChange: () async -> Void
    private var task: Task<Void, Never>?
    private var hasNewWork = false

    init(_ work: Work, isEnabled: @escaping () -> Bool, onChange: @escaping () async -> Void) {
        self.work = work
        self.isEnabled = isEnabled
        self.onChange = onChange
    }

    /// Call it after opening the history and after every copy.
    func start(_ repository: DatabaseClipRepository) {
        guard isEnabled() else { return }
        hasNewWork = true
        guard task == nil else { return }
        task = Task(priority: .utility) {
            while hasNewWork, canContinue {
                hasNewWork = false
                await readAll(repository)
            }
            task = nil
        }
    }

    /// Turning the search off also forgets the text that has already been read.
    func settingChanged(_ repository: DatabaseClipRepository) async {
        guard !isEnabled() else { return start(repository) }
        task?.cancel()
        await task?.value
        // The user may have turned it on again meanwhile.
        guard !isEnabled() else { return start(repository) }
        try? await work.forgetAll(repository)
        await onChange()
        start(repository)
    }

    private var canContinue: Bool { !Task.isCancelled && isEnabled() }

    private func readAll(_ repository: DatabaseClipRepository) async {
        while canContinue, let save = try? await work.readNext(repository) {
            guard canContinue else { return }
            // Without saving, the same one would come again and again.
            guard (try? await save()) != nil else { return }
            await onChange()
        }
    }
}

extension TextReadingService.Work {
    static func images(_ recognize: @escaping @Sendable (Data) throws -> RecognizedText = TextRecognizer.recognize) -> Self {
        Self(
            readNext: { repository in
                guard let image = try await repository.nextUnreadImage() else { return nil }
                let result = await inBackground { try? recognize(image.data) }
                return { try await repository.saveImageText(result?.text, secretAreas: result?.secretAreas ?? [], for: image) }
            },
            forgetAll: { try await $0.removeImageTexts() }
        )
    }

    static func files(_ read: @escaping @Sendable (URL) -> String? = { FileTextReader.read($0) }) -> Self {
        Self(
            readNext: { repository in
                guard let file = try await repository.nextUnreadFile() else { return nil }
                let text = await inBackground { read(file.url) }
                return { try await repository.saveFileText(text, for: file) }
            },
            forgetAll: { try await $0.removeFileTexts() }
        )
    }

    /// Pictures among copied files
    static func imageFiles(_ recognize: @escaping @Sendable (Data) throws -> RecognizedText = TextRecognizer.recognize) -> Self {
        Self(
            readNext: { repository in
                guard let file = try await repository.nextUnreadImageFile() else { return nil }
                let result = await inBackground { file.imageData().flatMap { try? recognize($0) } }
                return { try await repository.saveImageFileText(result?.text, secretAreas: result?.secretAreas ?? [], for: file) }
            },
            forgetAll: { try await $0.removeImageFileTexts() }
        )
    }

    /// Only the places of passwords are kept. The text of these pictures is not a part of the search.
    static func pictures(_ recognize: @escaping @Sendable (Data) throws -> RecognizedText = TextRecognizer.recognize) -> Self {
        Self(
            readNext: { repository in
                guard let picture = try await repository.nextUnreadPicture() else { return nil }
                let areas = await inBackground { try? recognize(picture.data).secretAreas }
                return { try await repository.savePictureSecrets(areas ?? [], for: picture) }
            },
            forgetAll: { _ in }
        )
    }

    /// On threads of its own, see `ReadingThreads`. Turning the search off also stops a long file in the middle.
    private static func inBackground<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        let task = Task.detached(executorPreference: ReadingThreads.shared, priority: .utility, operation: work)
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
