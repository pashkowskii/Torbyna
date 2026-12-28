import Foundation
import Testing

@testable import TorbynaCore

/// Made-up fragments without a file name: `types.txt` and `unseen.txt` in the folder `Samples`.
struct LanguageSampleTests {
    struct Sample: CustomTestStringConvertible {
        let expected: ClipType
        let text: String
        let name: String
        var testDescription: String { name }
    }

    static func samples(_ file: String) -> [Sample] {
        let url = Bundle.module.url(forResource: file, withExtension: "txt", subdirectory: "Samples")!
        // swiftlint:disable:next force_try
        let text = try! String(contentsOf: url, encoding: .utf8)
        return "\n\(text)".components(separatedBy: "\n=== ").dropFirst().enumerated().map { index, part in
            let label = String(part.prefix { $0 != "\n" })
            let type =
                label == "code" ? .code(nil) : ClipLanguage(rawValue: label).map { .code($0) } ?? ClipType(ClipKind(rawValue: label)!)
            return Sample(expected: type, text: String(part.dropFirst(label.count + 1)), name: "\(file) \(index + 1) \(label)")
        }
    }

    @Test(arguments: samples("types") + samples("unseen"))
    func detects(_ sample: Sample) {
        #expect(ClipClassifier.classify(sample.text) == sample.expected)
    }

    @Test func everyLanguageHasSamples() {
        let languages = Set((Self.samples("types") + Self.samples("unseen")).compactMap(\.expected.language))
        #expect(languages == Set(ClipLanguage.allCases))
    }
}
