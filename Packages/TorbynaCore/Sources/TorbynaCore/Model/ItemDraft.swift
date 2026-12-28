import Foundation

/// Changes of a text that are not used yet. They lie in the encrypted history next to their item, so a restart does not lose them.
public struct ItemDraft: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        /// - Parameter type: how to show a text that became something else than its item, for example JSON out of Base64.
        case plain(String, type: ClipType?)
        /// - Parameter original: what the changes were made in. The numbers of its paragraphs are in the text.
        case styled(EditedText, original: FormattedText)
    }

    public var content: Content
    /// Where the cursor was
    public var cursor: NSRange?
    /// What came into the text from other items of the history
    public struct Inserted: Equatable, Sendable, Codable {
        public var items: [UUID]
        /// One of them was confidential, so the result is confidential too.
        public var isConcealed: Bool

        public init(_ items: [UUID] = [], isConcealed: Bool = false) { (self.items, self.isConcealed) = (items, isConcealed) }
    }
    public var inserted: Inserted?

    public init(_ content: Content, cursor: NSRange? = nil, inserted: Inserted? = nil) {
        (self.content, self.cursor, self.inserted) = (content, cursor, inserted)
    }
}

/// The form in the database
struct SavedDraft: Codable {
    struct Paragraph: Codable {
        let content: FormattedText.Paragraph, origin: Int?, list: ListReference?
    }

    var text: String?, kind: String?, language: String?
    var original: [FormattedText.Paragraph]?, paragraphs: [Paragraph]?
    var cursor: [Int]?
    /// The pictures pasted into the text by their keys. They are nowhere else yet.
    var pasted: [String: Data]?
    var inserted: ItemDraft.Inserted?

    init(_ draft: ItemDraft) {
        switch draft.content {
        case .plain(let text, let type): (self.text, kind, language) = (text, type?.kind.rawValue, type?.language?.rawValue)
        case .styled(let text, let original):
            self.original = original.paragraphs
            paragraphs = text.paragraphs.map { Paragraph(content: $0.content, origin: $0.origin, list: $0.list) }
            let used = Set(text.paragraphs.lazy.flatMap(\.content.runs).compactMap(\.picture?.key))
            let new = text.embedded.filter { original.embedded[$0.key] == nil && used.contains($0.key) }
            if !new.isEmpty { pasted = new.mapValues(\.data) }
        }
        cursor = draft.cursor.map { [$0.location, $0.length] }
        inserted = draft.inserted
    }

    /// Whether the pictures of the copy itself are needed
    var hasPictures: Bool { original?.contains { $0.runs.contains { $0.picture != nil } } ?? false }

    /// - Parameter embedded: the pictures of the copy itself. They are not saved a second time.
    func draft(_ embedded: [String: EmbeddedPicture]) -> ItemDraft? {
        let cursor = cursor.flatMap { $0.count == 2 ? NSRange(location: max($0[0], 0), length: max($0[1], 0)) : nil }
        if let text {
            let type = kind.flatMap(ClipKind.init).map { $0 == .code ? ClipType.code(language.flatMap(ClipLanguage.init)) : ClipType($0) }
            return ItemDraft(.plain(text, type: type), cursor: cursor, inserted: inserted)
        }
        guard let original, let paragraphs else { return nil }
        let isKnown = paragraphs.allSatisfy { $0.origin.map(original.indices.contains) ?? true }
        guard isKnown else { return nil }
        var text = EditedText(paragraphs.map { .init($0.content, origin: $0.origin, list: $0.list) }, embedded: embedded)
        text.add((pasted ?? [:]).compactMapValues { data in PictureDecoder.size(of: data).map { EmbeddedPicture(data: data, size: $0) } })
        return ItemDraft(.styled(text, original: FormattedText(original, embedded: embedded)), cursor: cursor, inserted: inserted)
    }
}

extension FormattedText {
    /// A text without formatting, ready for its first style
    public static func plain(_ text: String) -> FormattedText {
        FormattedText(
            text.replacingOccurrences(of: "\r\n", with: "\n").split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" }.map {
                Paragraph(like: Paragraph(), runs: [Run(String($0), style: Style())])
            }
        )
    }
}
