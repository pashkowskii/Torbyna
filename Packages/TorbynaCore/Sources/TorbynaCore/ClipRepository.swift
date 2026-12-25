import CoreGraphics
import Foundation

/// The loaded part of the history.
public struct ClipList: Equatable, Sendable {
    public static let pageSize = 50

    /// Pinned items first, then regular ones from newest to oldest.
    public var items: [ClipSummary]
    /// The number of all items that match the query, including those not loaded yet.
    public var total: Int
    /// Whether the history has no items at all, regardless of the query.
    public var historyIsEmpty: Bool

    public init(items: [ClipSummary], total: Int? = nil, historyIsEmpty: Bool) {
        self.items = items
        self.total = total ?? items.count
        self.historyIsEmpty = historyIsEmpty
    }

    public var hasMore: Bool { items.count < total }
}

public enum ClipRepositoryError: Error, Equatable {
    case itemNotFound
    /// The original of an image is missing or damaged.
    case imageUnavailable
    /// The database was created by a newer version of the app.
    case newerDatabase
    /// The history is encrypted and its key could not be read from the keychain.
    case keyUnavailable
    /// The name of a tag or a collection is empty or already used.
    case invalidName
}

/// How many items every section has.
public struct SectionCounts: Equatable, Sendable {
    public var all = 0
    public var pinned = 0
    public var kinds: [ClipKind: Int] = [:]
    /// The parts of `.code`. `nil` is code in an unknown language.
    public var languages: [ClipLanguage?: Int] = [:]
    /// By `id`. Tags and collections without items are left out.
    public var tags: [UUID: Int] = [:]
    public var collections: [UUID: Int] = [:]

    public init() {}
}

/// A picture of a formatted text
public struct PictureFacts: Hashable, Sendable {
    public let width, height: Double
    /// The places of passwords
    public let secretAreas: [ImageArea]

    public init(width: Double, height: Double, secretAreas: [ImageArea] = []) { (self.width, self.height, self.secretAreas) = (width, height, secretAreas) }

    /// A picture in a copy that was not checked yet
    public init(_ picture: EmbeddedPicture, isConcealed: Bool) { self.init(width: picture.size.width, height: picture.size.height, secretAreas: isConcealed ? [.whole] : []) }
}

/// The only way for the interface to reach the history. Database types and storage paths stay out of it.
public protocol ClipRepository: Sendable {
    /// The first `limit` items after the given one, or from the beginning.
    func list(_ query: ClipQuery, after last: ClipSummary?, limit: Int) async throws -> ClipList
    /// The number of items copied on each day of the given time, by the start of the day. Days without items are left out.
    /// Takes the text and the filter of the query into account, but not its dates.
    func dayCounts(_ query: ClipQuery, in dates: Range<Date>, calendar: Calendar) async throws -> [Date: Int]
    /// Takes the text and the dates of the query into account, but not its filter.
    func sectionCounts(_ query: ClipQuery) async throws -> SectionCounts
    /// The time of the earliest known copy.
    func firstCopyDate() async throws -> Date?
    func item(_ id: UUID) async throws -> ClipItem
    /// The exact content to put back on the pasteboard.
    func payload(_ id: UUID) async throws -> ClipCapture.Payload
    /// The formats that the text was copied with. `nil` if it has none.
    func formats(_ id: UUID) async throws -> ClipFormats?
    /// The image, or the first picture among the copied files.
    func thumbnail(_ id: UUID, maxPixelSize: Int) async throws -> CGImage
    /// A picture among the copied files, see `ClipItem.filePictures`.
    func fileImage(_ id: UUID, at position: Int, maxPixelSize: Int) async throws -> CGImage
    /// Forgets what is known about the passwords in the pictures that have changed or could not be opened before.
    /// Returns whether something has to be read again.
    func checkFiles(_ id: UUID) async throws -> Bool
    /// What is known about the pictures of a formatted text, by `FormattedText.Picture.key`. A picture on the internet is here after it was downloaded.
    func pictures(_ id: UUID) async throws -> [String: PictureFacts]
    /// A downloaded picture
    func picture(_ key: String, of id: UUID) async throws -> Data

    /// Saves a copy, or refreshes the existing item with exactly the same content, then applies the limits.
    /// Returns `nil` if the data is not a readable image.
    @discardableResult
    func add(_ capture: ClipCapture, limits: RetentionLimits) async throws -> UUID?
    /// Saves the formats of a text in place of its earlier ones. Does nothing if the item has been deleted meanwhile.
    func setFormats(_ formats: ClipFormats, id: UUID) async throws
    func enforce(_ limits: RetentionLimits, at date: Date) async throws
    /// How many items `enforce` would delete now
    func count(over limits: RetentionLimits, at date: Date) async throws -> Int
    /// The limits do not remove these items while the user changes them. Every call replaces the earlier ones.
    func keep(_ ids: Set<UUID>) async
    /// The changes that were not used before the last quit
    func drafts() async throws -> [UUID: ItemDraft]
    /// `nil` forgets the changes of the item. Skips the items that have been deleted meanwhile.
    func saveDrafts(_ drafts: [UUID: ItemDraft?], at date: Date) async throws

    /// Detects the types of saved texts once after the rules have changed. Manual corrections stay.
    /// Returns whether anything changed.
    func detectTypesAgain() async throws -> Bool
    /// Makes the titles of saved items again after their rules have changed. The content stays as it is.
    /// Returns whether anything changed.
    func updateTitles() async throws -> Bool
    /// The languages and formats that the history has.
    func languages() async throws -> Set<ClipLanguage>

    /// Counts a deliberate selection. The place in the list does not change.
    /// This and the other changes of several items skip the ones that have been deleted meanwhile. If none is left, they throw `itemNotFound`.
    func markUsed(_ ids: [UUID], at date: Date) async throws
    func setPinned(_ pinned: Bool, ids: [UUID], at date: Date) async throws
    /// `nil` removes the manual correction and detects the type again.
    func setManualType(_ type: ClipType?, id: UUID) async throws
    func delete(_ id: UUID) async throws
    /// Hides the items from the lists, the search and the numbers until the deletion is finished or undone.
    /// Only one deletion can wait, the one before it is really done. Copying the same content again brings its item back.
    func deleteLater(_ ids: [UUID]) async throws
    /// The items hidden by `deleteLater`.
    func waitingDeletion() async -> Set<UUID>
    func undoDeletion() async
    /// Deletes the waiting items. After an error they are in the history again.
    func finishDeletion() async throws
    /// Pinned and tagged items are kept unless they are included. Tags and collections always stay.
    func clear(includingKept: Bool) async throws

    /// All tags by name.
    func tags() async throws -> [ClipTag]
    /// Creates the tag or changes the one with the same `id`.
    func saveTag(_ tag: ClipTag) async throws
    /// Takes the tag off all items and deletes the collections that depend on it.
    func deleteTag(_ id: UUID) async throws
    /// Does nothing for what has been deleted meanwhile.
    func setTag(_ tagID: UUID, _ isOn: Bool, itemIDs: [UUID]) async throws

    /// All collections by name.
    func collections() async throws -> [ClipCollection]
    func saveCollection(_ collection: ClipCollection) async throws
    func deleteCollection(_ id: UUID) async throws
    /// The apps that the saved items come from, by name.
    func sources() async throws -> [ClipSource]
}

/// The same for one item.
extension ClipRepository {
    public func markUsed(_ id: UUID, at date: Date) async throws { try await markUsed([id], at: date) }
    public func setPinned(_ pinned: Bool, id: UUID, at date: Date) async throws { try await setPinned(pinned, ids: [id], at: date) }
    public func deleteLater(_ id: UUID) async throws { try await deleteLater([id]) }
    public func setTag(_ tagID: UUID, _ isOn: Bool, itemID: UUID) async throws { try await setTag(tagID, isOn, itemIDs: [itemID]) }
}
