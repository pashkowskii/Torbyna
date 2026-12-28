import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// Typing in a formatted text, in the real view. All texts are made up.
@MainActor
@Suite(.serialized)
struct FormattedEditorTests {
    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    /// `EDITOR_SEEDS=50` tries more of them.
    nonisolated private static let seeds = 1...(Int(ProcessInfo.processInfo.environment["EDITOR_SEEDS"] ?? "") ?? 2)
    nonisolated private static let pages = ["broken", "confluence", "crlf", "gdocs", "github", "slack", "word", "tables"]

    private static func page(_ name: String) throws -> String {
        if name == "tables" {
            return
                "<p>Before <b>it</b></p><table><tr><th>Bed</th><th>Plant</th></tr><tr><td>1</td><td><p>two</p><ul><li>three</li></ul></td></tr><tr><td colspan=2></td></tr></table>"
                + "<table><tr><td>next</td><td><i>x</i></td></tr></table><ol><li>one</li><li>two<br>lines</li></ol><blockquote>quote</blockquote><pre>a\n  b</pre>"
        }
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(
            path: "Packages/TorbynaCore/Tests/TorbynaCoreTests/Samples/Pages"
        )
        return try String(contentsOf: folder.appending(path: name + ".html"), encoding: .utf8)
    }

    static func formats(_ html: String) throws -> ClipFormats {
        try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]]))
    }

    static func read(_ html: String) throws -> FormattedText {
        guard case .formatted(let text) = FormattedText.read(try formats(html), text: "") else { throw CocoaError(.formatting) }
        return text
    }

    /// The view alone, ready for typing
    @MainActor final class Field {
        let window: NSWindow, view: FormattedTextView, original: FormattedText
        var reported: EditedText?

        init(_ text: FormattedText, hidden: [NSRange] = [], size: NSSize = NSSize(width: 374, height: 400)) throws {
            original = text
            window = NSWindow(
                contentRect: NSRect(origin: NSPoint(x: -3000, y: 0), size: size),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            let host = NSHostingView(
                rootView: FormattedTextPreview(
                    text: text,
                    hidden: hidden,
                    words: FoundWords(""),
                    l10n: L10n(.english),
                    pasteboard: .withUniqueName()
                )
            )
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> FormattedTextView? { view as? FormattedTextView ?? view.subviews.lazy.compactMap(find).first }
            view = try #require(find(host))
            view.onEdit = { [weak self] in self?.reported = $0 }
            view.setEditing(true, cursor: nil)
            view.undoManager?.groupsByEvent = false
        }

        /// One step of the user, which is at most one step of undo
        func step(_ change: () -> Void) {
            view.undoManager?.beginUndoGrouping()
            change()
            view.breakUndoCoalescing()
            // A sign of Markdown ends it by itself.
            if view.undoManager?.groupingLevel != 0 { view.undoManager?.endUndoGrouping() }
        }
        func type(_ text: String) { step { view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) } }
        func select(_ text: String) { view.setSelectedRange((view.string as NSString).range(of: text)) }
        func put(after text: String) {
            view.setSelectedRange(NSRange(location: NSMaxRange((view.string as NSString).range(of: text)), length: 0))
        }
        func press(_ selector: Selector) {
            // Backspace after a sign of Markdown is an undo.
            if view.hasJustConverted, selector == #selector(NSResponder.deleteBackward) { return view.doCommand(by: selector) }
            step { view.doCommand(by: selector) }
        }
        var lines: [String] { view.string.components(separatedBy: "\n").dropLast() }
    }

    /// Everything that is seen, without the objects that only tell where a block begins
    private static func look(_ text: NSAttributedString) -> [String] {
        var parts: [String] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let style = attributes[.paragraphStyle] as? NSParagraphStyle
            let font = attributes[.font] as? NSFont
            let block = style?.textBlocks.first as? NSTextTableBlock
            let letters = attributes[.letters] as? FormattedLayout.Letters
            let kind = attributes[.paragraphKind] as? FormattedLayout.ParagraphKind
            var part =
                "\(range) \(font?.fontName ?? "") \(font?.pointSize ?? 0) \(style?.firstLineHeadIndent ?? 0) \(style?.headIndent ?? 0) \(style?.paragraphSpacing ?? 0) \(style?.paragraphSpacingBefore ?? 0) \(style?.tailIndent ?? 0) \(style?.lineSpacing ?? 0)"
            part += " \(block.map { [$0.startingRow, $0.startingColumn, $0.rowSpan, $0.columnSpan] } ?? [])"
            part +=
                " \([.codeBlock, .quoteBars, .rule, .listMarker, .inlineCode, .textMark, .underlineStyle, .strikethroughStyle, .toolTip].map { (key: NSAttributedString.Key) in attributes[key] == nil ? "-" : "+" }.joined())"
            part += " \(letters.map { String($0.style.hashValue) } ?? "-") \(kind.map { "\($0.paragraph.origin ?? -1)" } ?? "")"
            part +=
                " \(Set(attributes.keys.map(\.rawValue)).subtracting(["NSColor", "NSFont", "NSParagraphStyle", "TorbynaLetters", "TorbynaParagraph"]).sorted())"
            parts.append(part)
        }
        return parts
    }

    /// What the view has is what it reports, and it looks as if it was opened with this text.
    static func check(_ field: Field, _ state: String) -> Bool {
        guard let storage = field.view.textStorage else { return false }
        let edited = field.view.edited
        let string = edited.formatted.string
        #expect(field.view.string == string, "\(state)")
        #expect(field.reported == nil || field.reported == edited, "\(state)")
        var counted = edited
        #expect(counted.countAgain(NumberedLists(field.original)).isEmpty, "wrong numbers, \(state)")
        guard field.view.string == string, let shown = field.view.formattedLayout else { return false }
        let now = look(storage)
        let fresh = look(NSTextStorage(attributedString: shown.text(edited.paragraphs.indices, of: edited.paragraphs)))
        let other = zip(now, fresh).first { $0 != $1 }
        #expect(now.count == fresh.count && other == nil, "\(state): \(other.map { "\($0.0) | \($0.1)" } ?? "\(now.count) \(fresh.count)")")
        return now == fresh
    }

    // MARK: Many random changes

    /// Keys, pasting, unfinished composition, undo and another width. No cell of a table gets lost, and undo gives the original.
    @Test(arguments: pages, seeds) func randomTyping(_ page: String, _ seed: Int) async throws {
        let field = try Field(Self.read(Self.page(page)))
        let view = field.view
        var random = Random(state: UInt64(seed) &* 7_919)
        var steps: [String] = []
        /// Every place of a table belongs to one cell, and each cell is in one piece.
        func isWhole(_ text: EditedText) -> Bool {
            var cells: [Int: [FormattedText.Cell]] = [:]
            for cell in text.paragraphs.compactMap(\.content.cell) where cells[cell.table]?.last != cell {
                cells[cell.table, default: []].append(cell)
            }
            return cells.values.allSatisfy { own in
                let places = own.flatMap { cell in
                    (cell.row..<cell.row + cell.rows).flatMap { row in (cell.column..<cell.column + cell.columns).map { [row, $0] } }
                }
                return Set(places).count == places.count
                    && places.count == ((places.map { $0[0] }.max() ?? 0) + 1) * ((places.map { $0[1] }.max() ?? 0) + 1)
            }
        }
        let commands: [TextCommand] = [
            .mark(.bold), .mark(.code), .mark(.above), .color(StylePalette.colors[1].color), .highlight(StylePalette.highlight), .clear,
            .body, .heading(1), .quote, .code,
            .list(.dots), .list(.numbers), .list(.tasks), .noList, .indent, .outdent, .done, .align(.center), .line, .moveUp, .moveDown,
            .insertTable, .panel(.info), .panel(.warning), .panel(nil), .fold, .status(.green), .status(nil)
        ]
        let actions: [TableAction] = [
            .rowAbove, .rowBelow, .columnLeft, .columnRight, .rowUp, .rowDown, .moveLeft, .moveRight, .headerRow, .sort(isRising: true),
            .sort(isRising: false), .deleteRow, .deleteColumn, .deleteTable
        ]
        #expect(isWhole(view.edited))
        #expect(Self.check(field, "\(page) before"))
        for step in 1...60 {
            let string = view.string
            let all = string.count
            if Int.random(in: 0..<3, using: &random) > 0 {
                let start = Int.random(in: 0..<all, using: &random)
                let isFar = Int.random(in: 0..<12, using: &random) == 0
                let count = [0, 0, 1, 5, isFar ? all : 30].randomElement(using: &random)!
                let from = string.index(string.startIndex, offsetBy: start)
                let to = string.index(from, offsetBy: count, limitedBy: string.endIndex) ?? string.endIndex
                view.setSelectedRange(NSRange(from..<to, in: string))
            }
            let name: String
            switch Int.random(in: 0..<24, using: &random) {
            case 0...3:
                name = "type"
                field.type(["a", "ї", " ", "word"].randomElement(using: &random)!)
            case 4:
                name = "paste"
                field.type(["one\ntwo", "\n", "a\r\nb\n", "\ta"].randomElement(using: &random)!)
            case 5, 6:
                name = "backspace"
                field.press(#selector(NSResponder.deleteBackward))
            case 7:
                name = "delete"
                field.press(#selector(NSResponder.deleteForward))
            case 8:
                name = "new line"
                field.press(#selector(NSResponder.insertLineBreak))
            case 9:
                name = "delete a word"
                field.press(
                    [
                        #selector(NSResponder.deleteWordBackward), #selector(NSResponder.deleteWordForward),
                        #selector(NSResponder.deleteToBeginningOfLine)
                    ].randomElement(using: &random)!
                )
            case 10:
                name = "compose"
                field.step {
                    let none = NSRange(location: NSNotFound, length: 0)
                    view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
                    if Bool.random(using: &random) { view.insertText("é", replacementRange: none) } else { view.unmarkText() }
                }
            case 11:
                name = "width"
                field.window.setContentSize(NSSize(width: [374, 518, 214].randomElement(using: &random)!, height: 400))
                field.window.contentView?.layoutSubtreeIfNeeded()
            case 12:
                name = "undo"
                if view.undoManager?.canUndo == true { view.undoManager?.undo() }
            case 13, 14, 15:
                let command = commands.randomElement(using: &random)!
                name = "\(command)"
                field.step { view.perform(command) }
            case 16:
                name = "sign"
                for letter in ["- ", "**x**", "## ", "[] "].randomElement(using: &random)! { field.type(String(letter)) }
            case 17, 18:
                let action = actions.randomElement(using: &random)!
                name = "\(action)"
                field.step { view.perform(.table(action)) }
            case 19:
                name = "line"
                let table = view.styleState.table
                let isRow = Bool.random(using: &random)
                field.step {
                    if let table { view.choose(.init(table: table.table, isRow: isRow, index: isRow ? table.row : table.column)) }
                    view.perform(
                        [.mark(.bold), .moveUp, .align(.right), .table(.rowDown), .table(.moveRight)].randomElement(using: &random)!
                    )
                    if Bool.random(using: &random) { view.deleteBackward(nil) }
                }
            case 20, 21:
                let key = [
                    #selector(NSResponder.insertTab), #selector(NSResponder.insertBacktab), #selector(NSResponder.moveUp),
                    #selector(NSResponder.moveDown)
                ].randomElement(using: &random)!
                name = "\(key)"
                field.press(key)
            case 22:
                name = "fold"
                if let title = view.edited.paragraphs.indices.filter({ view.edited.folded(under: $0) != nil }).randomElement(using: &random)
                {
                    view.toggleFold(title)
                }
            default:
                name = "redo"
                if view.undoManager?.canRedo == true { view.undoManager?.redo() }
            }
            steps.append("\(name) \(view.selectedRange())")
            let state = "\(page), seed \(seed), step \(step): \(steps.suffix(4))"
            #expect(isWhole(view.edited), "\(state)")
            let selection = view.selectedRange()
            #expect(NSMaxRange(selection) < view.edited.formatted.string.utf16.count, "\(state)")
            guard Self.check(field, state) else { return }
            // Other tests wait for the same thread.
            await Task.yield()
        }
        let last = view.edited
        while view.undoManager?.canUndo == true { view.undoManager?.undo() }
        #expect(view.edited.isSame(as: field.original), "undo, \(page), seed \(seed)")
        #expect(Self.check(field, "undo, \(page), seed \(seed)"))
        while view.undoManager?.canRedo == true { view.undoManager?.redo() }
        if !steps.contains(where: { $0.hasPrefix("undo") }) { #expect(view.edited == last, "redo, \(page), seed \(seed)") }
    }

    // MARK: Keys

    @Test func listsGoOnAndEnd() throws {
        let field = try Field(Self.read("<p>first <b>x</b></p><ol><li>one</li><li>two</li></ol>"))
        field.put(after: "one")
        field.press(#selector(NSResponder.insertLineBreak))
        field.type("new")
        #expect(field.lines == ["first x", "1.\tone", "2.\tnew", "3.\ttwo"])
        field.press(#selector(NSResponder.insertLineBreak))
        #expect(field.lines == ["first x", "1.\tone", "2.\tnew", "3.\t", "4.\ttwo"])
        field.press(#selector(NSResponder.insertLineBreak))
        #expect(field.lines[3].isEmpty && field.view.selectedRange().length == 0)
        field.view.undoManager?.undo()
        #expect(field.lines == ["first x", "1.\tone", "2.\tnew", "3.\t", "4.\ttwo"])
        // The cursor never stands in the number.
        field.view.setSelectedRange(NSRange(location: (field.view.string as NSString).range(of: "1.\t").location, length: 0))
        #expect((field.view.string as NSString).substring(from: field.view.selectedRange().location).hasPrefix("one"))
        field.press(#selector(NSResponder.deleteBackward))
        #expect(field.lines[1] == "one")
        #expect(Self.check(field, "lists"))
    }

    @Test func tablesStayWhole() throws {
        let field = try Field(
            Self.read("<p>a</p><table><tr><td><b>one</b></td><td>two</td></tr><tr><td></td><td>four</td></tr></table><p>after</p>")
        )
        field.put(after: "one")
        field.type("!")
        #expect(field.lines == ["a", "one!", "two", "", "four", "after"])
        // Deleting goes no further than the edge of the cell.
        for _ in 0..<9 { field.press(#selector(NSResponder.deleteBackward)) }
        field.press(#selector(NSResponder.deleteForward))
        #expect(field.lines == ["a", "", "two", "", "four", "after"])
        field.type("x")
        #expect((field.view.textStorage?.attribute(.font, at: 2, effectiveRange: nil) as? NSFont)?.pointSize == 13)
        field.press(#selector(NSResponder.insertTab))
        #expect(field.lines == ["a", "x", "two", "", "four", "after"])
        // From the text after it the cursor goes to the last cell.
        field.view.setSelectedRange((field.view.string as NSString).range(of: "after"))
        field.view.setSelectedRange(NSRange(location: field.view.selectedRange().location, length: 0))
        field.press(#selector(NSResponder.deleteBackward))
        #expect(
            field.lines.count == 6 && field.view.selectedRange().location == (field.view.string as NSString).range(of: "four").location + 4
        )
        field.view.selectAll(nil)
        field.press(#selector(NSResponder.deleteBackward))
        #expect(field.lines == [""])
        #expect(Self.check(field, "tables"))
    }

    /// Without styles only the letters come from the pasteboard. A tab in the text is typed by nobody.
    @Test func pastingIsPlainAndHasALimit() throws {
        let field = try Field(Self.read("<p>one <b>bold</b> two</p>"))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(
            NSAttributedString(string: "red", attributes: [.foregroundColor: NSColor.red]).rtf(from: NSRange(location: 0, length: 3)),
            forType: .rtf
        )
        pasteboard.setString("red\u{FFFC}", forType: .string)
        field.put(after: "bol")
        field.view.pasteboard = pasteboard
        field.step { field.view.pasteAsPlainText(nil) }
        #expect(
            field.lines == ["one bolredd two"] && field.view.edited.paragraphs[0].content.runs.map(\.text) == ["one ", "bolredd", " two"]
        )
        let before = field.view.edited
        field.type(String(repeating: "a", count: FormattedText.mostLetters))
        #expect(field.view.edited == before && Self.check(field, "limit"))
    }

    /// Styles come with their own buttons later. The ones of the system would not get into the result.
    @Test func fontsOfTheSystemDoNothing() throws {
        let field = try Field(Self.read("<p>one <b>bold</b> two</p>"))
        let view = field.view
        let before = NSAttributedString(attributedString: try #require(view.textStorage))
        view.selectAll(nil)
        field.step {
            view.underline(nil)
            view.alignCenter(nil)
        }
        #expect(view.textStorage?.isEqual(to: before) == true && view.edited.isSame(as: field.original))
        let event = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: NSPoint(x: 30, y: 380),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: field.window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        )
        let titles = (view.menu(for: event)?.items ?? []).flatMap { $0.submenu?.items.compactMap(\.action).map(NSStringFromSelector) ?? [] }
        #expect(!titles.contains("orderFrontFontPanel:") && !titles.contains("underline:"))
    }

    /// A password that is typed gets blurred when the cursor leaves it, a blurred one stays so while the text around it changes.
    @Test func passwordsStayBlurred() throws {
        let text = try Self.read("<p><b>one</b></p><p>password: tulip-Garden7 x</p><p>last</p>")
        let secret = (text.string as NSString).range(of: "tulip-Garden7")
        let field = try Field(text, hidden: [secret])
        #expect(field.view.hiddenRanges == [secret])
        field.put(after: "one")
        field.type("23")
        #expect(field.view.hiddenRanges == [NSRange(location: secret.location + 2, length: secret.length)])
        field.view.setSelectedRange(NSRange(location: field.view.string.utf16.count - 1, length: 0))
        field.put(after: "Garden7 ")
        field.press(#selector(NSResponder.insertLineBreak))
        #expect(field.lines.count == 4 && field.view.hiddenRanges == [NSRange(location: secret.location + 2, length: secret.length)])
    }

    /// Reading and editing are one view, and the first letter does not make another one.
    @Test func nothingMovesWhenEditingBegins() async throws {
        let html =
            "<h2>Plan</h2><p>one <b>bold</b> two</p>" + String(repeating: "<p>words of the plan</p>", count: 60)
            + "<table><tr><td>a</td><td>b</td></tr></table>"
        let plain = try Self.read(html).plainString
        let item = ClipItem(content: .text(plain), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, window, view) = try await open(item, html)
        defer { window.close() }
        #expect(!view.isEditable && model.showsFormatting)
        let scroll = try #require(view.enclosingScrollView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
        let string = view.string
        let frame = view.frame
        let place = scroll.contentView.bounds.minY
        await model.perform(.edit)
        try await settle()
        #expect(
            view.isEditable && window.firstResponder === view && view.string == string && view.frame == frame
                && scroll.contentView.bounds.minY == place
        )
        let cursor = (string as NSString).range(of: "bold")
        view.setSelectedRange(cursor)
        view.insertText("brave", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle()
        #expect(find(window) === view && model.styledDraft?.text == view.edited && model.previewStates == [.edited(.init())])
        #expect(view.edited.paragraphs[1].content.runs.map(\.text) == ["one ", "brave", " two"])
        // Leaving keeps the changes, and ⌘E returns to the same place.
        await model.perform(.escape)
        try await settle()
        #expect(!view.isEditable && model.focus == .list && view.string.contains("brave") && model.showsFormatting)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        await model.perform(.edit)
        try await settle()
        #expect(view.isEditable && view.selectedRange() == NSRange(location: cursor.location + 5, length: 0))
        view.undoManager?.undo()
        try await settle()
        #expect(model.styledDrafts.isEmpty && view.string == string && model.previewStates.isEmpty)
        view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle()
        model.resetEdit(of: item.id)
        try await settle()
        #expect(view.string == string && find(window) === view && view.undoManager?.canUndo == false)
    }

    /// The last ⌘Z brings the original back, but the text on the screen stays the same view with its place, cursor, undo and hidden passwords.
    @Test func undoToTheOriginalStaysInPlace() async throws {
        let html =
            "<p>password: tulip-Garden7</p><p><b>bold</b></p>" + String(repeating: "<p>words of the plan</p>", count: 80) + "<p>the end</p>"
        let plain = try Self.read(html).plainString
        let item = ClipItem(content: .text(plain), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, window, view) = try await open(item, html)
        let scroll = try #require(view.enclosingScrollView)
        defer { window.close() }
        await model.perform(.edit)
        try await settle()
        let string = view.string
        let end = NSMaxRange((string as NSString).range(of: "the end"))
        let none = NSRange(location: NSNotFound, length: 0)
        view.setSelectedRange(NSRange(location: end, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
        view.doCommand(by: #selector(NSResponder.insertLineBreak))
        view.insertText("more", replacementRange: none)
        try await settle()
        #expect(model.styledDrafts.count == 1)
        for _ in 0..<9 where view.undoManager?.canUndo == true {
            view.undoManager?.undo()
            try await settle()
        }
        #expect(
            model.styledDrafts.isEmpty && model.previewStates == [.passwords(isShown: false)] && view.string == string
                && find(window) === view
        )
        #expect(
            view.selectedRange() == NSRange(location: end, length: 0) && scroll.contentView.bounds.minY > 500
                && view.hiddenRanges == [NSRange(location: 10, length: 13)]
        )
        for _ in 0..<9 where view.undoManager?.canRedo == true { view.undoManager?.redo() }
        try await settle()
        #expect(
            model.styledDraft?.text == view.edited && view.string.hasSuffix("the end\nmore\n")
                && view.hiddenRanges == [NSRange(location: 10, length: 13)]
        )
    }

    /// Other widths of the columns change the height of all rows. The cursor stays where it was on the screen, and undo shows what it takes back.
    @Test func largeTableStaysInSight() async throws {
        let rows = (1...250).map { "<tr><td>Row \($0)</td><td>Bed \($0)</td><td>Tulips and <b>roses</b></td><td>\($0 * 3)</td></tr>" }
            .joined()
        let html = "<p>Beds</p><table>\(rows)</table><p>After</p>"
        let item = ClipItem(content: .text(try Self.read(html).plainString), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, window, view) = try await open(item, html)
        let scroll = try #require(view.enclosingScrollView)
        let manager = try #require(view.layoutManager)
        defer { window.close() }
        await model.perform(.edit)
        try await settle()
        let string = view.string
        func line(_ letter: Int) -> CGFloat {
            manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: letter), effectiveRange: nil).minY
                + view.textContainerOrigin.y - scroll.contentView.bounds.minY
        }
        func isInSight(_ letter: Int) -> Bool { (0..<scroll.contentSize.height).contains(line(letter)) }
        view.setSelectedRange(NSRange(location: NSMaxRange((string as NSString).range(of: "Bed 200")), length: 0))
        view.scrollRangeToVisible(view.selectedRange())
        // Rows of one line get two.
        let cell = view.selectedRange().location - 2
        view.insertText(" with a long name", replacementRange: NSRange(location: NSNotFound, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
        let before = line(cell)
        try await settle(.milliseconds(600))
        #expect(abs(line(cell) - before) < 60 && isInSight(cell), "\(before) \(line(cell))")
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
        try await settle()
        view.undoManager?.undo()
        try await settle(.milliseconds(600))
        #expect(
            view.string == string && isInSight(cell) && scroll.contentView.bounds.maxY <= view.frame.maxY + 1,
            "\(line(cell)) \(scroll.contentView.bounds) \(view.frame)"
        )
    }

    // MARK: Drafts and results

    @MainActor final class Output {
        var formats: [ClipFormats] = [], texts: [ClipCapture.Payload] = [], saved: [ClipCapture] = []
    }

    func find(_ window: NSWindow) -> FormattedTextView? {
        func find(_ view: NSView) -> FormattedTextView? { view as? FormattedTextView ?? view.subviews.lazy.compactMap(find).first }
        return window.contentView.flatMap(find)
    }

    func make(_ item: ClipItem, _ html: String, _ recording: RecordingState = .on) async throws -> (
        PanelModel, DatabaseClipRepository, Output
    ) {
        let repository = try DatabaseClipRepository.temporary([item])
        let output = Output()
        try await repository.setFormats(Self.formats(html), id: item.id)
        let model = PanelModel(repository: repository, recording: recording)
        model.onWrite = {
            output.texts.append($0)
            return .written
        }
        model.onWriteFormats = {
            output.formats.append($0)
            return .written
        }
        model.onSaveEdited = {
            output.saved.append($0)
            return try? await repository.add($0, limits: .unlimited)
        }
        await model.prepareForOpening(targetIsTerminal: false)
        return (model, repository, output)
    }

    func open(_ item: ClipItem, _ html: String) async throws -> (PanelModel, DatabaseClipRepository, NSWindow, FormattedTextView) {
        let (model, repository, _) = try await make(item, html)
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 880, height: 560),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PanelView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        try await settle()
        return (model, repository, window, try await found { find(window) })
    }

    func change(_ model: PanelModel, _ word: String, _ new: String) throws {
        guard let item = model.shown?.item, case .text(let original, _) = model.formatting else { throw CocoaError(.formatting) }
        var text = model.styledDraft?.text ?? EditedText(original)
        let index = try #require(text.paragraphs.firstIndex { $0.content.runs.map(\.text).joined().contains(word) })
        let range = (text.paragraphs[index].content.runs.map(\.text).joined() as NSString).range(of: word)
        _ = text.apply(
            text.replacing(TextPlace(index, range.location), TextPlace(index, NSMaxRange(range)), with: new),
            NumberedLists(original)
        )
        model.edit(text, of: item, original)
    }

    func html(_ formats: ClipFormats?) -> String? {
        formats?.items.first?.first { $0.type == "public.html" }.map { String(decoding: $0.data, as: UTF8.self) }
    }

    @Test func changedTextIsPastedWithItsStylesAndSaved() async throws {
        let page = "<p>Dear <b>Olena</b>, see <a href=\"https://example.org\">the plan</a></p><p>Bye</p>"
        let item = ClipItem(content: .text("Dear Olena, see the plan\nBye"), type: ClipType(.text), lastCopiedAt: Date())
        let (model, repository, output) = try await make(item, page)
        // Nothing changed: the bytes of the copy.
        await model.choose(item.id, .copy)
        #expect(try output.formats == [Self.formats(page)] && output.saved.isEmpty)
        model.rememberCursor(NSRange(location: 3, length: 0), of: item.id)
        try change(model, "Olena", "Marta")
        #expect(model.isEdited(item.id) && model.editedText(item.id) == "Dear Marta, see the plan\nBye" && model.drafts.isEmpty)
        await model.choose(item.id, .copy)
        #expect(html(output.formats.last) == page.replacing("Olena", with: "Marta") && output.texts.isEmpty)
        let capture = try #require(output.saved.first)
        #expect(output.saved.count == 1 && capture.payload == .text("Dear Marta, see the plan\nBye") && model.styledDrafts.isEmpty)
        await model.historyChanged()
        let new = try #require(model.list.items.first { $0.id != item.id })
        let old = try await repository.formats(item.id)
        let saved = try await repository.formats(new.id)
        #expect(
            try model.list.items.count == 2 && old == Self.formats(page) && saved == output.formats.last && new.type == ClipType(.text)
                && new.hasFormats
        )
        #expect(model.cursors == [new.id: NSRange(location: 3, length: 0)])
        #expect(try await repository.item(item.id).text == item.text)
    }

    @Test func plainPastingStillSavesStyles() async throws {
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, output) = try await make(item, "<p>one <b>bold</b></p>")
        try change(model, "one", "two")
        await model.choose(item.id, .copy, isPlain: true)
        #expect(
            output.texts == [.text("two bold")] && output.formats.isEmpty
                && html(output.saved.first?.edit?.formats) == "<p>two <b>bold</b></p>"
        )

        // The plain result of ⌘J takes the place of the changes, and undoing it brings the styles back.
        try change(model, "one", "six")
        let shown = try #require(model.shown?.item)
        model.edit("six bolder", of: shown)
        #expect(!model.showsFormatting && model.styledDrafts.isEmpty && model.drafts[item.id] == "six bolder" && !model.offersPlain)
        model.edit("six bold", of: shown)
        #expect(model.showsFormatting && model.drafts.isEmpty && model.styledDrafts[item.id] != nil && model.offersPlain)
    }

    @Test func pauseKeepsTheChanges() async throws {
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, output) = try await make(item, "<p>one <b>bold</b></p>", .off)
        try change(model, "one", "two")
        #expect(model.previewStates == [.edited(.init(isSaved: false))])
        await model.choose(item.id, .copy)
        #expect(output.formats.count == 1 && output.saved.isEmpty && model.styledDrafts[item.id] != nil)
        model.onSaveEdited = { _ in nil }
        model.resume()
        await model.choose(item.id, .copy)
        #expect(output.formats.count == 2 && model.styledDrafts[item.id] != nil)
    }

    @Test func textWithoutLettersIsNotPasted() async throws {
        let item = ClipItem(content: .text("bold"), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, output) = try await make(item, "<p><b>bold</b></p>")
        try change(model, "bold", " ")
        await model.choose(item.id, .copy)
        #expect(output.formats.isEmpty && output.texts.isEmpty && output.saved.isEmpty && model.styledDraft?.hasLetters == false)
    }

    /// One of several chosen items is edited: it goes with its changes and its styles.
    @Test func severalItemsKeepTheStyles() async throws {
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let (model, repository, output) = try await make(item, "<p>one <b>bold</b></p>")
        try await repository.add(ClipCapture(.text("other"), date: Date() - 100), limits: .unlimited)
        await model.historyChanged()
        try change(model, "one", "two")
        await model.perform(.extendChoice(1))
        await model.waitForPreview()
        await model.perform(.primary)
        #expect(
            html(output.formats.last)?.contains("two <b>bold</b>") == true && html(output.formats.last)?.contains("other") == true
                && output.saved.isEmpty && model.isEdited(item.id)
        )
    }

    /// What the tooltip says is known a moment after typing.
    @Test func lossesAreTold() async throws {
        let item = ClipItem(content: .text("Ask @gardener now"), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, _) = try await make(item, "<p>Ask <span data-node-type=\"mention\">@gardener</span> <b>now</b></p>")
        try change(model, "now", "later")
        try await settle(FormattedDraft.pauseTime + .milliseconds(400))
        guard case .edited(let edited) = model.previewStates.first else {
            Issue.record("not edited")
            return
        }
        #expect(edited.losesMacros && !edited.mayChangeFonts && edited.isSaved)
        #expect(model.previewStates[0].explained(L10n(.ukrainian)) == "Новий запис, цей лишиться. Макроси стануть текстом")
    }

    /// A secret written into a formatted text is found, and a secret item stays one.
    @Test func newPasswordsAreFound() async throws {
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date(), isConcealed: true)
        let (model, _, output) = try await make(item, "<p>one <b>bold</b></p>")
        try change(model, "one", "two")
        let draft = try #require(model.styledDraft)
        #expect(!draft.findSecrets().isEmpty)
        await model.choose(item.id, .copy)
        #expect(output.saved.first?.isConcealed == true)

        let open = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let (other, _, _) = try await make(open, "<p>one <b>bold</b></p>")
        try change(other, "one", "password: tulip-Garden7")
        try await settle(FormattedDraft.pauseTime + .milliseconds(400))
        let found = try #require(other.styledDraft)
        let string = found.text.formatted.string as NSString
        #expect(found.hidden?.map(string.substring) == ["tulip-Garden7"] && other.previewStates.contains(.passwords(isShown: false)))
    }

    /// The changes are shown again before their passwords were looked for, for example after a quick look at another item.
    @Test func newViewHidesPasswordsAtOnce() async throws {
        let html = "<p>one <b>bold</b></p>"
        let item = ClipItem(content: .text("one bold"), type: ClipType(.text), lastCopiedAt: Date())
        let original = try Self.read(html)
        let draft = FormattedDraft(
            EditedText(try Self.read("<p>password: <b>tulip-Garden7</b></p>")),
            of: original,
            isConcealed: false,
            hasSecrets: false,
            byteCount: 8
        ) { EditedCopy(.empty, shown: original) }
        let field = try Field(original)
        field.view.show(.init(text: original, hidden: nil, words: FoundWords(""), l10n: L10n(.english)), draft: draft)
        #expect(
            field.lines == ["password: tulip-Garden7"] && field.view.hiddenRanges == [NSRange(location: 10, length: 13)]
                && item.text == "one bold"
        )
    }

    /// ⌘J gives a plain text, ⌘Z brings the styles back, also the changed ones.
    @Test func undoAfterConversionBringsTheStylesBack() async throws {
        let code = Data("words of the garden plan".utf8).base64EncodedString()
        let html = "<p><b>\(code)</b></p>"
        let item = ClipItem(content: .text(code), type: ClipType(.text), lastCopiedAt: Date())
        for isChanged in [false, true] {
            let (model, _, window, view) = try await open(item, html)
            defer { window.close() }
            if isChanged {
                await model.perform(.edit)
                try await settle()
                view.insertText(" ", replacementRange: NSRange(location: 0, length: 0))
                try await settle(FormattedDraft.pauseTime + .milliseconds(200))
            }
            #expect(model.styledDrafts.count == (isChanged ? 1 : 0))
            await model.convert()
            try await settle()
            #expect(model.drafts[item.id] == "words of the garden plan" && model.styledDrafts.isEmpty && !model.showsFormatting)
            await model.perform(.edit)
            try await settle()
            func plain(_ view: NSView) -> CodeTextView? { view as? CodeTextView ?? view.subviews.lazy.compactMap(plain).first }
            let text = try #require(window.contentView.flatMap(plain))
            #expect(text.string == "words of the garden plan" && text.undoManager?.canUndo == true)
            text.undoManager?.undo()
            try await settle()
            #expect(
                model.drafts.isEmpty && model.styledDrafts.count == (isChanged ? 1 : 0) && model.showsFormatting
                    && find(window)?.string == (isChanged ? " " : "") + code + "\n"
            )
        }
    }

    // MARK: Speed

    /// The longest text and the largest table in the real panel, one letter after another at several places. The time is from the key to the new picture.
    @Test(arguments: ["text", "table"]) func typingIsFast(_ kind: String) async throws {
        let words = "words of a long plan about the garden and the greenhouse "
        let html: String
        if kind == "text" {
            html = (0..<240).map { "<h2>Part \($0)</h2><p>\(words)<b>bold</b> \(words)\(words)</p><ul><li>\(words)</li></ul>" }.joined()
        } else {
            let rows = (0..<100).map { row -> String in "<tr>" + (0..<10).map { "<td>cell \(row) <b>\($0)</b></td>" }.joined() + "</tr>" }
            html = "<p>before</p><table>" + rows.joined() + "</table><p>after</p>"
        }
        let plain = try Self.read(html).plainString
        let item = ClipItem(content: .text(plain), type: ClipType(.text), lastCopiedAt: Date())
        let (model, _, window, view) = try await open(item, html)
        defer { window.close() }
        try await settle()
        await model.perform(.edit)
        try await settle()
        let container = try #require(view.textContainer)
        let host = try #require(window.contentView)
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        view.layoutManager?.ensureLayout(for: container)
        var times: [Double] = []
        var pauses: [Double] = []
        for part in [0.02, 0.5, 0.97] {
            view.setSelectedRange(NSRange(location: Int(Double(view.string.utf16.count) * part), length: 0))
            view.scrollRangeToVisible(view.selectedRange())
            host.cacheDisplay(in: host.bounds, to: image)
            for _ in 0..<25 {
                let start = ContinuousClock.now
                view.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
                host.layoutSubtreeIfNeeded()
                view.layoutManager?.ensureLayout(forBoundingRect: view.visibleRect, in: container)
                times.append((ContinuousClock.now - start) / .milliseconds(1))
                await Task.yield()
            }
            // After a pause the columns, the passwords and the result are counted. How long is the panel busy at once?
            for _ in 0..<200 {
                let start = ContinuousClock.now
                try await Task.sleep(for: .milliseconds(5))
                pauses.append((ContinuousClock.now - start) / .milliseconds(1) - 5)
            }
        }
        #expect(model.styledDraft?.hidden != nil && model.styledDraft?.text == view.edited)
        func text(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
        let sorted = times.sorted()
        let average = times.reduce(0, +) / Double(times.count)
        print(
            "Typing, \(kind), \(view.string.utf16.count) letters: average \(text(average)) ms, worst \(text(sorted.last!)) ms, 95% \(text(sorted[sorted.count * 95 / 100])) ms, first \(text(times[0])) ms, a pause \(text(pauses.max()!)) ms"
        )
        #expect(average < allowed(.milliseconds(50)) / .milliseconds(1))
    }
}
