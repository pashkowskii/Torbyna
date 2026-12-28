import Foundation
import Observation
import TorbynaCore

/// Unused changes of a formatted text. The result is written after every pause in typing, so Enter usually finds it ready.
@MainActor @Observable
final class FormattedDraft {
    /// What the item looks like without the changes
    let original: FormattedText
    @ObservationIgnored private(set) var text: EditedText
    /// Something that can be pasted
    private(set) var hasLetters = true
    /// Without any style it is a plain text again.
    private(set) var hasStyles = true
    /// The places of passwords when the text rested the last time. The view moves them while the user types, so they do not change with every letter.
    private(set) var hidden: [NSRange]?
    @ObservationIgnored private var hiddenVersion = -1
    private(set) var hasSecrets: Bool
    /// The size of the plain text, as in the header of the preview. It is counted when the text rests.
    private(set) var byteCount: Int
    /// All pictures that are in the text itself, also the pasted ones
    private(set) var pictures: [String: PictureFacts] = [:]
    private(set) var isWrittenAnew = false
    private(set) var losesMacros = false
    private(set) var losesPrivateData = false
    /// What can be done with the plain text may be another thing now.
    @ObservationIgnored var onRest: (String) async -> Void = { _ in }

    @ObservationIgnored private(set) var isConcealed: Bool
    @ObservationIgnored private var version = 0
    @ObservationIgnored private let copy: Task<EditedCopy, Never>
    @ObservationIgnored private var writing: (version: Int, result: Task<EditedCopy.Result, Never>)?
    @ObservationIgnored private var plain: (version: Int, text: String)?
    @ObservationIgnored private var pause: Task<Void, Never>?
    static let pauseTime = Duration.milliseconds(400)

    /// - Parameter copy: made once, when the first letter is typed. If the formats are lost, the result is written from what the preview shows.
    init(
        _ text: EditedText,
        of original: FormattedText,
        isConcealed: Bool,
        hasSecrets: Bool,
        byteCount: Int,
        copy: @escaping @Sendable () async -> EditedCopy
    ) {
        (self.original, self.text, self.isConcealed, self.hasSecrets) = (original, text, isConcealed, hasSecrets)
        self.byteCount = byteCount
        self.copy = Task.detached(priority: .userInitiated) { await copy() }
        change(text)
    }

    /// The text with the signs of its lists, without styles
    var plainText: String {
        if let plain, plain.version == version { return plain.text }
        let new = text.plainText
        plain = (version, new)
        return new
    }

    /// Something confidential came into the text, so all of it is blurred now.
    func conceal() {
        (isConcealed, hiddenVersion, hasSecrets) = (true, -1, true)
        pictures = text.embedded.mapValues { PictureFacts($0, isConcealed: true) }
        hidden = findSecrets()
    }

    func change(_ new: EditedText) {
        text = new
        version += 1
        if pictures.count != new.embedded.count { pictures = new.embedded.mapValues { PictureFacts($0, isConcealed: isConcealed) } }
        if hasLetters != new.hasLetters { hasLetters.toggle() }
        if hasStyles != new.isStyled { hasStyles.toggle() }
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: Self.pauseTime)
            if !Task.isCancelled { await self?.rest() }
        }
    }

    /// Only a result that was read again and compared with the text is pasted.
    func result() async -> EditedCopy.Result {
        if let writing, writing.version == version { return await writing.result.value }
        let text = text
        let copy = copy
        let task = Task.detached(priority: .userInitiated) { await copy.value.write(text) }
        writing = (version, task)
        return await task.value
    }

    /// The passwords right now, also while the user types
    func findSecrets() -> [NSRange] {
        if hiddenVersion == version, let hidden { return hidden }
        return Self.secrets(of: text, isConcealed)
    }

    nonisolated private static func secrets(of text: EditedText, _ isConcealed: Bool) -> [NSRange] {
        text.formatted.secrets(knownIn: "", at: [], isConcealed: isConcealed)
    }

    private func rest() async {
        let number = version
        let text = text
        let isConcealed = isConcealed
        async let secrets = Task.detached { Self.secrets(of: text, isConcealed) }.value
        let result = await result()
        let found = await secrets
        let losesPrivateData = await copy.value.losesPrivateData
        guard number == version else { return }
        (isWrittenAnew, losesMacros, self.losesPrivateData) = (result.isWrittenAnew, result.losesMacros, losesPrivateData)
        plain = (number, result.text)
        byteCount = result.text.utf8.count
        (hidden, hiddenVersion) = (found, number)
        hasSecrets = !found.isEmpty
        await onRest(result.text)
    }
}
