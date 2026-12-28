import Foundation

/// Looks for letters in an open text. Upper and lower case are the same.
public enum TextFinding {
    /// More places are not counted.
    static let most = 10_000

    /// - Parameter hidden: places that are not looked into, such as blurred passwords
    public static func ranges(of query: String, in text: String, hidden: [NSRange] = []) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let text = text as NSString
        var result: [NSRange] = []
        var place = 0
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
        var new = self
        let known = places.filter { place in
            let own = paragraphs[place.start.paragraph].content
            return place.start.paragraph == place.end.paragraph && own.kind != .line && place.end.letter <= own.count
        }
        for (index, places) in Dictionary(grouping: known, by: \.start.paragraph) {
            new.paragraphs[index] = paragraphs[index].with(runs: runs(of: index, replacing: places, with: text))
        }
        let cursor = known.last.map { TextPlace($0.start.paragraph, $0.start.letter + text.utf16.count) }
        guard let last = cursor else { return nil }
        // Changes before the last place in the same paragraph move it.
        let before = places.count { $0.start.paragraph == last.paragraph } - 1
        let length = places.first { $0.start.paragraph == last.paragraph }.map { $0.end.letter - $0.start.letter } ?? 0
        let end = TextPlace(
            last.paragraph,
            min(max(last.letter + before * (text.utf16.count - length), 0), new.paragraphs[last.paragraph].content.count)
        )
        guard new.fits else { return nil }
        return difference(new, end)
    }

    private func runs(of index: Int, replacing places: [TextSelection], with text: String) -> [FormattedText.Run] {
        var result: [FormattedText.Run] = []
        var rest = places[...]
        var start = 0
        var passed = 0
        for run in paragraphs[index].content.runs {
            let own = run.text as NSString
            let end = start + own.length
            var place = min(max(start, passed), end)
            func add(to next: Int) {
                if next > place {
                    result.append(
                        next - place == own.length
                            ? run
                            : .init(
                                own.substring(with: NSRange(location: place - start, length: next - place)),
                                style: run.style,
                                picture: run.picture
                            )
                    )
                }
            }
            while let found = rest.first, found.start.letter < end {
                add(to: found.start.letter)
                result.append(
                    .init(text, style: run.picture == nil && found.end > found.start ? run.style : style(at: found.start, to: found.end))
                )
                rest.removeFirst()
                passed = found.end.letter
                place = min(passed, end)
            }
            add(to: end)
            start = end
        }
        return result + rest.map { .init(text, style: style(at: $0.start, to: $0.end)) }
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
