import Foundation

/// One change of the text that a key makes in code.
public struct CodeEdit: Equatable, Sendable {
    public let range: NSRange
    public let text: String
    /// The selection after the change.
    public let selection: NSRange
    /// Where the closing bracket stands that was added without the user.
    public var closer: Int?
}

/// What brackets and new lines do in code. All places are UTF-16 offsets.
public enum CodeEditing {
    private static let pairs: [unichar: unichar] = [40: 41, 91: 93, 123: 125] // () [] {}
    private static let space: unichar = 32, tab: unichar = 9

    /// `nil` means that the key types itself.
    /// - Parameter isAdded: whether the closing bracket at this place was added without the user.
    public static func typing(_ typed: String, in text: NSString, selection: NSRange, isAdded: (Int) -> Bool) -> CodeEdit? {
        guard typed.utf16.count == 1, let key = typed.utf16.first else { return nil }
        let end = NSMaxRange(selection)
        if let close = pairs[key] {
            let closing = String(utf16CodeUnits: [close], count: 1)
            if selection.length > 0 {
                let inside = NSRange(location: selection.location + 1, length: selection.length)
                return CodeEdit(range: selection, text: typed + text.substring(with: selection) + closing, selection: inside)
            }
            // Before a word the bracket is most likely added to what is already there.
            guard end == text.length || isBoundary(text.character(at: end)) else { return nil }
            return CodeEdit(range: selection, text: typed + closing, selection: NSRange(location: end + 1, length: 0), closer: end + 1)
        }
        // Typing the closing bracket by habit steps over the added one.
        guard selection.length == 0, pairs.values.contains(key), end < text.length, text.character(at: end) == key, isAdded(end) else { return nil }
        return CodeEdit(range: selection, text: "", selection: NSRange(location: end + 1, length: 0))
    }

    /// Backspace between an opening bracket and the closing one that was just added removes both.
    public static func deleting(in text: NSString, selection: NSRange, isAdded: (Int) -> Bool) -> CodeEdit? {
        let place = selection.location
        guard selection.length == 0, place > 0, place < text.length, isAdded(place),
              pairs[text.character(at: place - 1)] == text.character(at: place) else { return nil }
        return CodeEdit(range: NSRange(location: place - 1, length: 2), text: "", selection: NSRange(location: place - 1, length: 0))
    }

    /// A new line keeps the indentation. After an opening bracket it is a level deeper, and the closing one goes to a line of its own.
    /// - Parameter prefersTabs: for a text without any indentation yet.
    public static func newLine(in text: NSString, selection: NSRange, guides: IndentGuides, prefersTabs: Bool) -> CodeEdit {
        var lineStart = 0, contentsEnd = 0
        text.getLineStart(&lineStart, end: nil, contentsEnd: nil, for: NSRange(location: selection.location, length: 0))
        text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(selection), length: 0))
        let indentation = blank(in: text, from: lineStart, to: selection.location)
        let hasCodeBefore = lineStart + indentation.utf16.count < selection.location

        var before = selection.location
        while before > lineStart, isBlank(text.character(at: before - 1)) { before -= 1 }
        var after = NSMaxRange(selection)
        while after < contentsEnd, isBlank(text.character(at: after)) { after += 1 }
        let close = before > lineStart ? pairs[text.character(at: before - 1)] : nil

        let usesTabs = indentation.isEmpty ? guides.usesTabs ?? prefersTabs : indentation.contains("\t")
        let deeper = indentation + (usesTabs ? "\t" : String(repeating: " ", count: guides.step))
        // The spaces before the rest of the line would shift its indentation.
        let end = hasCodeBefore && after < contentsEnd ? after : NSMaxRange(selection)
        let range = NSRange(location: selection.location, length: end - selection.location)

        if let close, after < contentsEnd, text.character(at: after) == close {
            let inside = "\n" + deeper
            return CodeEdit(range: range, text: inside + "\n" + indentation, selection: NSRange(location: range.location + inside.utf16.count, length: 0))
        }
        var new = close == nil ? indentation : deeper
        // A copy from the middle of a line lacks the indentation of its first line. The next line shows the real one,
        // unless it is deeper because this line opens a block.
        let isCut = lineStart == 0 && indentation.isEmpty && hasCodeBefore && !opensBlock(text, to: contentsEnd)
        if close != nil || isCut, let next = nextIndentation(in: text, after: contentsEnd),
           columns(next) > columns(indentation) { new = next }
        return CodeEdit(range: range, text: "\n" + new, selection: NSRange(location: range.location + 1 + new.utf16.count, length: 0))
    }

    private static func opensBlock(_ text: NSString, to end: Int) -> Bool {
        var last = end
        while last > 0, isBlank(text.character(at: last - 1)) { last -= 1 }
        return last > 0 && (pairs[text.character(at: last - 1)] != nil || text.character(at: last - 1) == 58) // ":" in Python and YAML
    }

    private static func nextIndentation(in text: NSString, after place: Int) -> String? {
        var start = 0, end = place, contentsEnd = 0
        text.getLineStart(nil, end: &end, contentsEnd: nil, for: NSRange(location: place, length: 0))
        while end < text.length {
            text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: end, length: 0))
            let found = blank(in: text, from: start, to: contentsEnd)
            if start + found.utf16.count < contentsEnd { return found }
        }
        return nil
    }

    private static func blank(in text: NSString, from start: Int, to end: Int) -> String {
        var place = start
        while place < end, isBlank(text.character(at: place)) { place += 1 }
        return text.substring(with: NSRange(location: start, length: place - start))
    }

    private static func columns(_ indentation: String) -> Int {
        indentation.utf16.reduce(0) { $1 == tab ? $0 + IndentGuides.tabWidth - $0 % IndentGuides.tabWidth : $0 + 1 }
    }

    private static func isBlank(_ unit: unichar) -> Bool { unit == space || unit == tab }

    private static func isBoundary(_ unit: unichar) -> Bool {
        isBlank(unit) || unit == 10 || unit == 13 || ";:.,=)]}>".utf16.contains(unit)
    }
}
