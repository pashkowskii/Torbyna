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
    /// The source app marked the copy as confidential. It is saved like any other, only blurred on the screen.
    public let isConcealed: Bool
    public let date: Date
    /// The other formats of the text. They may come later than the text, more than once or not at all.
    public let formats: AsyncStream<ClipFormats>?

    public init(_ payload: Payload, sourceBundleID: String? = nil, sourceName: String? = nil, hint: ClipSourceHint? = nil, isConcealed: Bool = false, date: Date = Date(), formats: AsyncStream<ClipFormats>? = nil) {
        self.payload = payload
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.hint = hint
        self.isConcealed = isConcealed
        self.date = date
        self.formats = formats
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
