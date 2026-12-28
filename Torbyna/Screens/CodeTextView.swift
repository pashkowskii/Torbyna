import AppKit
import TorbynaCore

/// A part of a joined text and its first letter.
struct TextPart: Equatable {
    let number: Int, start: Int
}

/// A text view for code. The lines at the levels of indentation are only drawn. Brackets, quotes, new lines and Tab follow `CodeEditing`.
class CodeTextView: NSTextView {
    /// The panel wants the keyboard to be here. A click brings it here too and tells the panel.
    var wantsFocus = false { didSet { if wantsFocus != oldValue { scheduleFocus() } } }
    var onFocus: () -> Void = {}
    var isCovered = false
    override var acceptsFirstResponder: Bool { !isCovered && super.acceptsFirstResponder }
    /// `nil` for plain text.
    var guides: IndentGuides? { didSet { needsDisplay = true } }
    var style = CodeStyle(.code(nil))
    /// The numbers of these parts stand on the left with a thin line next to them.
    var parts: [TextPart] = [] {
        didSet {
            guard parts != oldValue else { return }
            textContainerInset.width = leastInset
            invalidateTextContainerOrigin()
            needsDisplay = true
        }
    }
    static let margin: CGFloat = 9
    private var leastInset: CGFloat { Self.margin + partsWidth / 2 }
    private var partsWidth: CGFloat { parts.isEmpty ? 0 : (parts.last?.number ?? 0) > 99 ? 38 : 30 }
    /// All the room is on the left. The usual way lays out every line again after each new one and never finishes in a huge text.
    override var textContainerOrigin: NSPoint {
        var left = parts.isEmpty ? textContainerInset.width : Self.margin + partsWidth
        // The column stands in the middle of the block, also when a scroller takes a part of the room.
        if parts.isEmpty, !isHorizontallyResizable, let scroll = enclosingScrollView, let textContainer {
            left = max(left, ((scroll.frame.width - textContainer.size.width) / 2).rounded(.down))
        }
        return NSPoint(x: left, y: textContainerInset.height)
    }

    func prepare(in scroll: NSScrollView, topMargin: CGFloat) {
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        textContainer?.replaceLayoutManager(BlurLayoutManager())
        isRichText = false
        // Nothing may change the text except the user.
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        smartInsertDeleteEnabled = false
        inlinePredictionType = .no
        writingToolsBehavior = .none
        drawsBackground = false
        self.topMargin = topMargin
        textContainerInset = NSSize(width: leastInset, height: topMargin)
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(roomChanged),
            name: NSView.frameDidChangeNotification,
            object: scroll.contentView
        )
    }

    private var roomHeight: CGFloat = 0, roomWidth: CGFloat = 0

    /// The line of the state comes with the first typed letter and takes the lowest line of the text. The cursor must not get under it.
    @objc private func roomChanged() {
        guard let room = enclosingScrollView?.contentView else { return }
        if room.bounds.width != roomWidth {
            roomWidth = room.bounds.width
            needsLayout = true
        }
        let old = roomHeight
        let top = room.bounds.minY
        roomHeight = room.bounds.height
        if roomHeight != old { roomHeightChanged(to: roomHeight) }
        guard roomHeight < old, isEditable, window?.firstResponder === self, let layoutManager, layoutManager.numberOfGlyphs > 0 else {
            return
        }
        let place = selectedRange().location
        let glyph = layoutManager.glyphIndexForCharacter(at: place)
        let isAfterLastBreak = place == (string as NSString).length && layoutManager.extraLineFragmentRect.height > 0
        let line =
            (isAfterLastBreak
            ? layoutManager.extraLineFragmentRect
            : layoutManager.lineFragmentRect(forGlyphAt: min(glyph, layoutManager.numberOfGlyphs - 1), effectiveRange: nil))
            .offsetBy(dx: 0, dy: textContainerOrigin.y)
        // A cursor that was scrolled away stays away.
        guard line.minY < top + old, line.maxY > top + roomHeight else { return }
        room.scroll(to: NSPoint(x: room.bounds.minX, y: line.maxY - roomHeight))
        enclosingScrollView?.reflectScrolledClipView(room)
    }

    /// The system stretches a plain text by itself.
    func roomHeightChanged(to height: CGFloat) {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wantsFocus { scheduleFocus() }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, !wantsFocus { DispatchQueue.main.async { [weak self] in self?.onFocus() } }
        return accepted
    }

    /// Never changes focus in the middle of a SwiftUI update.
    private func scheduleFocus() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window else { return }
            if wantsFocus, window.firstResponder !== self {
                window.makeFirstResponder(self)
            } else if !wantsFocus, window.firstResponder === self {
                window.makeFirstResponder(nil)
            }
        }
    }

    /// The calendar and the type picker lie over the text, and the pointer over them is not a text cursor.
    override func mouseMoved(with event: NSEvent) { if isUncovered(event) { super.mouseMoved(with: event) } else { NSCursor.arrow.set() } }
    override func cursorUpdate(with event: NSEvent) {
        if isUncovered(event) { super.cursorUpdate(with: event) } else { NSCursor.arrow.set() }
    }

    private func isUncovered(_ event: NSEvent) -> Bool {
        guard let content = window?.contentView, let container = content.superview else { return true }
        guard let view = content.hitTest(container.convert(event.locationInWindow, from: nil)), !(view is OverText) else { return false }
        return view.isDescendant(of: enclosingScrollView ?? self)
    }

    // MARK: The whole panel

    /// Longer lines are hard to read, so in a wider view the text stands in the middle. Code has no such limit.
    static let columnWidth: CGFloat = 620
    static let wholePanelTop: CGFloat = 22
    private var topMargin: CGFloat = 0
    var isOnWholePanel = false {
        didSet {
            guard isOnWholePanel != oldValue else { return }
            keepPlace()
            needsColumn = true
            needsLayout = true
        }
    }
    /// The room changed. The text may be shown for the first time then, and there is no place to keep yet.
    private var needsColumn = false
    /// The view changes its size by itself.
    var isFitting = false
    /// What was in sight before the width changed
    private var keptPlace: (place: ReadingPlace?, isAtTop: Bool)?
    var leastMargins: CGFloat { 2 * (leastInset + (textContainer?.lineFragmentPadding ?? 0)) }

    /// - Parameter textWidth: a table may be wider than the column.
    func setMargins(for room: CGFloat, textWidth: CGFloat? = nil) {
        let width = ((room - (textWidth ?? Self.columnWidth)) / 2).rounded(.down) - (textContainer?.lineFragmentPadding ?? 0)
        let new = NSSize(width: max(width, leastInset), height: isOnWholePanel ? Self.wholePanelTop : topMargin)
        guard textContainerInset != new else { return }
        textContainerInset = new
        invalidateTextContainerOrigin()
    }

    /// Lines of a plain text break by themselves, only the margins follow the room. A formatted text does it in its own way.
    func fitColumn() {
        guard !isHorizontallyResizable, let scroll = enclosingScrollView, scroll.contentSize.width > 0, needsColumn else { return }
        needsColumn = false
        isFitting = true
        setMargins(for: scroll.contentSize.width)
        textContainer?.size = NSSize(width: frame.width - 2 * textContainerInset.width, height: .greatestFiniteMagnitude)
        isFitting = false
        restoreKeptPlace()
        forgetKeptPlace()
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize.width != frame.width, !isFitting, !isHorizontallyResizable {
            keepPlace()
            needsColumn = true
            needsLayout = true
        }
        super.setFrameSize(newSize)
    }

    func keepPlace() {
        guard keptPlace == nil, let scroll = enclosingScrollView, scroll.contentSize.width > 0, frame.width > 0 else { return }
        keptPlace = (
            isEditable ? readingPlace(of: selectedRange().location) ?? readingPlace() : readingPlace(), scroll.contentView.bounds.minY <= 1
        )
    }

    func forgetKeptPlace() { keptPlace = nil }

    /// The line with the cursor stays where the eyes are. The beginning stays the beginning if the cursor is in sight there.
    func restoreKeptPlace() {
        guard let keptPlace, let scroll = enclosingScrollView else { return }
        if keptPlace.isAtTop {
            guard let place = keptPlace.place, let line = line(at: place.letter),
                line.maxY + textContainerOrigin.y > scroll.contentSize.height
            else {
                scroll.contentView.scroll(to: .zero)
                return scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        if let place = keptPlace.place { restore(place) }
    }

    /// The line with this letter
    private func line(at letter: Int) -> NSRect? {
        guard let layoutManager, let textStorage, layoutManager.numberOfGlyphs > 0 else { return nil }
        if letter >= textStorage.length {
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: textStorage.length - 1, length: 1))
            if layoutManager.extraLineFragmentRect.height > 0 { return layoutManager.extraLineFragmentRect }
        }
        return layoutManager.lineFragmentRect(
            forGlyphAt: layoutManager.glyphIndexForCharacter(at: min(letter, textStorage.length - 1)),
            effectiveRange: nil
        )
    }

    /// The first line in sight. `nil` at the beginning of the text
    func readingPlace() -> ReadingPlace? {
        guard let scroll = enclosingScrollView, let layoutManager, let textContainer,
            scroll.contentView.bounds.minY > textContainerInset.height, layoutManager.numberOfGlyphs > 0
        else { return nil }
        let top = scroll.contentView.bounds.minY - textContainerOrigin.y
        let glyph = layoutManager.glyphIndex(for: NSPoint(x: 0, y: top), in: textContainer)
        return ReadingPlace(
            letter: layoutManager.characterIndexForGlyph(at: glyph),
            distance: layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY - top
        )
    }

    /// - Returns: `nil` if this letter is out of sight
    func readingPlace(of letter: Int) -> ReadingPlace? {
        guard let scroll = enclosingScrollView, let line = line(at: letter) else { return nil }
        let top = scroll.contentView.bounds.minY - textContainerOrigin.y
        return line.maxY > top && line.minY < top + scroll.contentSize.height
            ? ReadingPlace(letter: letter, distance: line.minY - top) : nil
    }

    func restore(_ place: ReadingPlace) {
        guard let scroll = enclosingScrollView, let layoutManager, let textContainer, let textStorage, place.letter <= textStorage.length
        else { return }
        // One more screen under this line, otherwise there is no room to scroll.
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(place.letter + 5_000, textStorage.length)))
        guard let line = line(at: place.letter) else { return }
        // The view may not know its new height yet.
        let height = layoutManager.usedRect(for: textContainer).maxY + 2 * textContainerInset.height
        if height > frame.height {
            isFitting = true
            setFrameSize(NSSize(width: frame.width, height: height))
            isFitting = false
        }
        let wanted = NSRect(
            origin: NSPoint(x: scroll.contentView.bounds.minX, y: line.minY + textContainerOrigin.y - place.distance),
            size: scroll.contentView.bounds.size
        )
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(wanted).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private var lastReturn: TextReturn?
    private var isComingBack = false

    /// A new view of a text that the user left for a while. Every return is used once.
    func comeBack(to place: TextReturn?) {
        guard let place, place != lastReturn else { return }
        (lastReturn, isComingBack) = (place, true)
        needsLayout = true
    }

    private func comeBack() {
        guard isComingBack, let lastReturn, let scroll = enclosingScrollView, scroll.contentSize.width > 0, scroll.contentSize.height > 0
        else { return }
        isComingBack = false
        let length = (string as NSString).length
        let start = min(lastReturn.selection.location, length)
        setSelectedRange(NSRange(location: start, length: min(NSMaxRange(lastReturn.selection), length) - start))
        if let place = lastReturn.place { restore(place) }
    }

    // MARK: Copying and pasting

    /// The one that the app watches. The tests and the runs for checks have their own, so there is no default.
    var pasteboard: NSPasteboard!
    /// The text came from a password manager, so its parts stay marked as confidential too.
    var isConcealed = false
    /// May take what is pasted, if the text can become a formatted one.
    var onPaste: ((NSPasteboard) -> Bool)?

    override func copy(_ sender: Any?) {
        guard selectedRanges.contains(where: { $0.rangeValue.length > 0 }), writeSelection(to: pasteboard, types: writablePasteboardTypes)
        else { return }
        if isConcealed { PasteboardWriter.markAsConcealed(pasteboard) }
    }

    override func cut(_ sender: Any?) {
        guard isEditable, !hasMarkedText(), selectedRange().length > 0 else { return }
        copy(sender)
        breakUndoCoalescing()
        delete(sender)
        breakUndoCoalescing()
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        if onPaste?(pasteboard) != true { pasteAsPlainText(sender) }
    }

    override func pasteAsPlainText(_ sender: Any?) {
        guard isEditable, let type = pasteboard.availableType(from: readablePasteboardTypes) else { return }
        _ = readSelection(from: pasteboard, type: type)
    }

    // MARK: Brackets, quotes and new lines

    /// Marks a closing bracket or quote that was added without the user. The mark moves with the letter and disappears with it.
    private static let added = NSAttributedString.Key("TorbynaAddedBracket")

    private func isAdded(_ place: Int) -> Bool { textStorage?.attribute(Self.added, at: place, effectiveRange: nil) != nil }

    /// Plain text, several cursors and unfinished input method composition keep the usual behavior.
    private var editsCode: Bool { isEditable && guides != nil && selectedRanges.count == 1 && !hasMarkedText() }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        // A real key press does not name the place, a replacement from the input method does.
        if editsCode, replacementRange.location == NSNotFound, let typed = string as? String,
            let edit = CodeEditing.typing(typed, in: self.string as NSString, selection: selectedRange(), style: style, isAdded: isAdded)
        {
            return apply(edit)
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func deleteBackward(_ sender: Any?) {
        if editsCode, let edit = CodeEditing.deleting(in: string as NSString, selection: selectedRange(), isAdded: isAdded) {
            return apply(edit)
        }
        super.deleteBackward(sender)
    }

    override func insertNewline(_ sender: Any?) {
        if !insertCodeLine() { super.insertNewline(sender) }
    }

    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        if !insertCodeLine() { super.insertNewlineIgnoringFieldEditor(sender) }
    }

    private func insertCodeLine() -> Bool {
        guard editsCode, let guides else { return false }
        apply(CodeEditing.newLine(in: string as NSString, selection: selectedRange(), guides: guides, style: style))
        return true
    }

    override func insertTab(_ sender: Any?) {
        guard editsCode, let guides else { return super.insertTab(sender) }
        if shiftLines(deeper: true) { return }
        apply(CodeEditing.tab(in: string as NSString, selection: selectedRange(), guides: guides, style: style))
    }

    override func insertBacktab(_ sender: Any?) {
        if !shiftLines(deeper: false) { super.insertBacktab(sender) }
    }

    /// The text after the last shift and the level that was used for it
    private var lastShift: (text: String, guides: IndentGuides)?

    /// Only the beginnings of the lines change, so what is blurred in them stays so.
    private func shiftLines(deeper: Bool) -> Bool {
        guard editsCode, var guides else { return false }
        // In a short text the moved lines themselves would look like a larger level, and ⇧Tab would not take back what Tab did.
        if let lastShift, lastShift.text == string { guides = lastShift.guides }
        guard
            let shift = CodeEditing.shift(deeper: deeper, in: string as NSString, selection: selectedRange(), guides: guides, style: style)
        else { return false }
        if !shift.places.isEmpty, change(shift.places, to: shift.text, selecting: shift.selection) {
            lastShift = (string, guides)
        }
        return true
    }

    /// One change is one step of undo.
    private func apply(_ edit: CodeEdit) {
        if edit.range.length > 0 || !edit.text.isEmpty {
            breakUndoCoalescing()
            guard let textStorage, shouldChangeText(in: edit.range, replacementString: edit.text) else { return }
            var attributes = typingAttributes
            attributes[Self.added] = nil
            textStorage.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.text, attributes: attributes))
            if let closer = edit.closer { textStorage.addAttribute(Self.added, value: true, range: NSRange(location: closer, length: 1)) }
            didChangeText()
            breakUndoCoalescing()
        }
        setSelectedRange(edit.selection)
        scrollRangeToVisible(edit.selection)
    }

    // MARK: Secrets

    /// What is blurred now.
    var hiddenRanges: [NSRange] {
        var ranges: [NSRange] = []
        textStorage?.enumerateAttribute(.secret, in: NSRange(location: 0, length: textStorage?.length ?? 0)) { value, range, _ in
            if value != nil { ranges.append(range) }
        }
        return ranges
    }

    /// Blurs these parts and shows everything else.
    func hide(_ ranges: [NSRange]) {
        guard let textStorage else { return }
        textStorage.beginEditing()
        textStorage.removeAttribute(.secret, range: NSRange(location: 0, length: textStorage.length))
        for range in ranges { textStorage.addAttribute(.secret, value: true, range: range) }
        textStorage.endEditing()
        typingAttributes[.secret] = nil
        needsDisplay = true
    }

    /// Editing a hidden value shows it: nobody can edit what they do not see.
    override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
        guard super.shouldChangeText(in: range, replacementString: replacementString) else { return false }
        if let textStorage {
            let all = NSRange(location: 0, length: textStorage.length)
            // The letters next to the change belong to the same value.
            let near = NSIntersectionRange(
                NSRange(location: max(range.location - 1, 0), length: range.length + (range.location > 0 ? 2 : 1)),
                all
            )
            var hidden: [NSRange] = []
            textStorage.enumerateAttribute(.secret, in: near) { value, part, _ in
                var whole = part
                if value != nil, textStorage.attribute(.secret, at: part.location, longestEffectiveRange: &whole, in: all) != nil {
                    hidden.append(whole)
                }
            }
            for part in hidden { textStorage.removeAttribute(.secret, range: part) }
        }
        typingAttributes[.secret] = nil
        return true
    }

    /// VoiceOver and other apps that read the screen get dots instead of the hidden parts.
    private func masked(_ text: String, from start: Int) -> String {
        guard let textStorage else { return text }
        let result = NSMutableString(string: text)
        let range = NSIntersectionRange(NSRange(location: start, length: result.length), NSRange(location: 0, length: textStorage.length))
        textStorage.enumerateAttribute(.secret, in: range) { value, part, _ in
            guard value != nil else { return }
            result.replaceCharacters(
                in: NSRange(location: part.location - start, length: part.length),
                with: String(repeating: "•", count: part.length)
            )
        }
        return result as String
    }

    override func accessibilityValue() -> String? { masked(string, from: 0) }
    override func accessibilityString(for range: NSRange) -> String? {
        super.accessibilityString(for: range).map { masked($0, from: range.location) }
    }
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        accessibilityString(for: range).map { NSAttributedString(string: $0) }
    }
    override func accessibilitySelectedText() -> String? { accessibilityString(for: selectedRange()) }
    override func accessibilityRTF(for range: NSRange) -> Data? { nil }

    // MARK: Found words

    /// The places of found words in order. They are only drawn, like the lines.
    private(set) var marks: [NSRange] = []
    /// The place to scroll to as soon as the view has a size.
    private(set) var wantedPlace: NSRange?

    /// - Parameter showsFirst: scroll to the first word. The cursor stays where it was.
    func mark(_ ranges: [NSRange], showsFirst: Bool) {
        // They come back when the search in the text is closed.
        if waitingMarks != nil { waitingMarks = ranges } else { putMarks(ranges) }
        wantedPlace = showsFirst ? ranges.first : nil
        if wantedPlace != nil { needsLayout = true }
    }

    private func putMarks(_ ranges: [NSRange]) {
        if ranges != marks, let layoutManager, let textStorage {
            // The colors of code are hard to read on a mark.
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: textStorage.length))
            let color = NSColor(named: "text") ?? .labelColor
            for range in ranges.prefix(Self.coloredMarks) {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range)
            }
            marks = ranges
            needsDisplay = true
        }
    }

    // MARK: Find and replace

    /// Something in the letters has changed.
    var onTextChange: () -> Void = {}
    /// The cursor went somewhere else.
    var onCursorChange: () -> Void = {}
    /// "Find and Replace" in the menu of a text that has no menu of its own
    var findLine: FindLine?
    struct FindLine {
        let title: String
        weak var model: PanelModel?

        @MainActor func open() { Task { [weak model] in await model?.perform(.openFind) } }
    }
    /// The found words of the history while "Find and Replace" marks its own ones
    private var waitingMarks: [NSRange]?
    private var currentMark: NSRange?

    /// - Parameter places: `nil` if nothing is looked for
    func find(_ places: [NSRange]?, current: NSRange?) {
        if currentMark != current { (currentMark, needsDisplay) = (current, true) }
        fitSelectionColor()
        if let places {
            if waitingMarks == nil { waitingMarks = marks }
            putMarks(places)
        } else if let old = waitingMarks {
            waitingMarks = nil
            putMarks(old)
        }
    }

    /// Where these letters stand, without the blurred passwords
    func places(of query: String) -> [NSRange] { TextFinding.ranges(of: query, in: string, hidden: hiddenRanges) }

    /// Selects a found place. The text moves only if it is out of sight.
    func showFound(_ place: NSRange) {
        setSelectedRange(place)
        guard let layoutManager, let textContainer else { return }
        let area = layoutManager.boundingRect(
            forGlyphRange: layoutManager.glyphRange(forCharacterRange: place, actualCharacterRange: nil),
            in: textContainer
        ).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        guard !visibleRect.insetBy(dx: 0, dy: 4).contains(area) else { return }
        wantedPlace = place
        needsLayout = true
    }

    /// Other letters in all these places at once
    /// - Returns: `false` if the text cannot be changed so
    func replace(_ places: [NSRange], with text: String) -> Bool { change(places, to: text) }

    /// - Parameter selection: what is selected then. Undo brings back what was selected before.
    private func change(_ places: [NSRange], to text: String, selecting selection: NSRange? = nil) -> Bool {
        // Whatever was typed before is another step.
        let steps = undoManager
        breakUndoCoalescing()
        while let steps, steps.groupingLevel > 0 { steps.endUndoGrouping() }
        steps?.groupsByEvent = false
        steps?.beginUndoGrouping()
        defer {
            steps?.endUndoGrouping()
            steps?.groupsByEvent = true
        }
        guard isEditable, !hasMarkedText(), let textStorage else { return false }
        let old = selectedRange()
        if let selection { keepSelection(undo: old, redo: selection) }
        guard shouldChangeText(inRanges: places.map { NSValue(range: $0) }, replacementStrings: places.map { _ in text }) else {
            return false
        }
        textStorage.beginEditing()
        for place in places.reversed() { textStorage.replaceCharacters(in: place, with: text) }
        textStorage.endEditing()
        didChangeText()
        if let selection {
            keepSelection(undo: old, redo: selection)
            setSelectedRange(selection)
        }
        breakUndoCoalescing()
        return true
    }

    /// The text view selects only what it changed. Undo and redo go in opposite orders, so this stands on both sides of a change.
    private func keepSelection(undo: NSRange, redo: NSRange) {
        undoManager?.registerUndo(withTarget: self) { view in
            MainActor.assumeIsolated {
                view.keepSelection(undo: redo, redo: undo)
                if NSMaxRange(undo) <= (view.string as NSString).length { view.setSelectedRange(undo) }
            }
        }
    }

    override func didChangeText() {
        super.didChangeText()
        onTextChange()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        fitSelectionColor()
        onCursorChange()
    }

    /// The found word has its own mark. A selection would be as high as the line, so also as high as a picture beside the word.
    var hidesSelection: Bool { currentMark != nil && currentMark == selectedRange() }
    private lazy var usualSelection = selectedTextAttributes
    private func fitSelectionColor() {
        let isHidden = hidesSelection
        guard isHidden != isSelectionHidden else { return }
        isSelectionHidden = isHidden
        (layoutManager as? BlurLayoutManager)?.hidesSelection = isHidden
        let usual = usualSelection
        selectedTextAttributes = isHidden ? usual.merging([.backgroundColor: NSColor.clear]) { $1 } : usual
    }
    private var isSelectionHidden = false

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        guard let findLine else { return menu }
        let item = NSMenuItem(title: findLine.title, action: #selector(openFind), keyEquivalent: "f")
        (item.keyEquivalentModifierMask, item.target) = ([.command, .option], self)
        menu.addItem(.separator())
        menu.addItem(item)
        return menu
    }

    @objc private func openFind() { findLine?.open() }

    func announce(_ text: String) {
        guard window != nil else { return }
        NSAccessibility.post(
            element: self,
            notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
        )
    }

    /// The words after a change stay marked, the changed ones are looked for again a moment later.
    func moveMarks(from start: Int, to end: Int, by delta: Int) {
        func moved(_ marks: [NSRange]) -> [NSRange] {
            marks.compactMap { mark in
                if NSMaxRange(mark) <= start { return mark }
                return mark.location >= end ? NSRange(location: mark.location + delta, length: mark.length) : nil
            }
        }
        waitingMarks = waitingMarks.map(moved)
        currentMark = currentMark.flatMap { moved([$0]).first }
        guard !marks.isEmpty else { return }
        marks = moved(marks)
        needsDisplay = true
    }

    /// A short query in a long text may be found in a hundred thousand places.
    private static let coloredMarks = 5_000

    override func layout() {
        fitColumn()
        super.layout()
        comeBack()
        guard let place = wantedPlace, let scroll = enclosingScrollView, scroll.contentSize.width > 0, scroll.contentSize.height > 0 else {
            return
        }
        wantedPlace = nil
        show(place, in: scroll)
    }

    /// A word that is visible at the beginning of the text does not move it.
    private func show(_ place: NSRange, in scroll: NSScrollView) {
        guard let layoutManager, let textContainer, let textStorage else { return }
        // A long text gets its layout piece by piece. One more screen is needed to put the word higher than the bottom edge.
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(NSMaxRange(place) + 5_000, textStorage.length)))
        let used = layoutManager.usedRect(for: textContainer)
        let inset = textContainerInset
        setFrameSize(
            NSSize(
                width: isHorizontallyResizable ? max(frame.width, used.maxX + 2 * inset.width) : frame.width,
                height: max(frame.height, used.maxY + 2 * inset.height)
            )
        )
        var area = layoutManager.boundingRect(
            forGlyphRange: layoutManager.glyphRange(forCharacterRange: place, actualCharacterRange: nil),
            in: textContainer
        )
        area = area.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        let size = scroll.contentSize
        let margin: CGFloat = 14
        func start(_ from: CGFloat, _ to: CGFloat, _ visible: CGFloat, _ whole: CGFloat) -> CGFloat {
            to + margin <= visible ? 0 : max(0, min(from - visible / 3, max(whole, to + margin) - visible))
        }
        let point = NSPoint(
            x: start(area.minX, area.maxX, size.width, frame.width),
            y: start(area.minY, area.maxY, size.height, frame.height)
        )
        scroll.contentView.scroll(to: point)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// The backgrounds of the marks in this area.
    func markRects(in area: NSRect) -> [NSRect] { markPlaces(in: area).map(\.rect) }

    private func markPlaces(in area: NSRect) -> [(rect: NSRect, letter: Int)] {
        guard !marks.isEmpty, let layoutManager, let textContainer, let usualFont = typingAttributes[.font] as? NSFont else { return [] }
        let origin = textContainerOrigin
        let area = area.offsetBy(dx: -origin.x, dy: -origin.y)
        var rects: [(rect: NSRect, letter: Int)] = []
        layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(forBoundingRect: area, in: textContainer)) {
            line,
            used,
            _,
            glyphs,
            _ in
            // A line of code may be very long, so only its visible part is looked through.
            let first = max(glyphs.location, layoutManager.glyphIndex(for: NSPoint(x: area.minX, y: line.midY), in: textContainer))
            let last = min(NSMaxRange(glyphs) - 1, layoutManager.glyphIndex(for: NSPoint(x: area.maxX, y: line.midY), in: textContainer))
            guard first <= last else { return }
            let visible = layoutManager.characterRange(
                forGlyphRange: NSRange(location: first, length: last - first + 1),
                actualGlyphRange: nil
            )
            for mark in self.marks[self.firstMark(endingAfter: visible.location)...] {
                guard mark.location < NSMaxRange(visible) else { break }
                let part = NSIntersectionRange(layoutManager.glyphRange(forCharacterRange: mark, actualCharacterRange: nil), glyphs)
                guard part.length > 0 else { continue }
                // Formatted text has letters of several sizes in a line.
                let font =
                    self.textStorage?.attribute(.font, at: layoutManager.characterIndexForGlyph(at: part.location), effectiveRange: nil)
                    as? NSFont ?? usualFont
                let baseline = line.minY + layoutManager.location(forGlyphAt: part.location).y
                // `boundingRect` is too wide in a line that also has right-to-left text.
                let nothing = NSRange(location: NSNotFound, length: 0)
                layoutManager.enumerateEnclosingRects(forGlyphRange: part, withinSelectedGlyphRange: nothing, in: textContainer) {
                    bounds,
                    _ in
                    // The bounds of a line break reach to the edge of the container.
                    let width = min(bounds.maxX, used.maxX) - bounds.minX
                    guard width > 0 else { return }
                    rects.append(
                        (
                            NSRect(
                                x: origin.x + bounds.minX - 0.5,
                                y: origin.y + baseline - font.ascender - 1,
                                width: width + 1,
                                height: font.ascender - font.descender + 2
                            ), mark.location
                        )
                    )
                }
            }
        }
        return rects
    }

    private func firstMark(endingAfter place: Int) -> Int {
        var low = 0
        var high = marks.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(marks[middle]) <= place { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // MARK: Guides

    override func draw(_ dirtyRect: NSRect) {
        (NSColor(named: "indentGuide") ?? .separatorColor).setFill()
        for rect in guideRects(in: dirtyRect) { rect.fill() }
        drawBack(in: dirtyRect)
        drawParts(in: dirtyRect)
        (NSColor(named: "mark") ?? .findHighlightColor).setFill()
        for (rect, letter) in markPlaces(in: dirtyRect) {
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            // On a highlight the two yellows look alike.
            guard textStorage?.attribute(.textMark, at: letter, effectiveRange: nil) != nil else { continue }
            (NSColor(named: "onWarning") ?? .labelColor).setStroke()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5).stroke()
        }
        super.draw(dirtyRect)
        drawFront(in: dirtyRect)
        guard let currentMark else { return }
        (NSColor(named: "accent") ?? .controlAccentColor).setStroke()
        for (rect, letter) in markPlaces(in: dirtyRect) where letter == currentMark.location {
            let outline = NSBezierPath(roundedRect: rect.insetBy(dx: -0.25, dy: -0.25), xRadius: 3, yRadius: 3)
            outline.lineWidth = 1.5
            outline.stroke()
        }
    }

    private func drawParts(in area: NSRect) {
        guard !parts.isEmpty, let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return }
        let origin = textContainerOrigin
        let last = layoutManager.lineFragmentRect(forGlyphAt: max(layoutManager.numberOfGlyphs - 1, 0), effectiveRange: nil)
        (NSColor(named: "selection") ?? .separatorColor).setFill()
        NSBezierPath(roundedRect: NSRect(x: Self.margin + partsWidth - 5, y: origin.y, width: 2, height: last.maxY), xRadius: 1, yRadius: 1)
            .fill()
        let rows = NSRect(x: 0, y: area.minY - origin.y, width: textContainer.size.width, height: area.height)
        let visible = layoutManager.characterRange(
            forGlyphRange: layoutManager.glyphRange(forBoundingRect: rows, in: textContainer),
            actualGlyphRange: nil
        )
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        for part in parts where part.start < textStorage.length && visible.contains(part.start) {
            let glyph = layoutManager.glyphIndexForCharacter(at: part.start)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let text = NSAttributedString(
                string: String(part.number),
                attributes: [.font: font, .foregroundColor: NSColor(named: "accent") ?? .controlAccentColor]
            )
            let baseline = origin.y + line.minY + layoutManager.location(forGlyphAt: glyph).y
            text.draw(at: NSPoint(x: Self.margin + partsWidth - 11 - text.size().width, y: baseline - font.ascender))
        }
    }

    /// What lies under the letters and the marks. Plain text has nothing there.
    func drawBack(in _: NSRect) {}
    /// What lies over the letters and the backgrounds of cells
    func drawFront(in _: NSRect) {}

    /// Code does not wrap, so a line on the screen is a line of the text.
    func guideRects(in area: NSRect) -> [NSRect] {
        guard let guides, let layoutManager, let textContainer, let font = typingAttributes[.font] as? NSFont else { return [] }
        let width = CGFloat(guides.step) * ("0" as NSString).size(withAttributes: [.font: font]).width
        let origin = textContainerOrigin
        let left = origin.x + textContainer.lineFragmentPadding
        // The whole width: the changed part of a line may be to the right of its guides.
        let rows = NSRect(x: 0, y: area.minY - origin.y, width: textContainer.size.width, height: area.height)
        var rects: [NSRect] = []
        layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(forBoundingRect: rows, in: textContainer)) {
            line,
            _,
            _,
            glyphs,
            _ in
            for level in 0..<guides.count(at: layoutManager.characterIndexForGlyph(at: glyphs.location)) {
                rects.append(NSRect(x: (left + CGFloat(level) * width).rounded(), y: origin.y + line.minY, width: 1, height: line.height))
            }
        }
        return rects.filter { $0.intersects(area) }
    }
}
