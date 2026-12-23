import Foundation
import TorbynaCore

/// Reads the text of saved images in the background, one image at a time, from the newest to the oldest.
@MainActor
final class ImageTextService {
    private let isEnabled: () -> Bool
    private let onChange: () async -> Void
    private let recognize: @Sendable (Data) throws -> RecognizedText
    private var task: Task<Void, Never>?
    private var hasNewWork = false

    init(
        isEnabled: @escaping () -> Bool,
        recognize: @escaping @Sendable (Data) throws -> RecognizedText = TextRecognizer.recognize,
        onChange: @escaping () async -> Void
    ) {
        self.isEnabled = isEnabled
        self.recognize = recognize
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
        try? await repository.removeImageTexts()
        await onChange()
        start(repository)
    }

    private var canContinue: Bool { !Task.isCancelled && isEnabled() }

    private func readAll(_ repository: DatabaseClipRepository) async {
        while canContinue, let image = try? await repository.nextUnreadImage() {
            let recognize = recognize
            let result = await Task.detached(priority: .utility) { try? recognize(image.data) }.value
            guard canContinue else { return }
            // Without saving, the same image would come again and again.
            guard (try? await repository.saveImageText(result?.text, secretAreas: result?.secretAreas ?? [], for: image)) != nil else { return }
            await onChange()
        }
    }
}
