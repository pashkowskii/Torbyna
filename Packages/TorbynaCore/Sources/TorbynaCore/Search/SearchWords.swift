import Foundation

/// The words of a query. An item has to contain all of them, in any order. A phrase in quotation marks is searched as it is.
enum SearchWords {
    /// A pasted text is found by its beginning. SQLite also limits the number of conditions.
    private static let limit = 20

    /// Lowercase in Swift, because SQLite changes the case of Latin letters only. Composed, because file names often store a letter and its accent apart.
    /// One apostrophe, because keyboards, web pages and recognition write different ones: "об'єкт".
    static func form(_ text: String) -> String {
        let form = text.lowercased().precomposedStringWithCanonicalMapping
        // The first bytes of these apostrophes. Most texts have none.
        guard form.utf8.contains(where: { $0 == 0xCA || $0 == 0xE2 }) else { return form }
        return String(String.UnicodeScalarView(form.unicodeScalars.map { apostrophes.contains($0) ? "'" : $0 }))
    }

    static let apostrophes: Set<Unicode.Scalar> = ["\u{2019}", "\u{02BC}", "\u{2018}"]

    static func words(_ query: String) -> [String] {
        let quotes: Set<Character> = ["\"", "“", "”", "„"]
        var words: [String] = []
        var rest = query[...]
        while true {
            rest = rest.drop(while: \.isWhitespace)
            guard let first = rest.first else { break }
            if quotes.contains(first) {
                let body = rest.dropFirst()
                // Only a mark at the end of a word closes the phrase, so `"id": "5"` stays whole. An open phrase lasts to the end.
                let end = body.indices.first { quotes.contains(body[$0]) && body[body.index(after: $0)...].first?.isWhitespace != false }
                words.append(String(body[..<(end ?? body.endIndex)]))
                rest = end.map { body[body.index(after: $0)...] } ?? ""
            } else {
                let word = rest.prefix { !$0.isWhitespace }
                words.append(String(word))
                rest = rest[word.endIndex...]
            }
        }
        var seen: Set<String> = []
        words = words.filter { !$0.isEmpty && seen.insert($0).inserted }
        // Only spaces or a single quotation mark.
        return words.isEmpty ? [query] : Array(words.prefix(limit))
    }
}

/// The line of a long text that matches a query, for the list.
struct TextMatch: Hashable, Sendable {
    let text: String
    /// The places of passwords in `text`, see `SecretFinder`.
    let secrets: [NSRange]

    static let limit = 300

    /// `search` has the same lines in the form for search. They begin after `skipped` other lines, and more may follow.
    /// Works with bytes, because the text may have a million characters and the list has many rows.
    static func find(
        _ words: [String],
        in search: String,
        skipping skipped: Int = 0,
        original: String,
        isConcealed: Bool = false,
        isRecognized: Bool = false
    ) -> TextMatch? {
        var search = search
        var original = original
        return search.withUTF8 { search in
            original.withUTF8 { original in
                find(
                    words.map { Array($0.utf8) },
                    in: Bytes(search),
                    skipping: skipped,
                    original: Bytes(original),
                    isConcealed,
                    isRecognized
                )
            }
        }
    }

    private static func find(
        _ words: [[UInt8]],
        in all: Bytes,
        skipping skipped: Int,
        original lines: Bytes,
        _ isConcealed: Bool,
        _ isRecognized: Bool
    ) -> TextMatch? {
        guard let start = all.start(ofLine: skipped, from: 0) else { return nil }
        let words = words.sorted { $0.count > $1.count }
        // The line with the most words, the first of equal ones.
        var best: (score: Int, line: Range<Int>, place: Int)?
        for word in words {
            var place = start
            var tries = 0
            while tries < 50, let found = all.first(word, in: place..<all.count) {
                tries += 1
                let line = all.start(ofLineAt: found, from: start)..<(all.newline(from: found) ?? all.count)
                let score = words.count { all.has($0, in: line) }
                if score > best?.score ?? 0 || score == best?.score && line.lowerBound < best!.line.lowerBound {
                    best = (score, line, found)
                }
                if score == words.count { break }
                place = line.upperBound
            }
            if best?.score == words.count { break }
        }
        guard let best else { return nil }
        // The name of the app follows the text, so there may be no such line.
        guard let from = lines.start(ofLine: all.newlines(in: start..<best.line.lowerBound), from: 0) else { return nil }
        let to = lines.newline(from: from) ?? lines.count
        // A password may be recognized only by the lines before it.
        var context = from
        while context > 0 {
            let earlier = lines.start(ofLineAt: context - 1, from: 0)
            guard from - earlier <= 4_000 else { break }
            context = earlier
        }
        let line = lines.text(from..<to)
        let offset = all.text(best.line.lowerBound..<best.place).count
        let cut = max(0, offset - before)
        // Of a very long line only the part around the match is checked.
        if cut > 0 { context = from + line.prefix(cut).utf8.count }
        // A key is longer than that, so its beginning may be far away.
        let key = lines.isInsideKey(at: context) ? "-----BEGIN PRIVATE KEY-----\n" : ""
        return make(
            line.dropFirst(cut),
            at: offset - cut,
            after: key + (cut > 0 ? "" : lines.text(context..<from)),
            isConcealed,
            isRecognized
        )
    }

    /// How much of a long line before the match is checked: enough for the name of a password.
    private static let before = 2_000

    /// Cuts a long line around the match.
    private static func make(_ line: Substring, at offset: Int, after before: String, _ isConcealed: Bool, _ isRecognized: Bool)
        -> TextMatch
    {
        let isCut = offset > 40
        let wide = line.prefix(2 * Self.before)
        let text = before + wide
        var shown = wide.dropFirst(isCut ? offset - 30 : 0).prefix(limit)
        shown = shown.drop(while: \.isWhitespace)
        while shown.last?.isWhitespace == true { shown.removeLast() }

        let start = before.utf16.count + wide[..<shown.startIndex].utf16.count
        let place = NSRange(location: start, length: shown.utf16.count)
        let mark = isCut ? "…" : ""
        // The line alone may be a password too.
        let result = mark + shown
        let alone = isCut || isConcealed ? [] : SecretFinder.ranges(in: String(shown), isRecognized: isRecognized)
        let secrets = SecretFinder.ranges(in: text, isConcealed: isConcealed, isRecognized: isRecognized).map {
            NSIntersectionRange($0, place)
        }.filter { $0.length > 0 }
            .map { NSRange(location: $0.location - start + mark.utf16.count, length: $0.length) }
        return TextMatch(text: result, secrets: SecretFinder.merged(secrets + alone))
    }
}

/// Fast search in the bytes of a text.
private struct Bytes {
    private let buffer: UnsafeBufferPointer<UInt8>
    private static let newline = Int32(UInt8(ascii: "\n"))

    init(_ buffer: UnsafeBufferPointer<UInt8>) { self.buffer = buffer }

    var count: Int { buffer.count }

    func text(_ range: Range<Int>) -> String { String(decoding: UnsafeBufferPointer(rebasing: buffer[range]), as: UTF8.self) }

    func first(_ word: [UInt8], in range: Range<Int>) -> Int? {
        guard let base = buffer.baseAddress, let found = memmem(base + range.lowerBound, range.count, word, word.count) else { return nil }
        return UnsafeRawPointer(found) - UnsafeRawPointer(base)
    }

    func has(_ word: [UInt8], in range: Range<Int>) -> Bool { first(word, in: range) != nil }

    /// Whether a private key begins before this place and does not end.
    func isInsideKey(at place: Int) -> Bool {
        let name = Array("PRIVATE KEY".utf8)
        var last: Int?
        var from = 0
        while let found = first(name, in: from..<place) { (last, from) = (found, found + name.count) }
        // "-----BEGIN RSA PRIVATE KEY-----"
        return last.map { first(Array("-----BEGIN ".utf8), in: max(0, $0 - 30)..<$0) != nil } ?? false
    }

    func newline(from place: Int) -> Int? {
        guard let base = buffer.baseAddress, let found = memchr(base + place, Self.newline, count - place) else { return nil }
        return UnsafeRawPointer(found) - UnsafeRawPointer(base)
    }

    func newlines(in range: Range<Int>) -> Int {
        var result = 0
        var place = range.lowerBound
        while place < range.upperBound, let next = newline(from: place), next < range.upperBound {
            (result, place) = (result + 1, next + 1)
        }
        return result
    }

    func start(ofLine number: Int, from start: Int) -> Int? {
        var place = start
        for _ in 0..<number {
            guard let next = newline(from: place) else { return nil }
            place = next + 1
        }
        return place
    }

    /// The beginning of the line with this place. A line break belongs to the line that it ends.
    func start(ofLineAt place: Int, from start: Int) -> Int {
        var place = place
        while place > start, buffer[place - 1] != UInt8(ascii: "\n") { place -= 1 }
        return place
    }
}
