import Foundation

public struct ClipList: Equatable, Sendable {
    /// Pinned items first, then regular ones from newest to oldest.
    public let items: [ClipSummary]
    /// Whether the history has no items at all, regardless of the query.
    public let historyIsEmpty: Bool

    public init(items: [ClipSummary], historyIsEmpty: Bool) {
        self.items = items
        self.historyIsEmpty = historyIsEmpty
    }
}

public enum ClipRepositoryError: Error, Equatable {
    case itemNotFound
}

/// The only way for the interface to reach the history. Database types and file paths stay out of it.
public protocol ClipRepository: Sendable {
    func list(_ query: ClipQuery) async throws -> ClipList
    func item(_ id: UUID) async throws -> ClipItem
    func setPinned(_ pinned: Bool, id: UUID, at date: Date) async throws
    /// `nil` removes the manual correction and restores the detected type.
    func setManualType(_ type: ClipType?, id: UUID) async throws
    func delete(_ id: UUID) async throws
    func clear(includingPinned: Bool) async throws
}

/// In-memory history for made-up data and tests.
public actor InMemoryClipRepository: ClipRepository {
    private var items: [UUID: ClipItem]

    public init(_ items: [ClipItem] = []) {
        self.items = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
    }

    public func list(_ query: ClipQuery) -> ClipList {
        let found = items.values.filter(query.matches).sorted(by: Self.precedes)
        return ClipList(items: found.map(ClipSummary.init), historyIsEmpty: items.isEmpty)
    }

    public func item(_ id: UUID) throws -> ClipItem {
        guard let item = items[id] else { throw ClipRepositoryError.itemNotFound }
        return item
    }

    public func setPinned(_ pinned: Bool, id: UUID, at date: Date) throws {
        var item = try item(id)
        item.pinnedAt = pinned ? (item.pinnedAt ?? date) : nil
        items[id] = item
    }

    public func setManualType(_ type: ClipType?, id: UUID) throws {
        var item = try item(id)
        item.manualType = type
        items[id] = item
    }

    public func delete(_ id: UUID) throws {
        guard items.removeValue(forKey: id) != nil else { throw ClipRepositoryError.itemNotFound }
    }

    public func clear(includingPinned: Bool) {
        items = includingPinned ? [:] : items.filter { $0.value.isPinned }
    }

    private static func precedes(_ a: ClipItem, _ b: ClipItem) -> Bool {
        if a.isPinned != b.isPinned { return a.isPinned }
        let (dateA, dateB) = (a.pinnedAt ?? a.lastCopiedAt, b.pinnedAt ?? b.lastCopiedAt)
        return dateA != dateB ? dateA > dateB : a.id.uuidString < b.id.uuidString
    }
}
