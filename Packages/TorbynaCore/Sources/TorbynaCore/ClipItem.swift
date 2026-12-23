import Foundation

public struct ImageInfo: Hashable, Sendable {
    public let width: Int
    public let height: Int
    public let byteCount: Int
}

public enum ClipContent: Hashable, Sendable {
    /// Kept exactly as copied.
    case text(String)
    /// The original lies in the storage, see `ClipRepository.imageData`.
    case image(ImageInfo)
    /// References to the user's files. The files themselves are not copied.
    case files([URL])
}

/// A full history item.
public struct ClipItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let content: ClipContent
    public var type: ClipType
    /// The type was corrected by hand and is no longer detected automatically.
    public var isManual: Bool
    public var sourceBundleID: String?
    public var sourceName: String?
    public var lastCopiedAt: Date
    public var pinnedAt: Date?
    /// The text found in an image. `nil` if there is none or it has not been read yet.
    public var imageText: String?
    public var tags: [ClipTag]
    /// The source app marked the copy as confidential. Password managers do that.
    public var isConcealed: Bool
    /// The parts of an image to blur: passwords found in its text, or everything in a confidential copy.
    public var hiddenAreas: [ImageArea]
    /// The text can be pasted with the formatting it was copied with, see `ClipFormats`.
    public var hasFormats: Bool

    public init(
        id: UUID = UUID(),
        content: ClipContent,
        type: ClipType,
        isManual: Bool = false,
        sourceBundleID: String? = nil,
        sourceName: String? = nil,
        lastCopiedAt: Date,
        pinnedAt: Date? = nil,
        imageText: String? = nil,
        tags: [ClipTag] = [],
        isConcealed: Bool = false,
        hiddenAreas: [ImageArea] = [],
        hasFormats: Bool = false
    ) {
        self.id = id
        self.content = content
        self.type = type
        self.isManual = isManual
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.lastCopiedAt = lastCopiedAt
        self.pinnedAt = pinnedAt
        self.imageText = imageText
        self.tags = tags
        self.isConcealed = isConcealed
        self.hiddenAreas = hiddenAreas
        self.hasFormats = hasFormats
    }

    public var isPinned: Bool { pinnedAt != nil }

    public var text: String? {
        if case .text(let text) = content { text } else { nil }
    }
}

/// A list row: metadata and a short snippet without the full content.
public struct ClipSummary: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// The title of the row, see `RowTitle`. Empty for whitespace only.
    public let snippet: String
    public let type: ClipType
    public let sourceBundleID: String?
    public let sourceName: String?
    public let lastCopiedAt: Date
    public let pinnedAt: Date?
    public let tags: [ClipTag]
    /// The line of the text in an image or a file that matches the query.
    public let match: String?
    /// The places of `match` or `snippet` with passwords, tokens and keys, see `SecretFinder`.
    public let secrets: [NSRange]
    /// The parts of an image to blur, see `ClipItem.hiddenAreas`.
    public let hiddenAreas: [ImageArea]
    /// The item has a password, a token or a key somewhere, even if the row does not show it.
    public let hasSecrets: Bool
    /// See `ClipItem.hasFormats`.
    public let hasFormats: Bool
    /// The exact stored time of sorting. The next page starts after it.
    let sortKey: String?

    public var isPinned: Bool { pinnedAt != nil }

    /// The names of copied files.
    public var fileNames: [String] { type.kind == .file ? snippet.components(separatedBy: ", ") : [] }

    init(id: UUID, title: RowTitle, type: ClipType, sourceBundleID: String? = nil, sourceName: String?, lastCopiedAt: Date, pinnedAt: Date?, tags: [ClipTag] = [], match: TextMatch? = nil, hiddenAreas: [ImageArea] = [], hasFormats: Bool = false, sortKey: String? = nil) {
        self.id = id
        snippet = title.text
        self.type = type
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.lastCopiedAt = lastCopiedAt
        self.pinnedAt = pinnedAt
        self.tags = tags
        self.match = match?.text
        secrets = match?.secrets ?? title.secrets
        hasSecrets = title.hasSecrets || !secrets.isEmpty || !hiddenAreas.isEmpty
        self.hiddenAreas = hiddenAreas
        self.hasFormats = hasFormats
        self.sortKey = sortKey
    }

    public init(_ item: ClipItem) {
        self.init(
            id: item.id, title: .make(item.content, type: item.type, imageText: item.imageText, isConcealed: item.isConcealed), type: item.type,
            sourceBundleID: item.sourceBundleID, sourceName: item.sourceName, lastCopiedAt: item.lastCopiedAt, pinnedAt: item.pinnedAt, tags: item.tags,
            hiddenAreas: item.hiddenAreas, hasFormats: item.hasFormats
        )
    }
}
