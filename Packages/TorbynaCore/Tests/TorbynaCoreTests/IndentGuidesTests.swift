import Testing

@testable import TorbynaCore

struct IndentGuidesTests {
    /// The number of guides in every line.
    private func counts(_ text: String) -> [Int] {
        let guides = IndentGuides(text)
        var offset = 0
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            defer { offset += line.utf16.count + 1 }
            return guides.count(at: offset)
        }
    }

    @Test func tabs() {
        #expect(counts("func a() {\n\tif b {\n\t\tc()\n\t}\n}\n") == [0, 1, 2, 1, 0, 0])
    }

    @Test(arguments: [2, 3, 4, 8])
    func spaces(_ step: Int) {
        let one = String(repeating: " ", count: step)
        let text = "a {\n\(one)b {\n\(one)\(one)c\n\(one)}\n}"
        #expect(IndentGuides(text).step == step)
        #expect(counts(text) == [0, 1, 2, 1, 0])
    }

    @Test func copyFromTheMiddleOfALine() {
        #expect(counts("if a {\n\t\t\treturn\n\t\t}") == [0, 3, 2])
        // The jump after the first line is not a step.
        #expect(counts("if (a) {\n      b();\n      if (c) {\n        d();\n      }\n    }") == [0, 3, 3, 4, 3, 2])
    }

    @Test func wholeFragmentIsIndented() {
        #expect(counts("        a\n        b") == [2, 2])
        #expect(counts("      a\n      b") == [3, 3])
    }

    @Test func emptyLinesInsideABlock() {
        #expect(counts("a {\n\n\tb\n\n\tc\n\n}") == [0, 1, 1, 1, 1, 1, 0])
        // Without a closing bracket the block ends before the empty line.
        #expect(counts("def a():\n    b\n\ndef c():\n    d\n") == [0, 1, 0, 0, 1, 0])
        #expect(counts("a {\n   \t\n\tb\n}\n\n") == [0, 1, 1, 0, 0, 0])
    }

    @Test func mixedAndUneven() {
        #expect(counts("a\n\tb\n    c\n\t  d") == [0, 1, 1, 2])
        // The space of a block comment belongs to no level of its own.
        #expect(IndentGuides("/**\n * a\n * b\n */\na {\n  b\n}").step == 2)
    }

    @Test func offsetsAreCountedInUTF16() {
        let text = "🙂 ї {\r\n\tb🙂\r\n\t\tc"
        let guides = IndentGuides(text)
        #expect(
            ["🙂", "b", "c"].map { guides.count(at: text.utf16.distance(from: text.startIndex, to: text.range(of: $0)!.lowerBound)) } == [
                0, 1, 2
            ]
        )
    }

    @Test func textsWithoutLevels() {
        #expect(counts("") == [0] && counts("a") == [0] && counts("\n\n") == [0, 0, 0] && counts("   ") == [0])
    }

    @Test func unclearTextTakesTheUsualStep() {
        // Both could be one level of four or two levels of two.
        #expect(IndentGuides("a\n    b", usualStep: 2).step == 2 && IndentGuides("a\n    b", usualStep: 4).step == 4)
        #expect(IndentGuides("a", usualStep: 2).step == 2 && IndentGuides("a\n   b", usualStep: 2).step == 3)
        // Here the first line is whole, so the jump after it counts.
        #expect(IndentGuides("a {\n    b\n}", usualStep: 2).step == 4)
        // Continued lines go two levels deeper more often than one.
        #expect(IndentGuides("a(\n    b,\n  c(\n      d,\n  e(\n      f,\n  g {\n    h\n  }\n)", usualStep: 4).step == 2)
    }

    @Test func longTextIsFast() {
        let text = String(repeating: "\tlet a = \"ї🙂\"\n", count: 50_000)
        #expect(ContinuousClock().measure { _ = IndentGuides(text) } < allowed(.seconds(1)))
    }
}
