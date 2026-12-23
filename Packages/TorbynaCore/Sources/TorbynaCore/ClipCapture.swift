import Foundation

/// One copy read from the pasteboard.
public struct ClipCapture: Sendable {
    public enum Payload: Hashable, Sendable {
        case text(String)
        case image(Data)
        case files([URL])
    }

    public let payload: Payload
    /// The active app at the moment of copying. It may differ from the real source.
    public let sourceBundleID: String?
    public let sourceName: String?
    /// What the source says about the type of the text. It is not saved.
    public let hint: ClipSourceHint?
    public let date: Date

    public init(_ payload: Payload, sourceBundleID: String? = nil, sourceName: String? = nil, hint: ClipSourceHint? = nil, date: Date = Date()) {
        self.payload = payload
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.hint = hint
        self.date = date
    }
}

/// Limits of regular items. `nil` means unlimited. Pinned and tagged items are never counted or removed.
public struct RetentionLimits: Equatable, Sendable {
    public var count: Int?
    public var days: Int?

    public init(count: Int?, days: Int?) {
        self.count = count
        self.days = days
    }

    public static let unlimited = RetentionLimits(count: nil, days: nil)
}
