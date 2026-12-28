import Foundation

/// Everything that the source app put on the pasteboard together with a text: styles, links, tables and its own data.
/// The data is kept byte for byte, so pasting from the history works like the usual ⌘V.
public struct ClipFormats: Hashable, Sendable, Codable {
    public struct Entry: Hashable, Sendable, Codable {
        public let type: String
        public let data: Data

        public init(type: String, data: Data) {
            self.type = type
            self.data = data
        }
    }

    /// The parts of the copy in their order. Most copies have one.
    public let items: [[Entry]]

    /// `nil` if there is nothing but the text and marks about it.
    public init?(_ items: [[Entry]]) {
        self.items = items.map(Self.withoutDerived).filter { !$0.isEmpty }
        guard Self.areFormatted(self.items.joined().map(\.type)) else { return nil }
    }

    /// For a copy whose formats are lost
    public static let empty = ClipFormats()
    private init() { items = [] }

    /// Whether a copy with these types has something besides the text and marks about it.
    public static func areFormatted(_ types: [String]) -> Bool { !types.allSatisfy(isPlain) }

    private static let text = "public.utf8-plain-text"
    /// macOS makes these from the text by itself, also after writing.
    private static let derived: Set<String> = [
        "public.utf16-external-plain-text", "public.utf16-plain-text", "com.apple.traditional-mac-plain-text", "NSStringPboardType"
    ]

    private static func withoutDerived(_ entries: [Entry]) -> [Entry] {
        entries.contains { $0.type == text } ? entries.filter { !derived.contains($0.type) } : entries
    }

    /// The text itself, the marks of nspasteboard.org and the address of the page change nothing in the pasted text.
    private static func isPlain(_ type: String) -> Bool {
        type == text || derived.contains(type) || type.hasPrefix("org.nspasteboard.") || type.hasPrefix("org.chromium.internal.")
            || type == "org.chromium.source-url"
    }

    public func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(self)
    }

    public static func decoded(_ data: Data) throws -> ClipFormats { try PropertyListDecoder().decode(ClipFormats.self, from: data) }
}
