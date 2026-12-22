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

/// A history query. The text is taken literally, there is no search syntax.
public struct ClipQuery: Hashable, Sendable {
    public var text: String
    public var filter: ClipFilter

    public init(text: String = "", filter: ClipFilter = .all) {
        self.text = text
        self.filter = filter
    }
}
