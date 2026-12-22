import CoreGraphics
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
    /// The original of an image is missing or damaged.
    case imageUnavailable
    /// The database was created by a newer version of the app.
    case newerDatabase
}

/// The only way for the interface to reach the history. Database types and storage paths stay out of it.
public protocol ClipRepository: Sendable {
    func list(_ query: ClipQuery) async throws -> ClipList
    func item(_ id: UUID) async throws -> ClipItem
    func imageData(_ id: UUID) async throws -> Data
    func thumbnail(_ id: UUID, maxPixelSize: Int) async throws -> CGImage

    /// Saves a copy, or refreshes the existing item with exactly the same content, then applies the limits.
    /// Returns `nil` if the data is not a readable image.
    @discardableResult
    func add(_ capture: ClipCapture, limits: RetentionLimits) async throws -> UUID?
    func enforce(_ limits: RetentionLimits, at date: Date) async throws

    func setPinned(_ pinned: Bool, id: UUID, at date: Date) async throws
    /// `nil` removes the manual correction and detects the type again.
    func setManualType(_ type: ClipType?, id: UUID) async throws
    func delete(_ id: UUID) async throws
    func clear(includingPinned: Bool) async throws
}
