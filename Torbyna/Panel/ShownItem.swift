import Foundation
import TorbynaCore

/// The selected item as the preview shows it.
struct ShownItem: Equatable {
    let item: ClipItem
    /// The text that was checked for passwords: the edited one, the original or the text of an image.
    let text: String
    /// The places of passwords in `text`.
    let secrets: [NSRange]
    var formatting = Formatting.none
    var pictures = ShownPictures()

    var hasSecrets: Bool { hasSecrets(withStyles: true) }

    /// The plain text has no pictures.
    func hasSecrets(withStyles: Bool) -> Bool {
        if withStyles, case .text(_, let hidden) = formatting, !hidden.isEmpty || pictures.hasSecrets { return true }
        return !secrets.isEmpty || !item.hiddenAreas.isEmpty || item.filePictures.values.contains { !$0.isEmpty }
    }

    /// How the text looked where it was copied.
    enum Formatting: Equatable, Sendable {
        case none
        /// The panel would stop for a noticeable time.
        case tooLarge
        /// The text and the places of passwords in its `string`
        case text(FormattedText, secrets: [NSRange])

        /// - Parameter known: the places of passwords in the original text, `nil` if they are not known.
        static func read(_ formats: ClipFormats?, of item: ClipItem, _ known: [NSRange]?) async -> Self {
            guard let formats, let text = item.text else { return .none }
            let isConcealed = item.isConcealed
            let isCode = item.type.kind == .code
            return await Task.detached {
                switch FormattedText.read(formats, text: text) {
                case .plain: .none
                case .formatted(let formatted) where isCode && !formatted.isDocument: .none
                case .tooLarge: isCode ? .none : .tooLarge
                case .formatted(let formatted):
                    .text(
                        formatted,
                        secrets: formatted.secrets(
                            knownIn: text,
                            at: known ?? SecretFinder.ranges(in: text, isConcealed: isConcealed),
                            isConcealed: isConcealed
                        )
                    )
                }
            }.value
        }
    }
}

/// The pictures of a formatted text
struct ShownPictures: Equatable {
    /// By `FormattedText.Picture.key`
    var facts: [String: PictureFacts] = [:]
    /// Something was not looked for yet: a picture is on the internet, or it was not checked for passwords.
    var isIncomplete = false
    /// The text refers to pictures that are not downloaded.
    var hasMissing = false

    var hasSecrets: Bool { facts.values.contains { !$0.secretAreas.isEmpty } }
}

/// Several chosen items as the preview shows them.
struct ShownGroup {
    enum Result {
        case text(JoinedText, formatting: ShownItem.Formatting)
        case files([URL])
        case images
        /// Different kinds. No pasteboard can take them together.
        case mixed
    }

    /// In the order of the choice
    let items: [ClipItem]
    let separator: ClipSeparator
    let result: Result
    var pictures = ShownPictures()

    var ids: [UUID] { items.map(\.id) }
    var isAllPinned: Bool { items.allSatisfy(\.isPinned) }
    var isMixed: Bool { if case .mixed = result { true } else { false } }
    /// Something on the images or in the pictures among the files is blurred.
    var hasHiddenParts: Bool { items.contains { !$0.hiddenAreas.isEmpty || $0.filePictures.values.contains { !$0.isEmpty } } }
    /// Pasting keeps the formatting of at least one text.
    var hasFormats: Bool { if case .text(let joined, _) = result { joined.formats != nil } else { false } }

    static func make(_ items: [ClipItem], _ formats: [ClipFormats?], _ drafts: [UUID: String], _ separator: ClipSeparator) async
        -> ShownGroup
    {
        let files = items.compactMap { if case .files(let urls) = $0.content { urls } else { nil } }
        if files.count == items.count { return ShownGroup(items: items, separator: separator, result: .files(files.flatMap(\.self))) }
        if items.allSatisfy({ $0.type.kind == .image }) { return ShownGroup(items: items, separator: separator, result: .images) }
        guard items.allSatisfy({ $0.text != nil }) else { return ShownGroup(items: items, separator: separator, result: .mixed) }
        let parts = zip(items, formats).map { item, formats in
            JoinedText.Part(
                drafts[item.id] ?? item.text ?? "",
                formats: formats,
                isCode: ClipPresentation(item.type).isMonospaced,
                isConcealed: item.isConcealed
            )
        }
        return await Task.detached {
            let joined = JoinedText(parts, separator: separator)
            let formatting: ShownItem.Formatting =
                switch joined.reading() {
                case .plain: .none
                case .tooLarge: .tooLarge
                // Pieces of code keep the look of code.
                case .formatted(let text) where parts.allSatisfy(\.isCode) && !text.isDocument: .none
                case .formatted(let text): .text(text, secrets: text.secrets(knownIn: joined.text, at: joined.secrets, isConcealed: false))
                }
            return ShownGroup(items: items, separator: separator, result: .text(joined, formatting: formatting))
        }.value
    }
}

/// One of several chosen images, or a picture among copied files.
struct ImageTile: Hashable {
    let id: UUID
    /// The place among the files of the item. `nil` for an image.
    var position: Int?
    /// The parts to blur
    var areas: [ImageArea] = []
}

/// A picture has to be drawn again when its hidden parts change.
struct HiddenImage: Hashable {
    let id: UUID
    let areas: [ImageArea]
}

/// A line in sight and how far it is from the top of the view
struct ReadingPlace: Equatable {
    let letter: Int, distance: CGFloat
}

/// Where the user left a text
struct TextReturn: Equatable {
    let selection: NSRange
    /// `nil` at the beginning of the text
    let place: ReadingPlace?
    /// Coming back to the same place twice is still another return.
    private let id = UUID()

    init(selection: NSRange, place: ReadingPlace?) { (self.selection, self.place) = (selection, place) }
}
