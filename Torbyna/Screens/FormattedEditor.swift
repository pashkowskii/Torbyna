import AppKit
import TorbynaCore

/// Changing a formatted text in the view that shows it. Typing inside of a paragraph is left to the system,
/// everything that touches the paragraphs, the signs of lists or the cells of a table goes through `FormattedEditing`.
class FormattedEditor: CodeTextView, NSTextStorageDelegate {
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
        textStorage?.delegate = self
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(undoOrRedo), name: name, object: holder.manager)
        }
    }

    /// Another text. The steps of undo belong to the old one.
    func load(_ text: EditedText, original: FormattedText) {
        (edited, lists) = (text, NumberedLists(original))
        holder.manager.removeAllActions()
        touched = nil
    }

    /// Puts all letters again, for example for another width. The same letters keep undo and the cursor.
    func layoutAll() {
        guard let formattedLayout, let textStorage else { return }
        let text = formattedLayout.text(0..<edited.paragraphs.count, of: edited.paragraphs)
        if textStorage.length == text.length, textStorage.string == text.string {
            restyle(0..<edited.paragraphs.count)
        } else {
            isLoading = true
            textStorage.setAttributedString(text)
            isLoading = false
            lengths = []
            setSelectedRange(NSRange(location: 0, length: 0))
        }
        lengths = edited.paragraphs.map { $0.content.signLength + $0.content.count + 1 }
    }

    // MARK: Places

    private func start(of paragraph: Int) -> Int { lengths[..<paragraph].reduce(0, +) }

    /// The letters of the paragraphs in the view
    func letters(of paragraphs: Range<Int>) -> NSRange { NSRange(location: start(of: paragraphs.lowerBound), length: lengths[paragraphs].reduce(0, +)) }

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
        let (index, start) = paragraph(at: location), content = edited.paragraphs[index].content
        return TextPlace(index, min(max(location - start - content.signLength, 0), content.count))
    }

    private func location(_ place: TextPlace) -> Int { start(of: place.paragraph) + edited.paragraphs[place.paragraph].content.signLength + place.letter }

    /// The whole change is in the letters of one paragraph.
    private func isInside(_ range: NSRange, _ text: String) -> Bool {
        let (index, start) = paragraph(at: range.location), content = edited.paragraphs[index].content, first = start + content.signLength
        return content.kind != .line && range.location >= first && NSMaxRange(range) <= first + content.count && !text.contains(where: \.isNewline)
    }

    /// The signs of lists cannot be selected in parts, and the cursor does not stand in them.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        guard !lengths.isEmpty, let textStorage, textStorage.length > 0 else { return super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting) }
        let old = selectedRange(), last = textStorage.length - 1
        super.setSelectedRanges(ranges.map { value in
            var start = min(value.rangeValue.location, last), end = min(NSMaxRange(value.rangeValue), last)
            let first = paragraph(at: start), sign = first.start + edited.paragraphs[first.index].content.signLength
            if start == end {
                start = max(start, sign)
                return NSValue(range: NSRange(location: start, length: 0))
            }
            if start > first.start, start < sign { start = old.location <= first.start ? sign : first.start }
            let other = paragraph(at: end), otherSign = other.start + edited.paragraphs[other.index].content.signLength
            if end > other.start, end < otherSign { end = NSMaxRange(old) >= otherSign ? other.start : otherSign }
            return NSValue(range: NSRange(location: min(start, end), length: abs(end - start)))
        }, affinity: affinity, stillSelecting: stillSelecting)
        guard isEditable, !isApplying else { return }
        prepareTyping()
        onSelect?(selectedRange())
    }

    /// From the beginning of an item the cursor goes over its sign.
    private func moveOverSign(_ usual: () -> Void) {
        let place = place(selectedRange().location)
        guard selectedRange().length == 0, place.letter == 0, edited.paragraphs[place.paragraph].content.marker != nil else { return usual() }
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
        guard let formattedLayout, let textStorage, !edited.paragraphs.isEmpty else { return nil }
        let range = selectedRange(), place = place(range.location), content = edited.paragraphs[place.paragraph].content
        let own = textStorage.attributes(at: start(of: place.paragraph) + lengths[place.paragraph] - 1, effectiveRange: nil)
        var attributes = formattedLayout.attributes(edited.style(at: place, to: range.length > 0 ? self.place(NSMaxRange(range)) : nil), in: content)
        for key in FormattedLayout.paragraphKeys { attributes[key] = own[key] }
        return attributes
    }

    /// After an unfinished composition the system puts the next one with the look of the place where the first one was.
    /// - Parameter count: how many letters are typed
    private func keepingLook(_ count: Int, _ change: () -> Void) {
        let wanted = attributesAtCursor
        change()
        guard let textStorage, let wanted else { return }
        let cursor = selectedRange().location, marked = markedRange()
        let new = marked.location != NSNotFound && marked.length > 0 ? marked : NSRange(location: max(cursor - count, 0), length: min(count, cursor))
        keepLook(of: new, wanted)
    }

    private func keepLook(of new: NSRange, _ wanted: [NSAttributedString.Key: Any]) {
        guard let textStorage, new.length > 0, NSMaxRange(new) < textStorage.length else { return }
        let index = paragraphIndex(at: new.location), all = letters(of: index..<index + 1)
        let now = textStorage.attributes(at: new.location, effectiveRange: nil)
        let keys = [NSAttributedString.Key.font, .letters] + FormattedLayout.paragraphKeys
        if keys.contains(where: { now[$0] as? NSObject != wanted[$0] as? NSObject }) {
            textStorage.setAttributes(wanted, range: new)
            edited.paragraphs[index] = read(all, textStorage)
            onEdit?(edited)
        }
        guard let style = wanted[.paragraphStyle] as? NSParagraphStyle, textStorage.attribute(.paragraphStyle, at: all.location, effectiveRange: nil) as? NSParagraphStyle != style || textStorage.attribute(.paragraphStyle, at: NSMaxRange(all) - 1, effectiveRange: nil) as? NSParagraphStyle != style else { return }
        textStorage.addAttribute(.paragraphStyle, value: style, range: all)
    }

    override func unmarkText() {
        let marked = markedRange(), wanted = attributesAtCursor
        super.unmarkText()
        if marked.location != NSNotFound, let wanted { keepLook(of: marked, wanted) }
    }

    /// The preview could not show a larger text with its formatting.
    private func hasRoom(for text: String) -> Bool {
        guard (textStorage?.length ?? 0) + text.utf16.count > FormattedText.mostLetters else { return true }
        guard edited.paragraphs.reduce(0, { $0 + $1.content.count }) + text.utf16.count - selectedRange().length > FormattedText.mostLetters else { return true }
        NSSound.beep()
        return false
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable else { return }
        let text = string as? String ?? (string as? NSAttributedString)?.string ?? ""
        if replacementRange.location == NSNotFound, !hasMarkedText() {
            guard hasRoom(for: text) else { return }
            if !isInside(selectedRange(), text) { return change(selectedRange(), text) }
            prepareTyping()
        }
        keepingLook(text.utf16.count) { super.insertText(text, replacementRange: replacementRange) }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard isEditable else { return }
        if !hasMarkedText(), replacementRange.location == NSNotFound {
            // On a line and over several paragraphs the place has to be made first.
            if !isInside(self.selectedRange(), "") {
                if edited.paragraphs[place(self.selectedRange().location).paragraph].content.kind == .line, self.selectedRange().length == 0 { newLine() } else { change(self.selectedRange(), "") }
            }
            prepareTyping()
        }
        keepingLook(0) { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
    }

    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        // Fonts and colors of the system would be seen here, but not in what is pasted.
        guard strings != nil || isApplying else { return false }
        guard !isApplying, !holder.manager.isUndoing, !holder.manager.isRedoing, !lengths.isEmpty, let strings, let first = ranges.first?.rangeValue, let last = ranges.last?.rangeValue else {
            return super.shouldChangeText(inRanges: ranges, replacementStrings: strings)
        }
        let range = NSUnionRange(first, last), text = strings.first ?? ""
        if ranges.count == 1, isInside(range, text) { return super.shouldChangeText(inRanges: ranges, replacementStrings: strings) }
        guard ranges.count == 1 else { return false }
        if range == selectedRange() {
            change(range, text)
        } else if text.isEmpty {
            // Deleting up to a word or an edge never goes into another paragraph.
            let own = paragraph(at: selectedRange().location), sign = own.start + edited.paragraphs[own.index].content.signLength
            let part = NSIntersectionRange(range, NSRange(location: sign, length: edited.paragraphs[own.index].content.count))
            if part.length > 0 { change(part, "") }
        }
        return false
    }

    override func deleteBackward(_ sender: Any?) { delete(edited.deletingBackward) { super.deleteBackward(sender) } }
    override func deleteWordBackward(_ sender: Any?) { delete(edited.deletingBackward) { super.deleteWordBackward(sender) } }
    override func deleteToBeginningOfLine(_ sender: Any?) { delete(edited.deletingBackward) { super.deleteToBeginningOfLine(sender) } }
    override func deleteToBeginningOfParagraph(_ sender: Any?) { delete(edited.deletingBackward) { super.deleteToBeginningOfParagraph(sender) } }
    override func deleteForward(_ sender: Any?) { delete(edited.deletingForward) { super.deleteForward(sender) } }
    override func deleteWordForward(_ sender: Any?) { delete(edited.deletingForward) { super.deleteWordForward(sender) } }
    override func deleteToEndOfLine(_ sender: Any?) { delete(edited.deletingForward) { super.deleteToEndOfLine(sender) } }
    override func deleteToEndOfParagraph(_ sender: Any?) { delete(edited.deletingForward) { super.deleteToEndOfParagraph(sender) } }

    private func delete(_ result: (TextPlace) -> EditedText.KeyResult, _ usual: () -> Void) {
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
    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) { newLine() }
    override func insertLineBreak(_ sender: Any?) { newLine() }
    override func insertParagraphSeparator(_ sender: Any?) { newLine() }

    private func newLine() {
        guard isEditable, !edited.paragraphs.isEmpty, !hasMarkedText() else { return }
        let range = selectedRange()
        perform(range.length > 0 ? edited.replacing(place(range.location), place(NSMaxRange(range)), with: "\n") : edited.newLine(at: place(range.location)))
    }

    /// A tab is not a part of a formatted text.
    override func insertTab(_ sender: Any?) {}
    override func insertBacktab(_ sender: Any?) {}
    override func insertTabIgnoringFieldEditor(_ sender: Any?) {}

    /// Without the fonts of the system
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event), fonts = [#selector(NSFontManager.orderFrontFontPanel(_:)), #selector(NSText.underline(_:)), #selector(NSResponder.makeBaseWritingDirectionNatural(_:))]
        for item in menu?.items ?? [] where item.submenu?.items.contains(where: { $0.action.map(fonts.contains) == true }) == true { menu?.removeItem(item) }
        return menu
    }

    // MARK: Pasting

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { isEditable ? [.string] : [] }

    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let text = pasteboard.string(forType: .string) else { return false }
        breakUndoCoalescing()
        insertText(text.replacing("\u{FFFC}", with: ""), replacementRange: NSRange(location: NSNotFound, length: 0))
        breakUndoCoalescing()
        return true
    }

    // MARK: Changes of paragraphs

    private func change(_ range: NSRange, _ text: String) {
        guard isEditable, !edited.paragraphs.isEmpty, range.length > 0 || !text.isEmpty else { return }
        perform(edited.replacing(place(range.location), place(NSMaxRange(range)), with: text))
    }

    /// One step of undo
    private func perform(_ edit: ParagraphEdit) {
        guard let formattedLayout, let textStorage, !edit.range.isEmpty || !edit.new.isEmpty else { return }
        var new = edited
        let renumbered = new.apply(edit, lists), changed = edit.range.lowerBound..<edit.range.lowerBound + edit.new.count
        guard edit.new.count <= edit.range.count || new.fits else { return NSSound.beep() }
        let old = letters(of: edit.range), text = formattedLayout.text(changed, of: new.paragraphs)
        keepSecrets(edit, old, text, new)
        var pieces = [(old, text as NSAttributedString)]
        for index in renumbered {
            let before = index < changed.upperBound ? index : index - edit.new.count + edit.range.count, own = start(of: before), sign = NSRange(location: own, length: edited.paragraphs[before].content.signLength)
            pieces.append((sign, NSAttributedString(string: (new.paragraphs[index].content.marker ?? "") + "\t", attributes: textStorage.attributes(at: own, effectiveRange: nil))))
        }
        pieces.sort { $0.0.location < $1.0.location }
        var cursor = new.paragraphs[..<edit.cursor.paragraph].reduce(0) { $0 + $1.content.signLength + $1.content.count + 1 }
        cursor += new.paragraphs[edit.cursor.paragraph].content.signLength + edit.cursor.letter
        replace(pieces, cursor: NSRange(location: cursor, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    /// Everything that was blurred outside of the change stays blurred.
    private func keepSecrets(_ edit: ParagraphEdit, _ old: NSRange, _ text: NSMutableAttributedString, _ new: EditedText) {
        guard !edit.range.isEmpty, !edit.new.isEmpty, let textStorage else { return }
        let was = textStorage.string as NSString, now = text.string as NSString
        var same = 0, sameEnd = 0
        while same < min(old.length, now.length), was.character(at: old.location + same) == now.character(at: same) { same += 1 }
        while sameEnd < min(old.length, now.length) - same, was.character(at: NSMaxRange(old) - 1 - sameEnd) == now.character(at: now.length - 1 - sameEnd) { sameEnd += 1 }
        textStorage.enumerateAttribute(.secret, in: old) { value, range, _ in
            guard value != nil else { return }
            let start = range.location - old.location, end = start + range.length
            if end < same || same == old.length { text.addAttribute(.secret, value: true, range: NSRange(location: start, length: range.length)) }
            if start > old.length - sameEnd { text.addAttribute(.secret, value: true, range: NSRange(location: start + now.length - old.length, length: range.length)) }
        }
    }

    /// - Parameter pieces: from the first to the last one, in the places of the text before the change
    private func replace(_ pieces: [(range: NSRange, text: NSAttributedString)], cursor: NSRange) {
        guard let textStorage else { return }
        breakUndoCoalescing()
        var back: [(NSRange, NSAttributedString)] = [], shift = 0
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
        if let touched { restyle(FormattedLayout.neighbors(of: touched, in: edited.paragraphs)) }
        setSelectedRange(cursor)
        didChangeText()
        breakUndoCoalescing()
    }

    /// Puts the look of these paragraphs again. The letters stay, so undo and the cursor stay too.
    func restyle(_ paragraphs: Range<Int>) {
        guard let formattedLayout, let textStorage, !paragraphs.isEmpty else { return }
        let start = lengths.isEmpty ? 0 : start(of: paragraphs.lowerBound), text = formattedLayout.text(paragraphs, of: edited.paragraphs), all = NSRange(location: start, length: text.length)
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

    nonisolated func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
        MainActor.assumeIsolated { if mask.contains(.editedCharacters), !isLoading { readBack(range, delta) } }
    }

    /// Only the changed paragraphs are read, so a long text does not make typing slower.
    private func readBack(_ range: NSRange, _ delta: Int) {
        guard let textStorage, !lengths.isEmpty else { return }
        let (first, start) = paragraph(at: range.location), last = max(paragraph(at: NSMaxRange(range) - delta).index, first)
        let end = start + lengths[first...last].reduce(0, +) + delta, string = textStorage.string as NSString
        var new: [EditedText.Paragraph] = [], newLengths: [Int] = [], place = start
        while place < end {
            let own = string.paragraphRange(for: NSRange(location: place, length: 0))
            new.append(read(own, textStorage))
            newLengths.append(own.length)
            place = NSMaxRange(own)
        }
        edited.paragraphs.replaceSubrange(first...last, with: new)
        lengths.replaceSubrange(first...last, with: newLengths)
        let now = first..<first + new.count
        if let touched {
            // The paragraphs after the change have other numbers now.
            let shift = new.count - (last - first + 1), end = touched.upperBound > last ? touched.upperBound + shift : touched.upperBound
            self.touched = min(touched.lowerBound, now.lowerBound)..<max(end, now.upperBound)
        } else {
            touched = now
        }
        textChanged(range, delta)
    }

    /// Before anything is drawn
    func textChanged(_ range: NSRange, _ delta: Int) {}

    private func read(_ range: NSRange, _ storage: NSTextStorage) -> EditedText.Paragraph {
        let string = storage.string as NSString, all = NSRange(location: range.location, length: range.length - 1)
        let kind = storage.attribute(.paragraphKind, at: NSMaxRange(range) - 1, effectiveRange: nil) as? FormattedLayout.ParagraphKind
        var marker: String?, runs: [FormattedText.Run] = []
        storage.enumerateAttributes(in: all) { attributes, part, _ in
            let text = string.substring(with: part)
            if attributes[.listMarker] != nil { return marker = (marker ?? "") + text.replacing("\t", with: "") }
            let letters = attributes[.letters] as? FormattedLayout.Letters
            runs.append(FormattedText.Run(text, style: letters?.style ?? .init(), picture: text == "\u{FFFC}" ? letters?.picture : nil))
        }
        let content = (kind?.paragraph.content ?? .body()).withMarker(marker)
        return EditedText.Paragraph(FormattedText.Paragraph(like: content, runs: runs), origin: kind?.paragraph.origin)
    }

    // MARK: Telling about changes

    override func didChangeText() {
        super.didChangeText()
        if !holder.manager.isUndoing, !holder.manager.isRedoing { report() }
    }

    /// Undo and redo do not always report a change of the text. Their letters may have the look of an old width.
    @objc private func undoOrRedo(_ notification: Notification) {
        if let touched { restyle(FormattedLayout.neighbors(of: touched, in: edited.paragraphs)) }
        report()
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
    static let paragraphKind = NSAttributedString.Key("TorbynaParagraph")
}
