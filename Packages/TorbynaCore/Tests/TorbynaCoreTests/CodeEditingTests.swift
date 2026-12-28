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

    private func type(_ key: String, _ marked: String, _ type: ClipType = .code(.typescript), isAdded: Bool = true) -> String? {
        let (text, selection) = parse(marked)
        return result(text, CodeEditing.typing(key, in: text, selection: selection, style: CodeStyle(type)) { _ in isAdded })
    }

    private func newLine(_ marked: String, _ type: ClipType = .code(.python)) -> String? {
        let (text, selection) = parse(marked)
        let style = CodeStyle(type)
        return result(
            text,
            CodeEditing.newLine(in: text, selection: selection, guides: IndentGuides(text as String, usualStep: style.step), style: style)
        )
    }

    private func tab(_ marked: String, _ type: ClipType = .code(.typescript)) -> String? {
        let (text, selection) = parse(marked)
        let style = CodeStyle(type)
        return result(
            text,
            CodeEditing.tab(in: text, selection: selection, guides: IndentGuides(text as String, usualStep: style.step), style: style)
        )
    }

    private func shift(deeper: Bool, _ marked: String, _ type: ClipType = .code(.typescript)) -> String? {
        let (text, selection) = parse(marked)
        let style = CodeStyle(type)
        let new = NSMutableString(string: text)
        guard
            let shift = CodeEditing.shift(
                deeper: deeper,
                in: text,
                selection: selection,
                guides: IndentGuides(text as String, usualStep: style.step),
                style: style
            )
        else { return nil }
        for place in shift.places.reversed() { new.replaceCharacters(in: place, with: shift.text) }
        if shift.selection.length > 0 { new.insert("|", at: NSMaxRange(shift.selection)) }
        new.insert("|", at: shift.selection.location)
        return new as String
    }

    @Test func tabMovesSelectedLines() {
        #expect(shift(deeper: true, "if a {\n|\tone\n\ttwo\n|}") == "if a {\n|\t\tone\n\t\ttwo\n|}")
        // The lines are taken whole, wherever the selection begins and ends.
        #expect(shift(deeper: true, "a:\n    o|ne\n    tw|o\nb", .code(.python)) == "a:\n        o|ne\n        tw|o\nb")
        #expect(shift(deeper: true, "|a\r\n\r\n  \r\nb|") == "|  a\r\n\r\n  \r\n  b|")
        // The level of the language if there is none in the text
        #expect(
            shift(deeper: true, "|a\nb|", .code(.go)) == "|\ta\n\tb|" && shift(deeper: true, "|a\nb|", .code(.python)) == "|    a\n    b|"
        )
        #expect(shift(deeper: true, "|a\n|b") == "|  a\n|b" && shift(deeper: true, "|\n\n|") == "|\n\n|")
        // Inside one line Tab is typed as before.
        #expect(
            shift(deeper: true, "a |b| c\nd") == nil && shift(deeper: true, "a|\nb") == nil && shift(deeper: true, "|") == nil
                && shift(deeper: true, "a\n|b|") == nil
        )
    }

    @Test func shiftTabMovesLinesBack() {
        #expect(shift(deeper: false, "if a {\n|\t\tone\n\ttwo\n|}") == "if a {\n|\tone\ntwo\n|}")
        #expect(shift(deeper: false, "a:\n    b:\n      |  one\n   two|", .code(.python)) == "a:\n    b:\n  |  one\ntwo|")
        // A line that is not indented stays, and one line needs no selection.
        #expect(
            shift(deeper: false, "|a\n  b|") == "|a\nb|" && shift(deeper: false, "a\n  b c|") == "a\nb c|"
                && shift(deeper: false, "a\n | b") == "a\n|b"
        )
        #expect(shift(deeper: false, "a|") == "a|" && shift(deeper: false, "|") == "|" && shift(deeper: false, "a\n|") == "a\n|")
        let marked = "|one {\n    two\n\n    three\n}|"
        #expect(shift(deeper: true, marked).flatMap { shift(deeper: false, $0) } == marked)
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
        #expect(
            type(")", "a(|)", isAdded: false) == nil && type("]", "a(|)") == nil && type(")", "a(|") == nil && type(")", "a(|b)|") == nil
        )
    }

    @Test func backspaceRemovesAnEmptyPair() {
        func delete(_ marked: String, _ isAdded: Bool = true) -> String? {
            let (text, selection) = parse(marked)
            return result(text, CodeEditing.deleting(in: text, selection: selection) { _ in isAdded })
        }
        #expect(delete("a = \"|\"") == "a = |" && delete("'|'") == "|" && delete("\"|\"", false) == nil && delete("\"|'") == nil)
        #expect(
            delete("a(|)b") == "a|b" && delete("a(|)", false) == nil && delete("(a|)") == nil && delete("|)") == nil && delete("(|]") == nil
                && delete("(|") == nil
        )
    }

    @Test func openingQuoteAddsTheClosingOne() {
        for quote in ["\"", "'", "`"] {
            #expect(type(quote, "a = |") == "a = \(quote)|\(quote)" && type(quote, "f(|)") == "f(\(quote)|\(quote))")
            #expect(type(quote, "a = \(quote)b|\(quote)") == "a = \(quote)b\(quote)|")
            #expect(type(quote, "a |b c| d") == "a \(quote)|b c|\(quote) d")
            // Before a word, and at the end of a string that was opened before.
            #expect(
                type(quote, "|word") == nil && type(quote, "a = \(quote)b c |") == nil
                    && type(quote, "a = \(quote)|", isAdded: false) == nil
            )
            #expect(type(quote, "\(quote)\(quote)|") == nil)
        }
        #expect(type("\"", "a = \"b\", |") == "a = \"b\", \"|\"" && type("\"", "\"a\n|") == "\"a\n\"|\"")
        // Inside another string and after an escaping backslash.
        #expect(type("'", "a = \"it |\"") == nil && type("\"", "a = \"b \\|") == nil && type("\"", "\\|") == nil)
        #expect(type("\"", "a = \"\\\"b\" + |") == "a = \"\\\"b\" + \"|\"")
    }

    @Test func apostropheIsNotAQuote() {
        #expect(type("'", "// don|") == nil && type("'", "// п|") == nil && type("'", "x1|") == nil && type("\"", "word|") == nil)
        // It does not open a string for what follows it either.
        #expect(type("\"", "// don't |") == "// don't \"|\"")
        #expect(
            type("\"", "x = f|", .code(.python)) == "x = f\"|\"" && type("'", "rb|", .code(.python)) == "rb'|'"
                && type("\"", "xf|", .code(.python)) == nil
        )
        #expect(type("'", "a: &|", .code(.rust)) == nil && type("\"", "a = |", .code(.rust)) == "a = \"|\"")
        #expect(
            type("'", "|", ClipType(.json)) == nil && type("`", "|", ClipType(.json)) == nil
                && type("\"", "{|}", ClipType(.json)) == "{\"|\"}"
        )
        #expect(type("`", "|", .code(.powershell)) == nil && type("'", "echo |", ClipType(.command)) == "echo '|'")
    }

    @Test func tabAddsALevel() {
        #expect(
            tab("|") == "  |" && tab("|", .code(.python)) == "    |" && tab("|", .code(.go)) == "\t|" && tab("a|") == "a |"
                && tab("ab|") == "ab  |"
        )
        // The text says more than its language.
        #expect(
            tab("a {\n    b\n}\n|") == "a {\n    b\n}\n    |" && tab("a {\n\tb\n}\n|") == "a {\n\tb\n}\n\t|"
                && tab("a {\n  b\n}\n|", .code(.go)) == "a {\n  b\n}\n  |"
        )
        #expect(tab("a\n |b| c") == "a\n  | c")
    }

    @Test func indentationFollowsTheLanguage() {
        for type in [ClipType.code(.typescript), .code(.ruby), .code(.yaml), .code(.html), .code(nil), ClipType(.json), ClipType(.command)]
        {
            #expect(newLine("a {|}", type) == "a {\n  |\n}")
        }
        for type in [ClipType.code(.python), .code(.java), .code(.swift), .code(.rust)] {
            #expect(newLine("a {|}", type) == "a {\n    |\n}")
        }
        #expect(newLine("a {\n    b {|}\n}", .code(.typescript)) == "a {\n    b {\n        |\n    }\n}")
        #expect(newLine("a {\n  b {|}\n}", .code(.python)) == "a {\n  b {\n    |\n  }\n}")
    }

    @Test func newLineBetweenBrackets() {
        #expect(newLine("a {|}") == "a {\n    |\n}")
        #expect(newLine("a {|}", .code(.go)) == "a {\n\t|\n}")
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
