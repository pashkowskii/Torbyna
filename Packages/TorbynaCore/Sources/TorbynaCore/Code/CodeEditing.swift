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

/// The same change at the beginning of several lines. The rest of them stays as it is.
public struct CodeShift: Equatable, Sendable {
    public let places: [NSRange]
    /// Comes to every place.
    public let text: String
    /// The selection after the change.
    public let selection: NSRange
}

/// What brackets, quotes, new lines and Tab do in code. All places are UTF-16 offsets.
public enum CodeEditing {
    private static let pairs: [unichar: unichar] = [40: 41, 91: 93, 123: 125]  // () [] {}
    private static let space: unichar = 32, tab: unichar = 9, backslash: unichar = 92

    /// `nil` means that the key types itself.
    /// - Parameter isAdded: whether the closing bracket or quote at this place was added without the user.
    public static func typing(_ typed: String, in text: NSString, selection: NSRange, style: CodeStyle, isAdded: (Int) -> Bool) -> CodeEdit?
    {
        guard typed.utf16.count == 1, let key = typed.utf16.first else { return nil }
        let end = NSMaxRange(selection)
        let isQuote = style.quotes.contains(key)
        // Typing the closing sign by habit steps over the added one.
        if selection.length == 0, isQuote || pairs.values.contains(key), end < text.length, text.character(at: end) == key, isAdded(end) {
            return CodeEdit(range: selection, text: "", selection: NSRange(location: end + 1, length: 0))
        }
        if let close = pairs[key] ?? (isQuote ? key : nil) {
            let closing = String(utf16CodeUnits: [close], count: 1)
            if selection.length > 0 {
                let inside = NSRange(location: selection.location + 1, length: selection.length)
                return CodeEdit(range: selection, text: typed + text.substring(with: selection) + closing, selection: inside)
            }
            // Before a word the sign is most likely added to what is already there.
            guard end == text.length || isBoundary(text.character(at: end)), !isQuote || beginsString(key, in: text, at: end, style) else {
                return nil
            }
            return CodeEdit(range: selection, text: typed + closing, selection: NSRange(location: end + 1, length: 0), closer: end + 1)
        }
        return nil
    }

    /// A quote may also end a string that was opened before, or be an apostrophe.
    private static func beginsString(_ quote: unichar, in text: NSString, at place: Int, _ style: CodeStyle) -> Bool {
        let start = text.lineRange(for: NSRange(location: place, length: 0)).location
        var open: unichar?
        var index = start
        while index < place {
            let unit = text.character(at: index)
            if unit == backslash {
                index += 1
            } else if let quote = open {
                if unit == quote { open = nil }
            } else if style.quotes.contains(unit), !followsWord(text, index, from: start) {
                open = unit
            }
            index += 1
        }
        // After an escaping backslash the index has already passed the place.
        guard open == nil, index == place else { return false }
        return !followsWord(text, place, from: start) && (place == start || text.character(at: place - 1) != quote)
    }

    /// Whether a word stands right before the place, except for a prefix of a string like `f"…"` in Python.
    private static func followsWord(_ text: NSString, _ place: Int, from start: Int) -> Bool {
        var first = place
        while first > start, place - first < 3, isWord(text.character(at: first - 1)) { first -= 1 }
        guard first < place else { return false }
        return !stringPrefixes.contains(text.substring(with: NSRange(location: first, length: place - first)).lowercased())
    }

    private static let stringPrefixes: Set<String> = ["b", "e", "f", "l", "n", "r", "s", "u", "br", "fr", "rb", "rf", "u8"]

    /// Tab adds a level in the way of the text: a tab or spaces up to the next level.
    public static func tab(in text: NSString, selection: NSRange, guides: IndentGuides, style: CodeStyle) -> CodeEdit {
        var new = "\t"
        if !(guides.usesTabs ?? style.usesTabs) {
            let start = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
            let column = text.substring(with: NSRange(location: start, length: selection.location - start)).count
            new = String(repeating: " ", count: guides.step - column % guides.step)
        }
        return CodeEdit(range: selection, text: new, selection: NSRange(location: selection.location + new.utf16.count, length: 0))
    }

    /// Tab moves several selected lines a level deeper, ⇧Tab moves them or the line of the cursor back. Lines without code get no spaces.
    /// - Returns: `nil` if Tab is about the cursor or a part of one line.
    public static func shift(deeper: Bool, in text: NSString, selection: NSRange, guides: IndentGuides, style: CodeStyle) -> CodeShift? {
        if deeper, text.rangeOfCharacter(from: .newlines, range: selection).location == NSNotFound { return nil }
        let new = !deeper ? "" : guides.usesTabs ?? style.usesTabs ? "\t" : String(repeating: " ", count: guides.step)
        var places: [NSRange] = []
        var start = 0
        var end = selection.location
        var contentsEnd = 0
        repeat {
            text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: end, length: 0))
            let indentation = blank(in: text, from: start, to: contentsEnd) as NSString
            if deeper {
                if start + indentation.length < contentsEnd { places.append(NSRange(location: start, length: 0)) }
            } else if indentation.length > 0 {
                let spaces = indentation.range(of: "^ *", options: .regularExpression).length
                places.append(NSRange(location: start, length: spaces == 0 ? 1 : min(spaces, guides.step)))
            }
        } while end < NSMaxRange(selection) && end > start
        func moved(_ place: Int) -> Int {
            places.prefix { $0.location < place }.reduce(place) { $0 + new.utf16.count - min($1.length, place - $1.location) }
        }
        let first = moved(selection.location)
        return CodeShift(places: places, text: new, selection: NSRange(location: first, length: moved(NSMaxRange(selection)) - first))
    }

    /// Backspace between an opening sign and the closing one that was just added removes both.
    public static func deleting(in text: NSString, selection: NSRange, isAdded: (Int) -> Bool) -> CodeEdit? {
        let place = selection.location
        guard selection.length == 0, place > 0, place < text.length, isAdded(place),
            closing(text.character(at: place - 1)) == text.character(at: place)
        else { return nil }
        return CodeEdit(range: NSRange(location: place - 1, length: 2), text: "", selection: NSRange(location: place - 1, length: 0))
    }

    /// A new line keeps the indentation. After an opening bracket it is a level deeper, and the closing one goes to a line of its own.
    /// - Parameter style: for a text without any indentation yet.
    public static func newLine(in text: NSString, selection: NSRange, guides: IndentGuides, style: CodeStyle) -> CodeEdit {
        var lineStart = 0
        var contentsEnd = 0
        text.getLineStart(&lineStart, end: nil, contentsEnd: nil, for: NSRange(location: selection.location, length: 0))
        text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: NSMaxRange(selection), length: 0))
        let indentation = blank(in: text, from: lineStart, to: selection.location)
        let hasCodeBefore = lineStart + indentation.utf16.count < selection.location

        var before = selection.location
        while before > lineStart, isBlank(text.character(at: before - 1)) { before -= 1 }
        var after = NSMaxRange(selection)
        while after < contentsEnd, isBlank(text.character(at: after)) { after += 1 }
        let close = before > lineStart ? pairs[text.character(at: before - 1)] : nil

        let usesTabs = indentation.isEmpty ? guides.usesTabs ?? style.usesTabs : indentation.contains("\t")
        let deeper = indentation + (usesTabs ? "\t" : String(repeating: " ", count: guides.step))
        // The spaces before the rest of the line would shift its indentation.
        let end = hasCodeBefore && after < contentsEnd ? after : NSMaxRange(selection)
        let range = NSRange(location: selection.location, length: end - selection.location)

        if let close, after < contentsEnd, text.character(at: after) == close {
            let inside = "\n" + deeper
            return CodeEdit(
                range: range,
                text: inside + "\n" + indentation,
                selection: NSRange(location: range.location + inside.utf16.count, length: 0)
            )
        }
        var new = close == nil ? indentation : deeper
        // A copy from the middle of a line lacks the indentation of its first line. The next line shows the real one,
        // unless it is deeper because this line opens a block.
        let isCut = lineStart == 0 && indentation.isEmpty && hasCodeBefore && !opensBlock(text, to: contentsEnd)
        if close != nil || isCut, let next = nextIndentation(in: text, after: contentsEnd),
            columns(next) > columns(indentation)
        {
            new = next
        }
        return CodeEdit(range: range, text: "\n" + new, selection: NSRange(location: range.location + 1 + new.utf16.count, length: 0))
    }

    private static func opensBlock(_ text: NSString, to end: Int) -> Bool {
        var last = end
        while last > 0, isBlank(text.character(at: last - 1)) { last -= 1 }
        return last > 0 && (pairs[text.character(at: last - 1)] != nil || text.character(at: last - 1) == 58)  // ":" in Python and YAML
    }

    private static func nextIndentation(in text: NSString, after place: Int) -> String? {
        var start = 0
        var end = place
        var contentsEnd = 0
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

    private static func closing(_ unit: unichar) -> unichar? {
        pairs[unit] ?? ([CodeStyle.double, CodeStyle.single, CodeStyle.backtick].contains(unit) ? unit : nil)
    }

    private static func isWord(_ unit: unichar) -> Bool {
        unit == 95 || UnicodeScalar(unit).map(CharacterSet.alphanumerics.contains) ?? true
    }

    private static func isBlank(_ unit: unichar) -> Bool { unit == space || unit == tab }

    private static func isBoundary(_ unit: unichar) -> Bool {
        isBlank(unit) || unit == 10 || unit == 13 || ";:.,=)]}>".utf16.contains(unit)
    }
}
