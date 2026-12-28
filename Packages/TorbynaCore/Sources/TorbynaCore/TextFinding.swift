import Foundation

/// Looks for letters in an open text. Upper and lower case are the same.
public enum TextFinding {
    /// More places are not counted.
    public static let most = 10_000

    /// - Parameter hidden: places that are not looked into, such as blurred passwords
    public static func ranges(of query: String, in text: String, hidden: [NSRange] = []) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let text = text as NSString
        var result: [NSRange] = [], place = 0
        while place < text.length, result.count < most {
            let found = text.range(of: query, options: .caseInsensitive, range: NSRange(location: place, length: text.length - place))
            guard found.length > 0 else { break }
            place = NSMaxRange(found)
            // A part of a joined emoji is not a letter of its own.
            guard text.rangeOfComposedCharacterSequences(for: found) == found else { continue }
            if !hidden.contains(where: { NSIntersectionRange($0, found).length > 0 }) { result.append(found) }
        }
        return result
    }
}

extension EditedText {
    /// Other letters in many places at once. Each one keeps the style of what stood there.
    /// - Parameter places: in the order of the text, each inside of one paragraph
    public func replacing(_ places: [TextSelection], with text: String) -> ParagraphEdit? {
        var new = self, cursor: TextPlace?
        for place in places.reversed() where place.start.paragraph == place.end.paragraph {
            let index = place.start.paragraph, own = new.paragraphs[index], range = place.start.letter..<place.end.letter
            guard own.content.kind != .line, range.upperBound <= own.content.count else { continue }
            let style = new.style(at: place.start, to: place.end)
            new.paragraphs[index] = own.with(runs: own.runs(0..<range.lowerBound) + [.init(text, style: style)] + own.runs(range.upperBound..<own.content.count))
            if cursor == nil { cursor = TextPlace(index, range.lowerBound + text.utf16.count) }
        }
        guard let last = cursor else { return nil }
        // Changes before the last place in the same paragraph move it.
        let before = places.count { $0.start.paragraph == last.paragraph } - 1, length = places.first { $0.start.paragraph == last.paragraph }.map { $0.end.letter - $0.start.letter } ?? 0
        let end = TextPlace(last.paragraph, min(max(last.letter + before * (text.utf16.count - length), 0), new.paragraphs[last.paragraph].content.count))
        guard new.fits else { return nil }
        return difference(new, end)
    }
}

/// How long a text is
public struct TextLength: Equatable, Sendable {
    public var words = 0, letters = 0

    public init() {}

    /// Line breaks are not letters.
    public init(_ text: String) {
        var words = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in words += 1 }
        self.words = words
        letters = text.reduce(0) { $1.isNewline || $1 == "\u{FFFC}" ? $0 : $0 + 1 }
    }
}
