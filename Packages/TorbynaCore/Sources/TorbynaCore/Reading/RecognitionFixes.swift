import Foundation

/// Corrects the mistakes of recognition that leave no doubt. Vision reads "billing-api" next to Ukrainian words as "billing-арі" with Cyrillic letters.
/// Every UTF-16 unit is replaced by one other, so the places in the text stay the same. What may be right stays as it is.
enum RecognitionFixes {
    static func fixed(_ line: String) -> String {
        var units = Array(line.utf16)
        let hasCyrillic = line.unicodeScalars.contains(where: isCyrillic)
        for (rule, sign) in hasCyrillic ? signs + numero : signs {
            rule.enumerateMatches(in: line, range: NSRange(location: 0, length: units.count)) { match, _, _ in
                if let place = match?.range(at: 1).location { units[place] = sign }
            }
        }
        if hasCyrillic {
            word.enumerateMatches(in: line, range: NSRange(location: 0, length: units.count)) { match, _, _ in
                guard let range = match.flatMap({ Range($0.range) }), let new = fixedWord(String(decoding: units[range], as: UTF16.self))
                else { return }
                units.replaceSubrange(range, with: Array(new.utf16))
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// `nil` if the word is right or both alphabets are possible.
    private static func fixedWord(_ word: String) -> String? {
        let scalars = word.unicodeScalars
        let cyrillic = scalars.filter(isCyrillic).count
        guard cyrillic > 0 else { return nil }
        let inLatin = spelled(word, by: latin, keeping: { !isCyrillic($0) })
        if let inLatin, names.contains(inLatin) { return inLatin }
        guard cyrillic < scalars.count, !word.matches(ending) else { return nil }
        let inCyrillic = spelled(word, by: Self.cyrillic, keeping: isCyrillic)
        return (inLatin == nil) == (inCyrillic == nil) ? nil : inLatin ?? inCyrillic
    }

    /// `nil` if some letter has no pair that looks the same.
    private static func spelled(_ word: String, by pairs: [Unicode.Scalar: Unicode.Scalar], keeping isKept: (Unicode.Scalar) -> Bool)
        -> String?
    {
        var result = String.UnicodeScalarView()
        for scalar in word.unicodeScalars {
            guard let new = isKept(scalar) ? scalar : pairs[scalar] else { return nil }
            result.append(new)
        }
        return String(result)
    }

    private static func isCyrillic(_ scalar: Unicode.Scalar) -> Bool { (0x400..<0x530).contains(scalar.value) }

    private static let word = try! NSRegularExpression(pattern: #"[A-Za-z\u0400-\u052F]{2,}"#)
    /// "PDFи", "у Slackі": a Ukrainian ending after a Latin name.
    private static let ending = #"^[A-Za-z]{2,}[\u0430-\u045F\u0491]+$"#

    /// Names that are often between Ukrainian words. Their Cyrillic twins mean nothing in Ukrainian. "TOP" and "CTO" are not here: "ТОР" and "СТО" are words.
    private static let names: Set<String> = [
        "api", "app", "core", "repo", "epic", "pipe", "var", "API", "APP", "TAB", "HTTP", "PHP", "TCP", "KPI", "OTP", "CTA", "ATM", "PATCH",
        "Api", "App", "Core", "Repo", "Epic"
    ]

    private static let pairs: [(Unicode.Scalar, Unicode.Scalar)] = Array(
        zip("авеікмнорстухгАВЕІКМНОРСТУХ".unicodeScalars, "abeikmhopctyxrABEIKMHOPCTYX".unicodeScalars)
    )
    private static let latin = Dictionary(uniqueKeysWithValues: pairs)
    private static let cyrillic = Dictionary(uniqueKeysWithValues: pairs.map { ($1, $0) })

    /// Vision does not know "№" and writes "Nº7". It becomes "№ 7", because the length must stay.
    private static let numero: [(NSRegularExpression, UInt16)] = [(#"(N)º\d"#, "№"), (#"N(º)\d"#, " ")].map {
        (try! NSRegularExpression(pattern: $0), $1.utf16.first!)
    }

    /// A rule, its first group is the wrong sign, and the right one.
    private static let signs: [(NSRegularExpression, UInt16)] = [
        (#"(›)="#, ">"), (#"(‹)="#, "<"), (#"[=-](›)"#, ">"), (#"(→)>"#, "-"),
        // A comment at the end of a line of code
        (#"[;,{})] ?(\|)/ "#, "/")
    ].map { (try! NSRegularExpression(pattern: $0), $1.utf16.first!) }
}
