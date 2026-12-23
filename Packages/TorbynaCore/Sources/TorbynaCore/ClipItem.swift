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
        hiddenAreas: [ImageArea] = []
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
    }

    public var isPinned: Bool { pinnedAt != nil }

    public var text: String? {
        if case .text(let text) = content { text } else { nil }
    }
}

/// A list row: metadata and a short snippet without the full content.
public struct ClipSummary: Identifiable, Hashable, Sendable {
    static let snippetLimit = 300

    public let id: UUID
    /// The first line of a text, the size of an image or the names of files. Empty for whitespace only.
    public let snippet: String
    public let type: ClipType
    public let sourceBundleID: String?
    public let sourceName: String?
    public let lastCopiedAt: Date
    public let pinnedAt: Date?
    public let tags: [ClipTag]
    /// The line of the image text that matches the query.
    public let match: String?
    /// The places of `match` or `snippet` with passwords, tokens and keys, see `SecretFinder`.
    public let secrets: [NSRange]
    /// The parts of an image to blur, see `ClipItem.hiddenAreas`.
    public let hiddenAreas: [ImageArea]
    /// The exact stored time of sorting. The next page starts after it.
    let sortKey: String?

    public var isPinned: Bool { pinnedAt != nil }
    public var hasSecrets: Bool { !secrets.isEmpty || !hiddenAreas.isEmpty }

    /// The names of copied files.
    public var fileNames: [String] { type.kind == .file ? snippet.components(separatedBy: ", ") : [] }

    init(id: UUID, snippet: String, type: ClipType, sourceBundleID: String? = nil, sourceName: String?, lastCopiedAt: Date, pinnedAt: Date?, tags: [ClipTag] = [], match: String? = nil, isConcealed: Bool = false, hiddenAreas: [ImageArea] = [], sortKey: String? = nil) {
        self.id = id
        self.snippet = snippet
        self.type = type
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.lastCopiedAt = lastCopiedAt
        self.pinnedAt = pinnedAt
        self.tags = tags
        self.match = match
        // The size of an image and the names of files are not checked.
        let isText = match != nil || ![.image, .file].contains(type.kind)
        secrets = isText ? SecretFinder.ranges(in: match ?? snippet, isConcealed: isConcealed) : []
        self.hiddenAreas = hiddenAreas
        self.sortKey = sortKey
    }

    public init(_ item: ClipItem) {
        self.init(
            id: item.id, snippet: Self.snippet(of: item.content), type: item.type,
            sourceBundleID: item.sourceBundleID, sourceName: item.sourceName, lastCopiedAt: item.lastCopiedAt, pinnedAt: item.pinnedAt, tags: item.tags,
            isConcealed: item.isConcealed, hiddenAreas: item.hiddenAreas
        )
    }

    static func snippet(of content: ClipContent) -> String {
        switch content {
        case .text(let text): firstLine(of: text)
        case .image(let info): "\(info.width) × \(info.height)"
        case .files(let urls): String(urls.map(\.lastPathComponent).joined(separator: ", ").prefix(snippetLimit))
        }
    }

    /// The first non-empty line without surrounding whitespace. For display only.
    private static func firstLine(of text: String) -> String {
        var result = ""
        text.enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            result = String(trimmed.prefix(snippetLimit))
            stop = true
        }
        return result
    }
}
