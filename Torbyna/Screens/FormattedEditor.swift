import AppKit
import TorbynaCore

/// Edits a formatted text in place. The system types inside of a paragraph, everything that touches paragraphs, signs of lists or cells goes through `FormattedEditing`.
class FormattedEditor: CodeTextView, NSTextStorageDelegate, NSLayoutManagerDelegate {
    /// What the view has now
    private(set) var edited = EditedText([])
    /// The length of every paragraph in the view, with its sign and its line break
    private var lengths: [Int] = []
    private(set) var lists = NumberedLists(FormattedText.empty)
    /// Fonts, indents and tables
    var formattedLayout: FormattedLayout?
    /// The text is another one now. The numbers of the paragraphs are the changed ones.
    var onEdit: ((EditedText) -> Void)?
    var onSelect: ((NSRange) -> Void)?
    /// The styles at the cursor or the steps of undo may be others now.
    var onState: (() -> Void)?
    /// ⌘K from the menu of the text
    var onLink: () -> Void = {}
    /// A text without formatting keeps its tabs.
    var takesTabs = false
    var l10n = L10n(.english)

    /// How the next typed letter looks if the user has chosen a style without a selection
    private var typingStyle: FormattedText.Style?
    /// A sign of Markdown has just become a style. Backspace brings the sign back.
    private(set) var hasJustConverted = false
    private var isPasting = false
    /// The row or the column that was chosen by its handle
    private(set) var chosenLine: EditedText.TableLine? { didSet { if chosenLine != oldValue { chosenLineChanged() } } }
    /// The titles whose blocks are folded. This is only how the text is looked at, it is not a part of it.
    private(set) var folds: Set<Int> = [] { didSet { formattedLayout?.folds = folds } }
    /// Tables that have other rows and columns, before they are laid out
    private var reshapedTables: Set<Int> = []
    /// Where the cursor was before the field of a link
    private var beforeLink: NSRange?

    private let holder = UndoHolder()
    /// The view changes its letters by itself.
    private var isApplying = false
    private var isLoading = false
    /// Paragraphs changed since the last report
    private var touched: Range<Int>?

    /// Undo belongs to this text only, not to the whole window.
    private final class UndoHolder: NSObject, NSTextViewDelegate {
        let manager: UndoManager

        @MainActor override init() { manager = UndoManager() }

        func undoManager(for view: NSTextView) -> UndoManager? { manager }
    }

    func prepareForEditing() {
        // The letters have different looks, but nothing except them can be pasted or changed.
        isRichText = true
        importsGraphics = false
        usesFontPanel = false
        usesRuler = false
        allowsUndo = true
        delegate = holder
        layoutManager?.delegate = self
        textStorage?.delegate = self
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(undoOrRedo), name: name, object: holder.manager)
        }
    }

    /// Another text. The steps of undo belong to the old one.
    func load(_ text: EditedText, original: FormattedText) {
        (edited, lists) = (text, NumberedLists(original))
        holder.manager.removeAllActions()
        (touched, typingStyle, hasJustConverted) = (nil, nil, false)
        (chosenLine, folds) = (nil, [])
    }

    /// Puts all letters again, for example for another width. The same letters keep undo and the cursor.
    func layoutAll() {
        guard let formattedLayout, let textStorage else { return }
        formattedLayout.folds = folds
        let text = formattedLayout.text(0..<edited.paragraphs.count, of: edited.paragraphs)
        if textStorage.length == text.length, textStorage.string == text.string {
            restyle(0..<edited.paragraphs.count)
        } else {
            // The selection moves while the text is replaced, and the old lengths are not those of the new text.
            lengths = []
            isLoading = true
            textStorage.setAttributedString(text)
            isLoading = false
            setSelectedRange(NSRange(location: 0, length: 0))
        }
        lengths = edited.paragraphs.map { $0.content.signLength + $0.content.count + 1 }
    }

    // MARK: Places

    private func start(of paragraph: Int) -> Int { lengths[..<paragraph].reduce(0, +) }

    /// The letters of the paragraphs in the view
    func letters(of paragraphs: Range<Int>) -> NSRange {
        NSRange(location: start(of: paragraphs.lowerBound), length: lengths[paragraphs].reduce(0, +))
    }

    private func paragraph(at location: Int) -> (index: Int, start: Int) {
        var start = 0
        for (index, length) in lengths.enumerated() {
            if location < start + length { return (index, start) }
            start += length
        }
        return (max(lengths.count - 1, 0), start - (lengths.last ?? 0))
    }

    func paragraphIndex(at location: Int) -> Int { paragraph(at: location).index }

    private func place(_ location: Int) -> TextPlace {
        let (index, start) = paragraph(at: location)
        let content = edited.paragraphs[index].content
        return TextPlace(index, min(max(location - start - content.signLength, 0), content.count))
    }

    private func location(_ place: TextPlace) -> Int {
        start(of: place.paragraph) + edited.paragraphs[place.paragraph].content.signLength + place.letter
    }

    /// The whole change is in the letters of one paragraph.
    private func isInside(_ range: NSRange, _ text: String) -> Bool {
        let (index, start) = paragraph(at: range.location)
        let content = edited.paragraphs[index].content
        let first = start + content.signLength
        return content.kind != .line && range.location >= first && NSMaxRange(range) <= first + content.count
            && !text.contains(where: \.isNewline)
    }

    /// The signs of lists cannot be selected in parts, and the cursor does not stand in them.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        guard !lengths.isEmpty, let textStorage, textStorage.length > 0 else {
            return super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        }
        let old = selectedRange()
        let last = textStorage.length - 1
        super.setSelectedRanges(
            ranges.map { value in
                var start = min(value.rangeValue.location, last)
                var end = min(NSMaxRange(value.rangeValue), last)
                let first = paragraph(at: start)
                let sign = first.start + edited.paragraphs[first.index].content.signLength
                if start == end {
                    start = max(start, sign)
                    return NSValue(range: NSRange(location: start, length: 0))
                }
                if start > first.start, start < sign { start = old.location <= first.start ? sign : first.start }
                let other = paragraph(at: end)
                let otherSign = other.start + edited.paragraphs[other.index].content.signLength
                if end > other.start, end < otherSign { end = NSMaxRange(old) >= otherSign ? other.start : otherSign }
                return NSValue(range: NSRange(location: min(start, end), length: abs(end - start)))
            },
            affinity: affinity,
            stillSelecting: stillSelecting
        )
        guard isEditable, !isApplying else { return }
        (typingStyle, hasJustConverted, chosenLine) = (nil, false, nil)
        if !stillSelecting, selectedRange().length == 0 { openFold(at: selectedRange().location) }
        prepareTyping()
        onSelect?(selectedRange())
        stateChanged()
    }

    /// From the beginning of an item the cursor goes over its sign.
    private func moveOverSign(_ usual: () -> Void) {
        let place = place(selectedRange().location)
        guard selectedRange().length == 0, place.letter == 0, edited.paragraphs[place.paragraph].content.marker != nil else {
            return usual()
        }
        guard place.paragraph > 0 else { return }
        setSelectedRange(NSRange(location: start(of: place.paragraph) - 1, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    override func moveLeft(_ sender: Any?) { moveOverSign { super.moveLeft(sender) } }
    override func moveBackward(_ sender: Any?) { moveOverSign { super.moveBackward(sender) } }
    override func moveWordLeft(_ sender: Any?) { moveOverSign { super.moveWordLeft(sender) } }
    override func moveWordBackward(_ sender: Any?) { moveOverSign { super.moveWordBackward(sender) } }

    // MARK: Typing

    /// New letters look like their neighbors. The system may still remember the paragraph where the cursor was before.
    private func prepareTyping() {
        if let attributes = attributesAtCursor { typingAttributes = attributes }
    }

    private var attributesAtCursor: [NSAttributedString.Key: Any]? {
        guard let formattedLayout, let textStorage, !lengths.isEmpty else { return nil }
        let range = selectedRange()
        let place = place(range.location)
        let content = edited.paragraphs[place.paragraph].content
        let own = textStorage.attributes(at: start(of: place.paragraph) + lengths[place.paragraph] - 1, effectiveRange: nil)
        var attributes = formattedLayout.attributes(
            typingStyle ?? edited.style(at: place, to: range.length > 0 ? self.place(NSMaxRange(range)) : nil),
            in: content
        )
        for key in FormattedLayout.paragraphKeys { attributes[key] = own[key] }
        return attributes
    }

    /// After an unfinished composition the system puts the next one with the look of the place where the first one was.
    /// - Parameter count: how many letters are typed
    private func keepingLook(_ count: Int, _ change: () -> Void) {
        let wanted = attributesAtCursor
        change()
        guard let wanted else { return }
        let cursor = selectedRange().location
        let marked = markedRange()
        let new =
            marked.location != NSNotFound && marked.length > 0
            ? marked : NSRange(location: max(cursor - count, 0), length: min(count, cursor))
        keepLook(of: new, wanted)
    }

    private func keepLook(of new: NSRange, _ wanted: [NSAttributedString.Key: Any]) {
        guard let textStorage, new.length > 0, NSMaxRange(new) < textStorage.length else { return }
        let index = paragraphIndex(at: new.location)
        let all = letters(of: index..<index + 1)
        let now = textStorage.attributes(at: new.location, effectiveRange: nil)
        let keys = [NSAttributedString.Key.font, .letters] + FormattedLayout.paragraphKeys
        if keys.contains(where: { now[$0] as? NSObject != wanted[$0] as? NSObject }) {
            textStorage.setAttributes(wanted, range: new)
            edited.paragraphs[index] = read(all, textStorage)
            onEdit?(edited)
        }
        guard let style = wanted[.paragraphStyle] as? NSParagraphStyle,
            textStorage.attribute(.paragraphStyle, at: all.location, effectiveRange: nil) as? NSParagraphStyle != style
                || textStorage.attribute(.paragraphStyle, at: NSMaxRange(all) - 1, effectiveRange: nil) as? NSParagraphStyle != style
        else { return }
        textStorage.addAttribute(.paragraphStyle, value: style, range: all)
    }

    override func unmarkText() {
        let marked = markedRange()
        let wanted = attributesAtCursor
        super.unmarkText()
        if marked.location != NSNotFound, let wanted { keepLook(of: marked, wanted) }
    }

    /// The preview could not show a larger text with its formatting.
    private func hasRoom(for text: String) -> Bool {
        guard (textStorage?.length ?? 0) + text.utf16.count > FormattedText.mostLetters else { return true }
        guard edited.paragraphs.reduce(0, { $0 + $1.content.count }) + text.utf16.count - selectedRange().length > FormattedText.mostLetters
        else { return true }
        NSSound.beep()
        return false
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable else { return }
        let text = string as? String ?? (string as? NSAttributedString)?.string ?? ""
        let isTyped = !hasMarkedText() && !isPasting
        chosenLine = nil
        // Typing does not replace a picture, and a space shows it larger.
        if isTyped, let picture = selectedPicture {
            if text == " " { enlarge(picture) }
            return
        }
        if replacementRange.location == NSNotFound, !hasMarkedText() {
            guard hasRoom(for: text) else { return }
            if !isInside(selectedRange(), text) { return change(selectedRange(), text) }
            prepareTyping()
        }
        keepingLook(text.utf16.count) { super.insertText(text, replacementRange: replacementRange) }
        if isTyped { findSign(after: text) }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard isEditable, selectedPicture == nil else { return }
        chosenLine = nil
        if !hasMarkedText(), replacementRange.location == NSNotFound {
            // On a line and over several paragraphs the place has to be made first.
            if !isInside(self.selectedRange(), "") {
                if edited.paragraphs[place(self.selectedRange().location).paragraph].content.kind == .line, self.selectedRange().length == 0
                {
                    newLine()
                } else {
                    change(self.selectedRange(), "")
                }
            }
            prepareTyping()
        }
        keepingLook(0) { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
    }

    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        // Fonts and colors of the system would be seen here, but not in what is pasted.
        guard strings != nil || isApplying else { return false }
        guard !isApplying, !holder.manager.isUndoing, !holder.manager.isRedoing, !lengths.isEmpty, let strings,
            let first = ranges.first?.rangeValue, let last = ranges.last?.rangeValue
        else {
            return super.shouldChangeText(inRanges: ranges, replacementStrings: strings)
        }
        let range = NSUnionRange(first, last)
        let text = strings.first ?? ""
        if ranges.count == 1, isInside(range, text) { return super.shouldChangeText(inRanges: ranges, replacementStrings: strings) }
        guard ranges.count == 1 else { return false }
        if range == selectedRange() {
            change(range, text)
        } else if text.isEmpty {
            // Deleting up to a word or an edge never goes into another paragraph.
            let own = paragraph(at: selectedRange().location)
            let sign = own.start + edited.paragraphs[own.index].content.signLength
            let part = NSIntersectionRange(range, NSRange(location: sign, length: edited.paragraphs[own.index].content.count))
            if part.length > 0 { change(part, "") }
        }
        return false
    }

    override func deleteBackward(_ sender: Any?) {
        if hasJustConverted, !hasMarkedText() { return holder.manager.undo() }
        if chosenLine != nil { return deleteChosenLine() }
        if isEditable, selectedRange().length == 0, !hasMarkedText(), !edited.paragraphs.isEmpty,
            let picture = edited.picture(before: place(selectedRange().location))
        {
            return select(picture)
        }
        delete(deletingBackward) { super.deleteBackward(sender) }
    }
    private func deletingBackward(_ place: TextPlace) -> EditedText.KeyResult { edited.deletingBackward(at: place, lists) }
    override func deleteWordBackward(_ sender: Any?) { delete(deletingBackward) { super.deleteWordBackward(sender) } }
    override func deleteToBeginningOfLine(_ sender: Any?) { delete(deletingBackward) { super.deleteToBeginningOfLine(sender) } }
    override func deleteToBeginningOfParagraph(_ sender: Any?) { delete(deletingBackward) { super.deleteToBeginningOfParagraph(sender) } }
    override func deleteForward(_ sender: Any?) { delete(edited.deletingForward) { super.deleteForward(sender) } }
    override func deleteWordForward(_ sender: Any?) { delete(edited.deletingForward) { super.deleteWordForward(sender) } }
    override func deleteToEndOfLine(_ sender: Any?) { delete(edited.deletingForward) { super.deleteToEndOfLine(sender) } }
    override func deleteToEndOfParagraph(_ sender: Any?) { delete(edited.deletingForward) { super.deleteToEndOfParagraph(sender) } }

    private func delete(_ result: (TextPlace) -> EditedText.KeyResult, _ usual: () -> Void) {
        if chosenLine != nil { return deleteChosenLine() }
        guard isEditable, !edited.paragraphs.isEmpty else { return }
        if hasMarkedText() { return usual() }
        if selectedRange().length > 0 { return isInside(selectedRange(), "") ? usual() : change(selectedRange(), "") }
        switch result(place(selectedRange().location)) {
        case .edit(let edit): perform(edit)
        case .move(let place):
            setSelectedRange(NSRange(location: location(place), length: 0))
            scrollRangeToVisible(selectedRange())
        case .nothing: break
        case .usual: usual()
        }
    }

    override func insertNewline(_ sender: Any?) { newLine() }
    /// ⌥Enter
    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        guard isEditable, !edited.paragraphs.isEmpty, !hasMarkedText(), selectedPicture == nil else { return }
        if selectedRange().length > 0 { change(selectedRange(), "") }
        perform(edited.lineBreak(at: place(selectedRange().location), lists))
    }
    override func insertLineBreak(_ sender: Any?) { newLine() }
    override func insertParagraphSeparator(_ sender: Any?) { newLine() }

    private func newLine() {
        guard isEditable, !edited.paragraphs.isEmpty, !hasMarkedText() else { return }
        // The new paragraph comes after a picture and not in its place.
        if selectedPicture != nil { setSelectedRange(NSRange(location: NSMaxRange(selectedRange()), length: 0)) }
        let range = selectedRange()
        guard range.length == 0 else { return perform(edited.replacing(place(range.location), place(NSMaxRange(range)), with: "\n")) }
        let sign = edited.isStyled ? edited.sign(beforeNewLineAt: place(range.location)) : nil
        perform(edited.newLine(at: place(range.location), lists))
        guard let (found, command) = sign else { return }
        var edit = found
        // The new line goes with it.
        edit.range = edit.range.lowerBound..<edit.range.upperBound + 1
        convert(edit, name: l10n(command.name))
    }

    /// Items change their level. In a text without formatting it is a letter, and in a table the next cell.
    override func insertTab(_ sender: Any?) {
        guard isEditable, !hasMarkedText(), !goToCell(isBack: false) else { return }
        let state = styleState
        if state.list != nil || state.level > 0 {
            perform(.indent)
        } else if takesTabs, state.kind == .body || state.kind == .code {
            insertText("\t", replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }
    override func insertBacktab(_ sender: Any?) {
        guard isEditable, !hasMarkedText(), !goToCell(isBack: true) else { return }
        let state = styleState
        if state.list != nil || state.level > 0 { perform(.outdent) }
    }
    override func insertTabIgnoringFieldEditor(_ sender: Any?) {}

    /// Under a code block or a table at the end of the text there is no place for the cursor yet.
    override func moveDown(_ sender: Any?) {
        if leaveCell(isUp: false) { return }
        guard isEditable, selectedRange().length == 0, isInLastLine, let edit = edited.paragraphAfterEnd() else {
            return super.moveDown(sender)
        }
        perform(edit)
    }

    override func moveUp(_ sender: Any?) {
        if leaveCell(isUp: true) { return }
        // Above a code block or a line at the beginning of the text there is no place either.
        guard isEditable, selectedRange().length == 0, let first = edited.paragraphs.first?.content,
            first.kind == .code || first.kind == .line, isAtEdge(of: 0..<1, isUp: true), let edit = edited.paragraphBeforeStart()
        else { return super.moveUp(sender) }
        perform(edit)
    }

    private var isInLastLine: Bool {
        guard let layoutManager, let textStorage, !edited.paragraphs.isEmpty else { return false }
        let cursor = selectedRange().location
        let index = paragraphIndex(at: cursor)
        let cell = edited.paragraphs[index].content.cell
        // All cells of the last row are at the bottom.
        guard
            edited.paragraphs[(index + 1)...].allSatisfy({ other in
                cell != nil
                    && other.content.cell.map { $0.table == cell?.table && $0.row == cell?.row && $0.column != cell?.column } == true
            })
        else { return false }
        let end = min(NSMaxRange(letters(of: index..<index + 1)), textStorage.length) - 1
        func line(_ letter: Int) -> CGFloat {
            layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: letter), effectiveRange: nil).minY
        }
        return line(min(cursor, end)) == line(end)
    }

    // MARK: Styles

    var textSelection: TextSelection { textSelection(selectedRange()) }
    func textSelection(_ range: NSRange) -> TextSelection { TextSelection(place(range.location), place(NSMaxRange(range))) }

    /// What the row of styles shows
    var styleState: StyleState { lengths.isEmpty ? StyleState() : edited.state(of: textSelection, typing: typingStyle) }

    /// An action of the row, a menu or a key. Without a selection a style of letters belongs to what is typed next.
    func perform(_ command: TextCommand) {
        guard isEditable, !edited.paragraphs.isEmpty, !hasMarkedText() else { return }
        if case .table(let action) = command { return perform(action) }
        if let line = chosenLine { return perform(command, on: line) }
        let selection = textSelection
        // A picture can only be moved.
        guard edited.picture(in: selection) == nil || command == .moveUp || command == .moveDown else { return }
        if selection.isEmpty, command.isForLetters {
            let state = styleState
            guard state.hasStyles, command != .mark(.bold) || state.canBeBold else { return }
            var style = typingStyle ?? edited.style(at: selection.start)
            style.apply(command, state)
            typingStyle = style
            prepareTyping()
            stateChanged()
            return
        }
        guard let edit = edited.applying(command, to: selection, lists) else { return }
        let isMove = command == .moveUp || command == .moveDown
        if isMove { fadeMove() }
        perform(edit, name: l10n(command.name), scrolls: isMove || command == .line || command == .insertTable)
    }

    private func fadeMove() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CATransition()
        fade.duration = 0.15
        layer?.add(fade, forKey: "move")
    }

    /// A click on the checkbox of an item, also while the text is only read
    func toggleTask(_ index: Int) {
        guard let edit = edited.toggling(index, cursor: textSelection) else { return }
        let isDone = edit.new[0].content.marker == "☑"
        perform(edit, name: l10n("Mark as Done"), scrolls: false)
        announce(l10n(isDone ? "Task, done" : "Task, not done"))
    }

    /// In a text without any style yet the signs stay letters, otherwise a note would change without being asked.
    private func findSign(after text: String) {
        guard text == " " || ["*", "~", "`"].contains(text), edited.isStyled, selectedRange().length == 0 else { return }
        let place = place(selectedRange().location)
        if text == " " {
            if let (edit, command) = edited.sign(beforeSpaceAt: place, lists) { convert(edit, name: l10n(command.name)) }
        } else if let (edit, mark, next) = edited.sign(closedAt: place) {
            convert(edit, name: l10n(TextCommand.mark(mark).name))
            // What is typed next is usual again.
            typingStyle = next
            prepareTyping()
            stateChanged()
        }
    }

    /// One step of undo of its own, so what was typed comes back exactly.
    private func convert(_ edit: ParagraphEdit, name: String) {
        startStep()
        perform(edit, name: name)
        hasJustConverted = true
        announce(name)
    }

    /// Another step of undo, also within the same event. The group stays open, because the undo manager closes it with the event.
    func startStep() {
        let manager = holder.manager
        breakUndoCoalescing()
        guard manager.groupingLevel > 0 else { return }
        while manager.groupingLevel > 0 { manager.endUndoGrouping() }
        manager.beginUndoGrouping()
    }

    /// The changes made before the text got its first style are one step under all others.
    func rememberOriginal(_ text: EditedText) {
        guard let formattedLayout, let textStorage, text != edited else { return }
        let old = formattedLayout.text(0..<text.paragraphs.count, of: text.paragraphs)
        let all = NSRange(location: 0, length: textStorage.length)
        holder.manager.registerUndo(withTarget: self) { view in
            MainActor.assumeIsolated { view.replace([(all, old)], cursor: NSRange(location: 0, length: 0)) }
        }
        breakUndoCoalescing()
    }

    var canUndo: Bool { holder.manager.canUndo }
    var canRedo: Bool { holder.manager.canRedo }
    func takeBack() { if !hasMarkedText(), canUndo { holder.manager.undo() } }
    func repeatAgain() { if !hasMarkedText(), canRedo { holder.manager.redo() } }

    // MARK: Find and replace

    /// Dots and numbers of lists are not letters of the text.
    override func places(of query: String) -> [NSRange] {
        super.places(of: query).filter { range in
            let (index, start) = paragraph(at: range.location)
            return range.location >= start + edited.paragraphs[index].content.signLength
        }
    }

    override func showFound(_ place: NSRange) {
        openFold(at: place.location)
        super.showFound(place)
    }

    /// Every place keeps its style.
    override func replace(_ places: [NSRange], with text: String) -> Bool {
        guard isEditable, !hasMarkedText(), let edit = edited.replacing(places.map(textSelection), with: text) else { return false }
        let hidden = hiddenRanges
        perform(edit, name: l10n("Replace"), scrolls: false)
        // Passwords between the changed places stay blurred too.
        for range in hidden {
            let shift = places.reduce(0) { $1.location < range.location ? $0 + text.utf16.count - $1.length : $0 }
            let moved = NSRange(location: range.location + shift, length: range.length)
            if let textStorage, NSMaxRange(moved) <= textStorage.length { textStorage.addAttribute(.secret, value: true, range: moved) }
        }
        return true
    }

    /// Without the signs of lists
    func plainLetters(in selection: TextSelection? = nil) -> String {
        guard !edited.paragraphs.isEmpty else { return "" }
        let first = selection?.start ?? TextPlace(0, 0)
        let last = selection?.end ?? TextPlace(edited.paragraphs.count - 1, edited.paragraphs[edited.paragraphs.count - 1].content.count)
        return (first.paragraph...last.paragraph).map { index in
            let content = edited.paragraphs[index].content
            let letters = content.runs.map(\.text).joined() as NSString
            let start = index == first.paragraph ? first.letter : 0
            let end = index == last.paragraph ? last.letter : letters.length
            return letters.substring(with: NSRange(location: min(start, letters.length), length: max(min(end, letters.length) - start, 0)))
        }.joined(separator: "\n")
    }

    // MARK: Links

    /// What ⌘K is about and the line of its words in the visible part of the text. `nil` in a code block.
    func findLink() -> (place: EditedText.LinkPlace, line: NSRect)? {
        guard isEditable, !edited.paragraphs.isEmpty, !hasMarkedText(), let place = edited.linkPlace(textSelection) else { return nil }
        let range = NSRange(
            location: location(place.selection.start),
            length: location(place.selection.end) - location(place.selection.start)
        )
        scrollRangeToVisible(NSRange(location: NSMaxRange(range), length: 0))
        return (place, line(of: range))
    }

    /// The words that become a link are selected while its address is typed. Then the cursor goes back.
    func showLinkWords(_ place: EditedText.LinkPlace) {
        guard textSelection.isEmpty, !place.selection.isEmpty else { return }
        beforeLink = selectedRange()
        setSelectedRange(
            NSRange(location: location(place.selection.start), length: location(place.selection.end) - location(place.selection.start))
        )
    }

    func hideLinkWords() {
        if let beforeLink { setSelectedRange(beforeLink) }
        beforeLink = nil
    }

    /// The last line of these letters. If they begin in it, it begins with them.
    private func line(of range: NSRange) -> NSRect {
        guard let layoutManager, let textContainer, let scroll = enclosingScrollView, layoutManager.numberOfGlyphs > 0 else { return .zero }
        let last = layoutManager.glyphIndexForCharacter(at: max(NSMaxRange(range) - (range.length > 0 ? 1 : 0), range.location))
        var glyphs = NSRange()
        var line = layoutManager.lineFragmentUsedRect(forGlyphAt: last, effectiveRange: &glyphs)
        let own = NSIntersectionRange(layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), glyphs)
        let letters = layoutManager.boundingRect(
            forGlyphRange: own.length > 0 ? own : NSRange(location: last, length: 0),
            in: textContainer
        )
        (line.origin.x, line.size.width) = (letters.minX, letters.width)
        let visible = scroll.contentView.bounds
        return line.offsetBy(dx: textContainerOrigin.x - visible.minX, dy: textContainerOrigin.y - visible.minY)
    }

    /// - Parameter address: `nil` takes the link away.
    func setLink(_ address: String?, at place: EditedText.LinkPlace, name: LocalizedStringResource, isPasted: Bool = false) {
        guard isEditable, var edit = edited.linking(place, to: address) else { return }
        // Without a selection the cursor stays where it was, and after pasting it goes on after the words.
        if isPasted {
            (edit.start, edit.cursor) = (nil, place.selection.end)
        } else if textSelection.isEmpty, !place.selection.isEmpty {
            (edit.start, edit.cursor) = (nil, textSelection.start)
        }
        startStep()
        perform(edit, name: l10n(name))
    }

    private func addLinkLines(to menu: ActionMenu) {
        guard let place = edited.linkPlace(textSelection) else { return }
        guard let address = place.address else {
            if isEditable { menu.add(l10n("Add Link"), key: "k", modifiers: .command) { [weak self] in self?.onLink() } }
            return
        }
        if isEditable { menu.add(l10n("Edit Link"), key: "k", modifiers: .command) { [weak self] in self?.onLink() } }
        if !address.isEmpty {
            menu.add(l10n("Copy Address")) { [weak self] in
                guard let self else { return }
                pasteboard.clearContents()
                pasteboard.setString(address, forType: .string)
                if isConcealed { PasteboardWriter.markAsConcealed(pasteboard) }
            }
        }
        if isEditable { menu.add(l10n("Remove Link")) { [weak self] in self?.setLink(nil, at: place, name: "Remove Link") } }
    }

    // MARK: Menu

    /// The one of the system offers fonts, substitutions and a search on the internet.
    override func menu(for event: NSEvent) -> NSMenu? {
        // It also selects the word under the pointer.
        guard super.menu(for: event) != nil else { return nil }
        let menu = ActionMenu()
        let hasSelection = selectedRange().length > 0 || chosenLine != nil
        if let picture = selectedPicture {
            menu.addPicture(canEnlarge: canEnlarge(picture), l10n) { [weak self] in
                self?.enlarge(picture)
            } delete: { [weak self] in
                self?.deleteBackward(nil)
            } perform: { [weak self] in
                self?.perform($0)
            }
            return menu
        }
        if isEditable { menu.add(l10n("Cut"), key: "x", modifiers: .command, isEnabled: hasSelection) { [weak self] in self?.cut(nil) } }
        menu.add(l10n("Copy"), key: "c", modifiers: .command, isEnabled: hasSelection) { [weak self] in self?.copy(nil) }
        if isEditable {
            menu.add(l10n("Paste"), key: "v", modifiers: .command) { [weak self] in self?.paste(nil) }
            menu.add(l10n("Paste Here Without Styles"), key: "v", modifiers: [.option, .shift, .command]) { [weak self] in
                self?.pasteAsPlainText(nil)
            }
        }
        menu.addItem(.separator())
        addLinkLines(to: menu)
        if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
        menu.add(l10n("Select All"), key: "a", modifiers: .command) { [weak self] in self?.selectAll(nil) }
        if isEditable, let table = styleState.table {
            menu.addItem(.separator())
            menu.addTable(table, l10n) { [weak self] in self?.perform($0) }
        }
        if isEditable, let findLine {
            menu.addItem(.separator())
            menu.add(findLine.title, key: "f", modifiers: [.option, .command]) { findLine.open() }
        }
        return menu
    }

    // MARK: Pasting

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.fileURL, .html, .rtfd, .rtf, .string, .png, .tiff] }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { isEditable ? readablePasteboardTypes : [] }

    override func paste(_ sender: Any?) { insert(from: pasteboard, isPlain: false) }
    override func pasteAsPlainText(_ sender: Any?) { insert(from: pasteboard, isPlain: true) }
    /// Something is dropped. What it is in does not matter, the best form is found anyway.
    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        insert(from: pasteboard, isPlain: false)
    }

    @discardableResult private func insert(from pasteboard: NSPasteboard, isPlain: Bool) -> Bool {
        guard isEditable, !hasMarkedText(), !edited.paragraphs.isEmpty else { return false }
        let selection = textSelection
        let isPlain = isPlain || edited.isPlainPlace(selection.start)
        if !isPlain, edited.takesLink(selection), let address = PastedContent.address(in: pasteboard) {
            let isAddress = LinkAddress.pasted(edited.part(selection).plainText) != nil
            if !isAddress {
                setLink(address, at: .init(selection: selection), name: "Add Link", isPasted: true)
                return true
            }
            // An address in the place of another one. The words of a link are its address here, so both change.
            if edited.linkPlace(selection)?.address != nil {
                insert(.styled(.link(address, to: address)))
                return true
            }
        }
        guard let content = PastedContent.read(pasteboard, isPlain: isPlain) else { return false }
        insert(content)
        return true
    }

    func insert(_ content: PastedContent) {
        breakUndoCoalescing()
        switch content {
        case .plain(let text):
            isPasting = true
            defer { isPasting = false }
            insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        case .styled(let text):
            let selection = textSelection
            guard let insertion = edited.inserting(text, selection.start, selection.end, lists) else { return NSSound.beep() }
            add(insertion.embedded)
            perform(insertion.edit, name: l10n("Paste"))
        case .refused: NSSound.beep()
        }
        breakUndoCoalescing()
    }

    /// The whole text becomes another one. ⌘Z brings the old one back.
    /// - Returns: `false` if it would be too large.
    func replaceAll(with text: FormattedText, name: String) -> Bool {
        guard isEditable, !hasMarkedText(), !edited.paragraphs.isEmpty, let insertion = edited.replacingAll(with: text, lists) else {
            NSSound.beep()
            return false
        }
        startStep()
        add(insertion.embedded)
        perform(insertion.edit, name: name)
        return true
    }

    private func add(_ embedded: [String: EmbeddedPicture]) {
        guard !embedded.isEmpty else { return }
        edited.add(embedded)
        picturesAdded(embedded)
    }

    /// They have to be known before the letters around them are laid out.
    func picturesAdded(_ embedded: [String: EmbeddedPicture]) {}

    // MARK: Changes of paragraphs

    private func change(_ range: NSRange, _ text: String) {
        guard isEditable, !edited.paragraphs.isEmpty, range.length > 0 || !text.isEmpty else { return }
        perform(edited.replacing(place(range.location), place(NSMaxRange(range)), with: text))
    }

    /// One step of undo
    private func perform(_ edit: ParagraphEdit, name: String? = nil, scrolls: Bool = true) {
        guard let formattedLayout, let textStorage, !edit.range.isEmpty || !edit.new.isEmpty else { return }
        var new = edited
        let renumbered = new.apply(edit, lists)
        let changed = edit.range.lowerBound..<edit.range.lowerBound + edit.new.count
        guard edit.new.count <= edit.range.count || new.fits else { return NSSound.beep() }
        reshapedTables.formUnion(formattedLayout.takeTables(new.paragraphs))
        let old = letters(of: edit.range)
        let text = formattedLayout.text(changed, of: new.paragraphs)
        keepSecrets(edit, old, text, new)
        var pieces = [(old, text as NSAttributedString)]
        for index in renumbered {
            let before = index < changed.upperBound ? index : index - edit.new.count + edit.range.count
            let own = start(of: before)
            let sign = NSRange(location: own, length: edited.paragraphs[before].content.signLength)
            pieces.append(
                (
                    sign,
                    NSAttributedString(
                        string: (new.paragraphs[index].content.marker ?? "") + "\t",
                        attributes: textStorage.attributes(at: own, effectiveRange: nil)
                    )
                )
            )
        }
        pieces.sort { $0.0.location < $1.0.location }
        func location(_ place: TextPlace) -> Int {
            new.paragraphs[..<place.paragraph].reduce(0) { $0 + $1.content.signLength + $1.content.count + 1 }
                + new.paragraphs[place.paragraph].content.signLength + place.letter
        }
        let end = location(edit.cursor)
        let start = edit.start.map(location) ?? end
        replace(pieces, cursor: NSRange(location: start, length: end - start))
        if let name { holder.manager.setActionName(name) }
        if scrolls { scrollRangeToVisible(selectedRange()) }
        stateChanged()
    }

    /// Everything that was blurred outside of the change stays blurred.
    private func keepSecrets(_ edit: ParagraphEdit, _ old: NSRange, _ text: NSMutableAttributedString, _ new: EditedText) {
        guard !edit.range.isEmpty, !edit.new.isEmpty, let textStorage else { return }
        let was = textStorage.string as NSString
        let now = text.string as NSString
        var same = 0
        var sameEnd = 0
        while same < min(old.length, now.length), was.character(at: old.location + same) == now.character(at: same) { same += 1 }
        while sameEnd < min(old.length, now.length) - same,
            was.character(at: NSMaxRange(old) - 1 - sameEnd) == now.character(at: now.length - 1 - sameEnd)
        { sameEnd += 1 }
        textStorage.enumerateAttribute(.secret, in: old) { value, range, _ in
            guard value != nil else { return }
            let start = range.location - old.location
            let end = start + range.length
            if end < same || same == old.length {
                text.addAttribute(.secret, value: true, range: NSRange(location: start, length: range.length))
            }
            if start > old.length - sameEnd {
                text.addAttribute(.secret, value: true, range: NSRange(location: start + now.length - old.length, length: range.length))
            }
        }
    }

    /// - Parameter pieces: from the first to the last one, in the places of the text before the change
    private func replace(_ pieces: [(range: NSRange, text: NSAttributedString)], cursor: NSRange) {
        guard let textStorage else { return }
        breakUndoCoalescing()
        var back: [(NSRange, NSAttributedString)] = []
        var shift = 0
        for (range, text) in pieces {
            back.append((NSRange(location: range.location + shift, length: text.length), textStorage.attributedSubstring(from: range)))
            shift += text.length - range.length
        }
        let selection = selectedRange()
        holder.manager.registerUndo(withTarget: self) { view in
            MainActor.assumeIsolated {
                view.replace(back, cursor: selection)
                // What is taken back may be out of sight.
                view.scrollRangeToVisible(view.selectedRange())
            }
        }
        isApplying = true
        textStorage.beginEditing()
        for (range, text) in pieces.reversed() { textStorage.replaceCharacters(in: range, with: text) }
        textStorage.endEditing()
        isApplying = false
        layOutTouched()
        setSelectedRange(cursor)
        didChangeText()
        breakUndoCoalescing()
    }

    /// The changed paragraphs get their look again: it depends on their neighbors, and what was taken back may have an old width.
    private func layOutTouched() {
        reshapedTables.formUnion(formattedLayout?.takeTables(edited.paragraphs) ?? [])
        if let touched { restyle(FormattedLayout.neighbors(of: touched, in: edited.paragraphs)) }
        guard !reshapedTables.isEmpty else { return }
        let tables = reshapedTables
        reshapedTables = []
        tablesReshaped(tables)
    }

    /// Tables have come or gone, or have other rows and columns now.
    func tablesReshaped(_ tables: Set<Int>) {}

    /// Puts the look of these paragraphs again. The letters stay, so undo and the cursor stay too.
    func restyle(_ paragraphs: Range<Int>) {
        guard let formattedLayout, let textStorage, !paragraphs.isEmpty else { return }
        let start = lengths.isEmpty ? 0 : start(of: paragraphs.lowerBound)
        let text = formattedLayout.text(paragraphs, of: edited.paragraphs)
        let all = NSRange(location: start, length: text.length)
        guard NSMaxRange(all) <= textStorage.length else { return }
        var hidden: [NSRange] = []
        textStorage.enumerateAttribute(.secret, in: all) { value, range, _ in if value != nil { hidden.append(range) } }
        textStorage.beginEditing()
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            textStorage.setAttributes(attributes, range: NSRange(location: start + range.location, length: range.length))
        }
        for range in hidden { textStorage.addAttribute(.secret, value: true, range: range) }
        textStorage.endEditing()
    }

    // MARK: Reading back

    nonisolated func textStorage(
        _ storage: NSTextStorage,
        didProcessEditing mask: NSTextStorageEditActions,
        range: NSRange,
        changeInLength delta: Int
    ) {
        MainActor.assumeIsolated { if mask.contains(.editedCharacters), !isLoading { readBack(range, delta) } }
    }

    /// Only the changed paragraphs are read, so a long text does not make typing slower.
    private func readBack(_ range: NSRange, _ delta: Int) {
        guard let textStorage, !lengths.isEmpty else { return }
        let (first, start) = paragraph(at: range.location)
        let (after, afterStart) = paragraph(at: NSMaxRange(range) - delta)
        let last = max(after, first)
        let end = start + lengths[first...last].reduce(0, +) + delta
        let string = textStorage.string as NSString
        var new: [EditedText.Paragraph] = []
        var newLengths: [Int] = []
        var place = start
        while place < end {
            let own = string.paragraphRange(for: NSRange(location: place, length: 0))
            new.append(read(own, textStorage))
            newLengths.append(own.length)
            place = NSMaxRange(own)
        }
        edited.paragraphs.replaceSubrange(first...last, with: new)
        lengths.replaceSubrange(first...last, with: newLengths)
        if !folds.isEmpty {
            let shift = new.count - (last - first + 1)
            // The change may end right before a title.
            let isWhole = afterStart == NSMaxRange(range) - delta && last > first
            folds = Set(folds.compactMap { $0 < first ? $0 : $0 > last || $0 == last && isWhole ? $0 + shift : shift == 0 ? $0 : nil })
                .filter { edited.folded(under: $0) != nil }
        }
        let now = first..<first + new.count
        if let touched {
            // The paragraphs after the change have other numbers now.
            let shift = new.count - (last - first + 1)
            let end = touched.upperBound > last ? touched.upperBound + shift : touched.upperBound
            self.touched = min(touched.lowerBound, now.lowerBound)..<max(end, now.upperBound)
        } else {
            touched = now
        }
        textChanged(range, delta)
    }

    /// Before anything is drawn
    func textChanged(_ range: NSRange, _ delta: Int) {}

    private func read(_ range: NSRange, _ storage: NSTextStorage) -> EditedText.Paragraph {
        let string = storage.string as NSString
        let all = NSRange(location: range.location, length: range.length - 1)
        let kind = storage.attribute(.paragraphKind, at: NSMaxRange(range) - 1, effectiveRange: nil) as? FormattedLayout.ParagraphKind
        var marker: String?
        var runs: [FormattedText.Run] = []
        storage.enumerateAttributes(in: all) { attributes, part, _ in
            let text = string.substring(with: part)
            if attributes[.listMarker] != nil {
                marker = (marker ?? "") + text.replacing("\t", with: "")
                return
            }
            let letters = attributes[.letters] as? FormattedLayout.Letters
            runs.append(FormattedText.Run(text, style: letters?.style ?? .init(), picture: text == "\u{FFFC}" ? letters?.picture : nil))
        }
        let content = (kind?.paragraph.content ?? .body()).withMarker(marker)
        return EditedText.Paragraph(
            FormattedText.Paragraph(like: content, runs: runs),
            origin: kind?.paragraph.origin,
            list: kind?.paragraph.list
        )
    }

    // MARK: Tables

    /// Another line is chosen, or none.
    func chosenLineChanged() {}

    /// The handle of the cell with the cursor was clicked.
    func choose(_ line: EditedText.TableLine?) {
        chosenLine = line
        stateChanged()
    }

    private func deleteChosenLine() { if let chosenLine { perform(chosenLine.isRow ? .deleteRow : .deleteColumn) } }

    private func perform(_ action: TableAction) {
        guard isEditable, !hasMarkedText(), !edited.paragraphs.isEmpty else { return }
        let line = chosenLine
        guard let edit = edited.applying(action, at: textSelection.start, line: line) else {
            if styleState.table?.possible.contains(action) != true { NSSound.beep() }
            return
        }
        let shift = [.rowUp: -1, .moveLeft: -1, .rowDown: 1, .moveRight: 1][action]
        if shift != nil { fadeMove() } else if case .sort = action { fadeMove() }
        perform(edit, name: l10n(TextCommand.table(action).name))
        // What was moved stays chosen, so it can be moved on.
        if let line, let shift { choose(.init(table: line.table, isRow: line.isRow, index: line.index + shift)) }
    }

    /// A style for all cells of the chosen row or column
    private func perform(_ command: TextCommand, on line: EditedText.TableLine) {
        switch command {
        case .moveUp where line.isRow: return perform(.rowUp)
        case .moveDown where line.isRow: return perform(.rowDown)
        case .moveUp, .moveDown: return NSSound.beep()
        default: break
        }
        guard let edit = edited.applying(command, to: line, lists) else { return }
        perform(edit, name: l10n(command.name), scrolls: false)
        choose(line)
    }

    /// Tab goes through the cells and adds a row after the last one.
    /// - Returns: `false` outside of a table
    private func goToCell(isBack: Bool) -> Bool {
        guard !edited.paragraphs.isEmpty else { return false }
        let index = textSelection.end.paragraph
        guard edited.paragraphs[index].content.cell != nil else { return false }
        if let next = edited.cell(after: index, isBack: isBack) {
            select(next)
        } else if !isBack {
            setSelectedRange(NSRange(location: NSMaxRange(selectedRange()), length: 0))
            guard let edit = edited.applying(.rowBelow, at: textSelection.end) else {
                NSSound.beep()
                return true
            }
            perform(edit, name: l10n(TextCommand.table(.rowBelow).name))
            // From the first cell of the new row on
            let row = edited.paragraphs[textSelection.start.paragraph].content.cell
            if let row,
                let first = edited.cells(of: .init(table: row.table, isRow: true, index: row.row)).first(where: {
                    edited.paragraphs[$0.start.paragraph].content.cell?.row == row.row
                })
            {
                select(first)
            }
        }
        return true
    }

    func select(_ selection: TextSelection) {
        let start = location(selection.start)
        setSelectedRange(NSRange(location: start, length: location(selection.end) - start))
        scrollRangeToVisible(selectedRange())
    }

    /// The cursor is in the first or the last line of these paragraphs.
    private func isAtEdge(of paragraphs: Range<Int>, isUp: Bool) -> Bool {
        guard let layoutManager, let textStorage, textStorage.length > 0 else { return false }
        let all = letters(of: paragraphs)
        let cursor = selectedRange().location
        guard cursor >= all.location, cursor < NSMaxRange(all) else { return false }
        func line(_ letter: Int) -> CGFloat {
            layoutManager.lineFragmentRect(
                forGlyphAt: layoutManager.glyphIndexForCharacter(at: min(letter, textStorage.length - 1)),
                effectiveRange: nil
            ).minY
        }
        return line(cursor) == line(isUp ? all.location : NSMaxRange(all) - 1)
    }

    /// ↑ and ↓ go to the cell above or below, and from the first and the last row out of the table. The system would go to the cell beside.
    private func leaveCell(isUp: Bool) -> Bool {
        guard isEditable, selectedRange().length == 0, !hasMarkedText(), !edited.paragraphs.isEmpty else { return false }
        let index = textSelection.start.paragraph
        guard let own = edited.cell(at: index), let table = edited.table(at: index),
            isAtEdge(of: own.start.paragraph..<own.end.paragraph + 1, isUp: isUp)
        else { return false }
        let goal: Int
        if let next = edited.cell(under: index, isAbove: isUp) {
            goal = isUp ? next.end.paragraph : next.start.paragraph
        } else {
            goal = isUp ? table.lowerBound - 1 : table.upperBound
            guard edited.paragraphs.indices.contains(goal) else {
                if let edit = isUp ? edited.paragraphBeforeStart() : edited.paragraphAfterEnd() { perform(edit) }
                return true
            }
        }
        setSelectedRange(NSRange(location: letter(under: selectedRange().location, in: goal, isLast: isUp), length: 0))
        scrollRangeToVisible(selectedRange())
        return true
    }

    /// The letter of the first or the last line of a paragraph that is right under or above this one
    private func letter(under cursor: Int, in paragraph: Int, isLast: Bool) -> Int {
        let content = edited.paragraphs[paragraph].content
        let all = letters(of: paragraph..<paragraph + 1)
        let first = all.location + content.signLength
        let last = first + content.count
        guard let layoutManager, let textContainer, content.count > 0 else { return first }
        let x = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: layoutManager.glyphIndexForCharacter(at: cursor), length: 1),
            in: textContainer
        ).minX
        let line = layoutManager.lineFragmentUsedRect(
            forGlyphAt: layoutManager.glyphIndexForCharacter(at: isLast ? last : first),
            effectiveRange: nil
        )
        var part: CGFloat = 0
        let letter = layoutManager.characterIndex(
            for: NSPoint(x: min(max(x, line.minX + 1), line.maxX), y: line.midY),
            in: textContainer,
            fractionOfDistanceBetweenInsertionPoints: &part
        )
        return min(max(letter + (part > 0.5 ? 1 : 0), first), last)
    }

    // MARK: Pictures

    /// The only selected letter is a picture.
    var selectedPicture: FormattedText.Picture? {
        lengths.isEmpty || !isEditable || selectedRange().length != 1 ? nil : edited.picture(in: textSelection)
    }
    func canEnlarge(_ picture: FormattedText.Picture) -> Bool { false }
    func enlarge(_ picture: FormattedText.Picture) {}

    // MARK: Folding

    /// Only the look changes. The text, its changes and undo stay as they are.
    func toggleFold(_ title: Int) {
        guard let inside = edited.folded(under: title), !hasMarkedText() else { return }
        if folds.remove(title) == nil {
            // The cursor does not stay in what nobody sees.
            if textSelection.end.paragraph > title, textSelection.start.paragraph < inside.upperBound {
                setSelectedRange(NSRange(location: NSMaxRange(letters(of: title..<title + 1)) - 1, length: 0))
            }
            folds.insert(title)
        }
        restyle(title..<inside.upperBound)
        foldChanged()
        announce(l10n(folds.contains(title) ? "Folded" : "Unfolded"))
    }

    func foldChanged() {}

    /// The cursor and a found word are always seen.
    func openFold(at location: Int) {
        guard !folds.isEmpty, !lengths.isEmpty else { return }
        let index = paragraphIndex(at: location)
        if let title = folds.first(where: { edited.folded(under: $0)?.contains(index) == true }) { toggleFold(title) }
    }

    /// Letters of a folded block take no place.
    nonisolated func layoutManager(
        _ manager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes: UnsafePointer<Int>,
        font: NSFont,
        forGlyphRange range: NSRange
    ) -> Int {
        guard let storage = manager.textStorage, range.length > 0 else { return 0 }
        let first = characterIndexes[0]
        let last = characterIndexes[range.length - 1]
        var own = NSRange()
        guard storage.attribute(.folded, at: first, effectiveRange: &own) != nil || !NSLocationInRange(last, own) else { return 0 }
        let string = storage.string as NSString
        let new = (0..<range.length).map { index in
            let letter = characterIndexes[index]
            return storage.attribute(.folded, at: letter, effectiveRange: nil) != nil && string.character(at: letter) != 10
                ? NSLayoutManager.GlyphProperty.null : properties[index]
        }
        manager.setGlyphs(glyphs, properties: new, characterIndexes: characterIndexes, font: font, forGlyphRange: range)
        return range.length
    }

    /// The line of a title goes on with the first letters that are folded away. The distance to the text below stands after the last of them.
    nonisolated func layoutManager(
        _ manager: NSLayoutManager,
        paragraphSpacingAfterGlyphAt glyph: Int,
        withProposedLineFragmentRect rect: NSRect
    ) -> CGFloat {
        guard let storage = manager.textStorage, glyph < manager.numberOfGlyphs else { return 0 }
        let letter = manager.characterIndexForGlyph(at: glyph)
        if letter + 1 < storage.length, storage.attribute(.folded, at: letter + 1, effectiveRange: nil) != nil { return 0 }
        if storage.attribute(.folded, at: letter, effectiveRange: nil) != nil { return FormattedLayout.spaceUnderBox }
        return (storage.attribute(.paragraphStyle, at: letter, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
    }

    // MARK: Telling about changes

    /// The cursor, the styles at it or the steps of undo may be others now.
    func stateChanged() { onState?() }

    override func didChangeText() {
        super.didChangeText()
        defer { stateChanged() }
        if !holder.manager.isUndoing, !holder.manager.isRedoing { report() }
    }

    /// Undo and redo do not always report a change of the text. Their letters may have the look of an old width.
    @objc private func undoOrRedo(_ notification: Notification) {
        layOutTouched()
        report()
        hasJustConverted = false
        stateChanged()
        let isUndo = notification.name == .NSUndoManagerDidUndoChange
        let name = isUndo ? holder.manager.redoActionName : holder.manager.undoActionName
        announce([l10n(isUndo ? "Undo" : "Redo"), name].filter { !$0.isEmpty }.joined(separator: ": "))
    }

    private func report() {
        guard touched != nil else { return }
        touched = nil
        onEdit?(edited)
    }
}

extension FormattedText.Paragraph {
    /// The sign of the list and the tab after it
    var signLength: Int { marker.map { $0.utf16.count + 1 } ?? 0 }
}

extension NSAttributedString.Key {
    static let letters = NSAttributedString.Key("TorbynaLetters")
    static let listMarker = NSAttributedString.Key("TorbynaListMarker")
    /// A letter that is folded away
    static let folded = NSAttributedString.Key("TorbynaFolded")
    static let paragraphKind = NSAttributedString.Key("TorbynaParagraph")
}
