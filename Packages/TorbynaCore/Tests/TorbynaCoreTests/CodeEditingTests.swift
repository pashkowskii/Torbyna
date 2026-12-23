import Foundation
import Testing
@testable import TorbynaCore

/// In these texts "|" is the cursor, and two of them are the ends of the selection.
struct CodeEditingTests {
    private func parse(_ marked: String) -> (NSString, NSRange) {
        let parts = marked.components(separatedBy: "|")
        let length = parts.count == 3 ? parts[1].utf16.count : 0
        return (parts.joined() as NSString, NSRange(location: parts[0].utf16.count, length: length))
    }

    private func result(_ text: NSString, _ edit: CodeEdit?) -> String? {
        guard let edit else { return nil }
        let new = NSMutableString(string: text)
        new.replaceCharacters(in: edit.range, with: edit.text)
        if edit.selection.length > 0 { new.insert("|", at: NSMaxRange(edit.selection)) }
        new.insert("|", at: edit.selection.location)
        return new as String
    }

    private func type(_ key: String, _ marked: String, isAdded: Bool = true) -> String? {
        let (text, selection) = parse(marked)
        return result(text, CodeEditing.typing(key, in: text, selection: selection) { _ in isAdded })
    }

    private func newLine(_ marked: String, prefersTabs: Bool = false) -> String? {
        let (text, selection) = parse(marked)
        return result(text, CodeEditing.newLine(in: text, selection: selection, guides: IndentGuides(text as String), prefersTabs: prefersTabs))
    }

    @Test func openingBracketAddsTheClosingOne() {
        #expect(type("(", "a|") == "a(|)" && type("[", "|") == "[|]" && type("{", "🙂 | b") == "🙂 {|} b")
        #expect(type("(", "a(|)") == "a((|))" && type("(", "a|\nb") == "a(|)\nb" && type("(", "a|\r\nb") == "a(|)\r\nb")
        // Before a word only the typed bracket appears.
        #expect(type("(", "|word") == nil && type("{", "|\"a\"") == nil)
        #expect(type("<", "a |") == nil && type("a", "|") == nil && type("()", "|") == nil)
    }

    @Test func selectionIsWrapped() {
        #expect(type("(", "a |b + c| d") == "a (|b + c|) d")
    }

    @Test func closingBracketStepsOverTheAddedOne() {
        #expect(type(")", "a(|)") == "a()|" && type("}", "{|}") == "{}|")
        #expect(type(")", "a(|)", isAdded: false) == nil && type("]", "a(|)") == nil && type(")", "a(|") == nil && type(")", "a(|b)|") == nil)
    }

    @Test func backspaceRemovesAnEmptyPair() {
        func delete(_ marked: String, _ isAdded: Bool = true) -> String? {
            let (text, selection) = parse(marked)
            return result(text, CodeEditing.deleting(in: text, selection: selection) { _ in isAdded })
        }
        #expect(delete("a(|)b") == "a|b" && delete("a(|)", false) == nil && delete("(a|)") == nil && delete("|)") == nil && delete("(|]") == nil && delete("(|") == nil)
    }

    @Test func newLineBetweenBrackets() {
        #expect(newLine("a {|}") == "a {\n    |\n}")
        #expect(newLine("a {|}", prefersTabs: true) == "a {\n\t|\n}")
        #expect(newLine("x\n\tif a {|}\n") == "x\n\tif a {\n\t\t|\n\t}\n")
        #expect(newLine("x {\n  y(|)\n}") == "x {\n  y(\n    |\n  )\n}")
        #expect(newLine("a { | } b") == "a { \n    |\n} b")
        #expect(newLine("a [|)") == "a [\n    |)")
    }

    @Test func newLineKeepsTheIndentation() {
        #expect(newLine("a\n\t\tb|\nc") == "a\n\t\tb\n\t\t|\nc")
        #expect(newLine("a {\n  b, | c\n}") == "a {\n  b, \n  |c\n}")
        #expect(newLine("a\n    if b {|\n    }") == "a\n    if b {\n        |\n    }")
        #expect(newLine("a\n    |b|") == "a\n    \n    |")
        // Inside the indentation nothing is lost.
        #expect(newLine("a\n\t|\tb") == "a\n\t\n\t|\tb")
        #expect(newLine("|\ta") == "\n|\ta" && newLine("|") == "\n|" && newLine("a\n|") == "a\n\n|")
    }

    /// The first line lost its indentation when it was copied.
    @Test func newLineAfterACutFirstLine() {
        #expect(newLine("if a {|\n\t\t\tb\n\t\t}") == "if a {\n\t\t\t|\n\t\t\tb\n\t\t}")
        #expect(newLine("a|\n\n\t\tb") == "a\n\t\t|\n\n\t\tb")
        #expect(newLine("|a\n\t\tb") == "\n|a\n\t\tb")
        // Here the next line is deeper because of the bracket or the colon.
        #expect(newLine("// a |b {\n\tc\n}") == "// a \n|b {\n\tc\n}" && newLine("# a |b:\n  c") == "# a \n|b:\n  c")
    }
}
