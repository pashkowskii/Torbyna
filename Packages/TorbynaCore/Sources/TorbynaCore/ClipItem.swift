import Foundation

/// A full history item. `content` is kept exactly as copied.
public struct ClipItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let content: String
    /// The automatically detected type. "Detect Automatically" returns to it.
    public let detectedType: ClipType
    /// The manual correction. Takes priority over `detectedType`.
    public var manualType: ClipType?
    public var sourceBundleID: String?
    public var sourceName: String?
    public var lastCopiedAt: Date
    public var pinnedAt: Date?

    public init(
        id: UUID = UUID(),
        content: String,
        detectedType: ClipType,
        manualType: ClipType? = nil,
        sourceBundleID: String? = nil,
        sourceName: String? = nil,
        lastCopiedAt: Date,
        pinnedAt: Date? = nil
    ) {
        self.id = id
        self.content = content
        self.detectedType = detectedType
        self.manualType = manualType
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.lastCopiedAt = lastCopiedAt
        self.pinnedAt = pinnedAt
    }

    public var type: ClipType { manualType ?? detectedType }
    public var isPinned: Bool { pinnedAt != nil }
}

/// A list row: metadata and a short snippet without the full text.
public struct ClipSummary: Identifiable, Hashable, Sendable {
    public static let snippetLimit = 300

    public let id: UUID
    public let snippet: String
    public let type: ClipType
    public let sourceName: String?
    public let lastCopiedAt: Date
    public let pinnedAt: Date?

    public var isPinned: Bool { pinnedAt != nil }

    public init(_ item: ClipItem) {
        id = item.id
        snippet = Self.snippet(of: item.content)
        type = item.type
        sourceName = item.sourceName
        lastCopiedAt = item.lastCopiedAt
        pinnedAt = item.pinnedAt
    }

    /// The first non-empty line without surrounding whitespace. For display only.
    static func snippet(of content: String) -> String {
        for line in content.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return String(trimmed.prefix(snippetLimit)) }
        }
        return ""
    }
}
