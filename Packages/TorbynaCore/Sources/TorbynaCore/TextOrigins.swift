import Foundation

/// Where a letter of a formatted text stands in the HTML it was read from
struct LetterOrigin: Sendable {
    /// The first one is the letter, the others are spaces that a browser shows as a part of it.
    var places: [Range<Int>]
    var node: Int
    /// `false` if the letter comes from a tag, for example a picture or a checkbox.
    var isText: Bool
    /// Spaces and line breaks count here.
    var keepsSpaces = false
}

/// The origins of all letters of a run, one for every Unicode scalar. Two texts that look the same are equal, wherever they came from.
struct LetterOrigins: Hashable, Sendable {
    var all: [LetterOrigin] = []

    static func == (first: Self, second: Self) -> Bool { true }
    func hash(into hasher: inout Hasher) {}
}

/// Where a paragraph stands in the HTML
struct ParagraphOrigin: Hashable, Sendable {
    /// The nearest block and the nearest tag of any kind, -1 for the page itself
    var block = -1, inner = -1
    /// Where the first letter would stand
    var start = 0
    var keepsSpaces = false
    /// The `<br>` or the line break after it
    var end: Range<Int>?
    /// The tag of a line
    var line: Range<Int>?
    /// The letters of a number or a dot that is written as a text, as Word does it
    var mark: [Range<Int>] = []

    static func == (first: Self, second: Self) -> Bool { true }
    func hash(into hasher: inout Hasher) {}
}

/// A tag of the page
struct HTMLNode: Sendable {
    let name: String, open: Range<Int>
    /// Empty if the tag was never closed
    var close: Range<Int>
    let parent: Int, isBlock: Bool
    /// What is inside a block
    var paragraphs = 0..<0
    /// What the text gets from the tags around it
    var level = 0, quote = 0, isCode = false, keepsSpaces = false, isHidden = false
    var box: FormattedText.Box?
    var style = FormattedText.Style()
}
