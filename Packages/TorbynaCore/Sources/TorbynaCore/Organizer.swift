import Foundation

public enum TagColor: String, CaseIterable, Sendable {
    case red, orange, yellow, green, teal, blue, purple, gray
}

/// A mark that the user puts on items. Tagged items are kept outside the limits, like pinned ones.
public struct ClipTag: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var color: TagColor

    public init(id: UUID = UUID(), name: String, color: TagColor) {
        self.id = id
        self.name = name
        self.color = color
    }
}

/// An app that items were copied from.
public struct ClipSource: Hashable, Sendable {
    public let bundleID: String
    /// Only for display. The identifier decides.
    public let name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// A saved filter. Items get into it by themselves when they meet all its conditions.
public struct ClipCollection: Identifiable, Hashable, Sendable {
    public enum TypeRule: Hashable, Sendable {
        /// `.kind(.code)` matches all code.
        case kind(ClipKind)
        /// `nil` means code whose language was not detected.
        case language(ClipLanguage?)
    }

    public let id: UUID
    public var name: String
    /// `nil` in any condition means that it is not checked.
    public var type: TypeRule?
    public var source: ClipSource?
    public var tagID: UUID?

    public init(id: UUID = UUID(), name: String, type: TypeRule? = nil, source: ClipSource? = nil, tagID: UUID? = nil) {
        self.id = id
        self.name = name
        self.type = type
        self.source = source
        self.tagID = tagID
    }

    /// Without conditions a collection would only repeat the whole history.
    public var hasConditions: Bool { type != nil || source != nil || tagID != nil }
}

/// Names of tags and of collections: not empty and not repeated, regardless of case.
public enum OrganizerName {
    public static func clean(_ name: String) -> String {
        name.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    public static func isTaken(_ name: String, among others: [String]) -> Bool {
        let form = searchForm(clean(name))
        return others.contains { searchForm($0) == form }
    }

    private static func searchForm(_ name: String) -> String { name.lowercased().precomposedStringWithCanonicalMapping }
}
