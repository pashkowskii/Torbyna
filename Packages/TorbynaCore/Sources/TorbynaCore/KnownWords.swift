import AppKit
import os

/// The dictionaries of macOS decide which of two readings of a line is right: a misread word is rarely a real one.
enum KnownWords {
    private static let checker = WordChecker { word in
        let language = word.unicodeScalars.contains { (0x400..<0x530).contains($0.value) } ? "uk" : "en"
        return NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).length == 0
    }

    /// A misspelled word of each language. macOS may name a language and still have no dictionary for it, then every word is right.
    /// With a single dictionary the readings in the other language would always win.
    private static let mistakes = ["зворін", "gadren"]

    static var isAvailable: Bool { checker.known(mistakes) == [] }

    /// From 0 to 1. A line without words counts as known, and every line if a dictionary is missing.
    static func share(in line: String) -> Double {
        let words = line.split { !$0.isLetter && !"'’ʼ".contains($0) }.filter { $0.count > 2 }.map(String.init), all = words.reduce(0) { $0 + $1.count }
        guard all > 0, let known = checker.known(mistakes + words), !mistakes.contains(where: known.contains) else { return 1 }
        return Double(known.reduce(0) { $0 + $1.count }) / Double(all)
    }
}

/// The dictionaries belong to another process of macOS. If it does not answer, images have to be read without it:
/// until an image is read, the passwords on it are not blurred.
final class WordChecker: Sendable {
    private let isKnown: @Sendable (String) -> Bool
    private let limit: DispatchTimeInterval
    private let queue = DispatchQueue(label: "WordChecker")
    private let isSilent = OSAllocatedUnfairLock(initialState: false)

    init(limit: DispatchTimeInterval = .seconds(5), _ isKnown: @escaping @Sendable (String) -> Bool) {
        (self.isKnown, self.limit) = (isKnown, limit)
    }

    /// The real words among these. `nil` if there was no answer in time, then it is not asked again until the next launch.
    func known(_ words: [String]) -> [String]? {
        guard !isSilent.withLock({ $0 }) else { return nil }
        let answer = OSAllocatedUnfairLock<[String]>(initialState: []), done = DispatchSemaphore(value: 0)
        queue.async { [isKnown] in
            let known = words.filter(isKnown)
            answer.withLock { $0 = known }
            done.signal()
        }
        guard done.wait(timeout: .now() + limit) == .success else {
            isSilent.withLock { $0 = true }
            return nil
        }
        return answer.withLock { $0 }
    }
}
