import Foundation

public enum ClipFilter: Hashable, Sendable {
    case all
    case pinned
    /// `.kind(.code)` matches all code, including code without a detected language.
    case kind(ClipKind)
    /// `nil` means code whose language was not detected.
    case language(ClipLanguage?)

    public func matches(_ type: ClipType, isPinned: Bool) -> Bool {
        switch self {
        case .all: true
        case .pinned: isPinned
        case .kind(let kind): type.kind == kind
        case .language(let language): type == .code(language)
        }
    }
}

/// A history query. The text is taken literally, there is no search syntax.
public struct ClipQuery: Hashable, Sendable {
    public var text: String
    public var filter: ClipFilter

    public init(text: String = "", filter: ClipFilter = .all) {
        self.text = text
        self.filter = filter
    }

    public func matches(_ item: ClipItem) -> Bool {
        guard filter.matches(item.type, isPinned: item.isPinned) else { return false }
        guard !text.isEmpty else { return true }
        let needle = text.lowercased()
        return item.content.lowercased().contains(needle)
            || (item.sourceName?.lowercased().contains(needle) ?? false)
    }
}
