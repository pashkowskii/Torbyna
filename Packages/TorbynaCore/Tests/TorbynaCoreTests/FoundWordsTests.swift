import Foundation
import Testing

@testable import TorbynaCore

/// All values are made up.
struct FoundWordsTests {
    private func found(_ query: String, _ text: String, outside hidden: [NSRange] = []) -> [String] {
        FoundWords(query).ranges(in: text, outside: hidden).map { (text as NSString).substring(with: $0) }
    }

    @Test func everyPlaceOfAWord() {
        #expect(found("deal", "ListDealHistory([]DealEvent) // DEALS") == ["Deal", "Deal", "DEAL"])
        #expect(FoundWords("b").ranges(in: "ab b") == [NSRange(location: 1, length: 1), NSRange(location: 3, length: 1)])
        #expect(found("aa", "aaaa") == ["aa", "aa"] && found("x", "abc").isEmpty && found("x", "").isEmpty)
    }

    @Test func severalWords() {
        #expect(found("total func", "func total() { subtotal }") == ["func", "total", "total"])
        // One mark for words that lie over each other.
        #expect(found("deal eals dea", "deals") == ["deals"])
        #expect(found("ab cd", "abcd") == ["ab", "cd"])
    }

    @Test func quotationMarks() {
        #expect(found("\"func total\"", "func  total, func total") == ["func total"])
        #expect(found("“два слова”", "Два слова і два") == ["Два слова"])
        #expect(found("\"a\nb\"", "xa\nb") == ["a\nb"] && found("\"", "say \"a\"") == ["\"", "\""])
    }

    @Test func emptyQueryMarksNothing() {
        #expect(FoundWords().isEmpty && FoundWords("  \n").isEmpty && found(" ", "a b").isEmpty)
    }

    @Test func ukrainian() {
        #expect(found("їжак ґанок", "Їжак вийшов на ҐАНОК") == ["Їжак", "ҐАНОК"])
        // A letter and its accent may be one character or two.
        let two = "Файл із йогуртом".decomposedStringWithCanonicalMapping
        #expect(found("файл йогурт", two) == ["Файл", "йогурт"].map(\.decomposedStringWithCanonicalMapping))
        #expect(found("йогурт".decomposedStringWithCanonicalMapping, "йогурт") == ["йогурт"])
    }

    /// The keyboard, a web page and recognition write different apostrophes.
    @Test(arguments: ["'", "\u{2019}", "\u{02BC}", "\u{2018}"]) func apostrophes(mark: String) {
        #expect(found("об\(mark)єкт", "Об'єкт, об\u{2019}єкт, об\u{02BC}єкт, обєкт") == ["Об'єкт", "об\u{2019}єкт", "об\u{02BC}єкт"])
        #expect(found("don't п'ять", "🙂 Don\(mark)t e\u{301} П\(mark)ЯТЬ") == ["Don\(mark)t", "П\(mark)ЯТЬ"])
    }

    @Test func placesAfterUnusualCharacters() {
        #expect(found("deal", "👩‍👩‍👧 🇺🇦 e\u{301} İ ﬁ deal 🙂Deal") == ["deal", "Deal"])
        #expect(found("🙂", "a🙂b") == ["🙂"] && found("i", "İ x").count <= 1)
        #expect(found("b", "a\r\nb\r\n") == ["b"] && found("한", "x 한글") == ["한"])
        // A letter with an accent is another letter, as in the search.
        #expect(found("e", "e\u{301} é e") == ["e"])
    }

    /// The marks and the search agree about every text.
    @Test func agreesWithTheSearch() {
        let parts = [
            "Deal", "їЖ", "e\u{301}", "И\u{306}", "🙂", "İ", "\r\n", " ", "ß", "Σ", "한", "a", "\u{301}", "ǅ", "\u{200D}", "🇺🇦", "'",
            "\u{2019}", "\u{02BC}"
        ]
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let text = (0..<12).map { _ in parts.randomElement(using: &random)! }.joined()
            for word in ["deal", "їж", "é", "й", "a", "σ", "🙂", "한", "'"] {
                let ranges = FoundWords(word).ranges(in: text)
                #expect(ranges.isEmpty == !SearchWords.form(text).contains(exactly: SearchWords.form(word)))
                #expect(
                    ranges.allSatisfy { SearchWords.form((text as NSString).substring(with: $0)).contains(exactly: SearchWords.form(word)) }
                )
            }
        }
    }

    @Test func hiddenPasswordIsNotMarked() {
        let text = "sun DB_PASSWORD=sunflower sun"
        let secrets = SecretFinder.ranges(in: text)
        #expect(secrets.count == 1)
        #expect(FoundWords("sun").ranges(in: text, outside: secrets).map(\.location) == [0, 26])
        #expect(found("sun", text).count == 3)
        // Not even a part of it: the edge would tell how the password begins or ends.
        #expect(found("password=sun flower", text, outside: secrets).isEmpty && found("password=", text, outside: secrets) == ["PASSWORD="])
        #expect(found("a", "aaa", outside: [NSRange(location: 1, length: 1), NSRange(location: 1, length: 0)]) == ["a", "a"])
    }

    @Test(arguments: ["let deal = 1\n", "нехай Deal = «ї»\n", "🙂 deal e\u{301}\n"])
    func millionCharactersAreFast(_ line: String) {
        let text = String(repeating: line, count: 1_000_000 / line.count)
        let time = ContinuousClock().measure { #expect(FoundWords("deal a").ranges(in: text).count >= 1_000_000 / line.count) }
        #expect(time < allowed(.seconds(4)))
        print("TIME", line.count, time)
    }
}

extension String {
    fileprivate func contains(exactly other: String) -> Bool {
        (self as NSString).range(of: other, options: .literal).location != NSNotFound
    }
}
