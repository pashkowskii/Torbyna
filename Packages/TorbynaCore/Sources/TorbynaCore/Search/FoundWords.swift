import Foundation

/// The words of a query and their places in a text, by the same rules as in the search itself.
public struct FoundWords: Equatable, Sendable {
    /// In the form for search, as UTF-16.
    private let words: [[UInt16]]

    public init(_ query: String = "") {
        words = query.allSatisfy(\.isWhitespace) ? [] : SearchWords.words(SearchWords.form(query)).map { Array($0.utf16) }
    }

    public var isEmpty: Bool { words.isEmpty }

    /// The places to mark, in order and without overlaps.
    /// - Parameter hidden: blurred passwords. A word that touches one is left out, otherwise the search would tell parts of the password.
    public func ranges(in text: String, outside hidden: [NSRange] = []) -> [NSRange] {
        guard !words.isEmpty, !text.isEmpty else { return [] }
        let folded = FoldedText(text)
        let hidden = SecretFinder.merged(hidden.filter { $0.length > 0 })
        var result = words.flatMap(folded.ranges)
        if words.count > 1 { result.sort { ($0.location, $0.length) < ($1.location, $1.length) } }
        var next = 0
        return result.reduce(into: []) { result, range in
            while next < hidden.count, NSMaxRange(hidden[next]) <= range.location { next += 1 }
            if next < hidden.count, hidden[next].location < NSMaxRange(range) { return }
            // Words that only stand next to each other keep marks of their own.
            if let last = result.last, NSMaxRange(last) > range.location {
                result[result.count - 1] = NSUnionRange(last, range)
            } else {
                result.append(range)
            }
        }
    }
}

/// A text in the form for search that remembers where every part of it was.
private struct FoldedText {
    private var units: [UInt16] = []
    /// The place in the original of every unit, and its end. `nil` while they are the same.
    private var starts: [Int32]?
    private let count: Int

    init(_ text: String) {
        let original = Array(text.utf16)
        count = original.count
        units.reserveCapacity(count)
        var place = 0
        while place < count {
            if let simple = Self.simple(original, place) {
                units.append(simple)
                starts?.append(Int32(place))
                place += 1
                continue
            }
            // Letters with accents of their own, other alphabets and emoji go by whole characters.
            var end = place + 1
            while end < count, Self.simple(original, end) == nil { end += 1 }
            for character in String(decoding: original[place..<end], as: UTF16.self) {
                let form = Array(SearchWords.form(String(character)).utf16)
                let length = character.utf16.count
                if starts == nil, form.count != length || length > 1 { starts = (0..<Int32(units.count)).map { $0 } }
                units += form
                starts?.append(contentsOf: repeatElement(Int32(place), count: form.count))
                place += length
            }
        }
    }

    func ranges(of word: [UInt16]) -> [NSRange] {
        var result: [NSRange] = []
        var place = 0
        units.withUnsafeBytes { units in
            word.withUnsafeBytes { word in
                guard let base = units.baseAddress, let wanted = word.baseAddress else { return }
                while let found = memmem(base + place, units.count - place, wanted, word.count) {
                    let offset = UnsafeRawPointer(found) - base
                    // In the middle of a unit.
                    guard offset.isMultiple(of: 2) else {
                        place = offset + 1
                        continue
                    }
                    result.append(original(offset / 2, word.count / 2))
                    place = offset + word.count
                }
            }
        }
        return result
    }

    private func original(_ start: Int, _ length: Int) -> NSRange {
        guard let starts else { return NSRange(location: start, length: length) }
        let from = Int(starts[start])
        // To the beginning of the next character.
        var end = start + length
        while end < starts.count, starts[end] == starts[end - 1] { end += 1 }
        return NSRange(location: from, length: (end < starts.count ? Int(starts[end]) : count) - from)
    }

    /// The lowercase form of a unit that is a whole character for sure: a common letter without a separate accent after it.
    private static func simple(_ units: [UInt16], _ place: Int) -> UInt16? {
        let unit = Int(units[place])
        guard unit < lowercase.count, lowercase[unit] != none else { return nil }
        if place + 1 < units.count {
            let next = Int(units[place + 1])
            guard next < lowercase.count, lowercase[next] != none else { return nil }
        }
        return lowercase[unit]
    }

    private static let none: UInt16 = 0xFFFF
    /// Latin and Cyrillic letters, digits and signs.
    private static let lowercase: [UInt16] = (0..<0x530).map { value in
        guard value < 0x300 || (0x400..<0x483).contains(value) || value >= 0x48A, let scalar = UnicodeScalar(value) else { return none }
        let form = Array(SearchWords.form(String(scalar)).utf16)
        return form.count == 1 ? form[0] : none
    }
}
