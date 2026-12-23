import Foundation


public enum ClipFilter: Hashable, Sendable {
    case all
    case pinned
    /// `.kind(.code)` matches all code, including code without a detected language.
    case kind(ClipKind)
    /// `nil` means code whose language was not detected.
    case language(ClipLanguage?)
    case tag(UUID)
    case collection(ClipCollection)
}

/// A history query. All words of the text have to be found, see `SearchWords`.
public struct ClipQuery: Hashable, Sendable {
    public var text: String
    public var filter: ClipFilter
    /// Items copied at least once in this time. They are then dated and sorted by the latest copy in it.
    public var dates: Range<Date>?

    public init(text: String = "", filter: ClipFilter = .all, dates: Range<Date>? = nil) {
        self.text = text
        self.filter = filter
        self.dates = dates
    }
}
