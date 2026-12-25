import AppKit

/// The dictionaries of macOS decide which of two readings of a line is right: a misread word is rarely a real one.
enum KnownWords {
    /// From 0 to 1. A line without words counts as known.
    static func share(in line: String) -> Double {
        let words = words(of: line).filter { $0.count > 2 }, all = words.reduce(0) { $0 + $1.count }
        return all == 0 ? 1 : Double(words.filter(isKnown).reduce(0) { $0 + $1.count }) / Double(all)
    }

    private static func words(of line: String) -> [Substring] {
        line.split { !$0.isLetter && !"'’ʼ".contains($0) }
    }

    private static func isKnown(_ word: Substring) -> Bool {
        let language = word.unicodeScalars.contains { (0x400..<0x530).contains($0.value) } ? "uk" : "en"
        return NSSpellChecker.shared.checkSpelling(of: String(word), startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).length == 0
    }
}
