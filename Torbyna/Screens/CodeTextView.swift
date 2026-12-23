import AppKit
import TorbynaCore

/// A text view for code. The thin lines at the levels of indentation are only drawn behind the letters and are not a part of the text.
/// Brackets, quotes, new lines and Tab follow the rules of `CodeEditing`.
final class CodeTextView: NSTextView {
    /// The panel wants the keyboard to be here. A click brings it here too and tells the panel.
    var wantsFocus = false { didSet { if wantsFocus != oldValue { scheduleFocus() } } }
    var onFocus: () -> Void = {}
    /// `nil` for plain text.
    var guides: IndentGuides? { didSet { needsDisplay = true } }
    var style = CodeStyle(.code(nil))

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
    override func cursorUpdate(with event: NSEvent) { if isUncovered(event) { super.cursorUpdate(with: event) } else { NSCursor.arrow.set() } }

    private func isUncovered(_ event: NSEvent) -> Bool {
        guard let content = window?.contentView, let container = content.superview else { return true }
        return content.hitTest(container.convert(event.locationInWindow, from: nil))?.isDescendant(of: enclosingScrollView ?? self) == true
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
           let edit = CodeEditing.typing(typed, in: self.string as NSString, selection: selectedRange(), style: style, isAdded: isAdded) {
            return apply(edit)
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func deleteBackward(_ sender: Any?) {
        if editsCode, let edit = CodeEditing.deleting(in: string as NSString, selection: selectedRange(), isAdded: isAdded) { return apply(edit) }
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
        apply(CodeEditing.tab(in: string as NSString, selection: selectedRange(), guides: guides, style: style))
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
            let near = NSIntersectionRange(NSRange(location: max(range.location - 1, 0), length: range.length + (range.location > 0 ? 2 : 1)), all)
            var hidden: [NSRange] = []
            textStorage.enumerateAttribute(.secret, in: near) { value, part, _ in
                var whole = part
                if value != nil, textStorage.attribute(.secret, at: part.location, longestEffectiveRange: &whole, in: all) != nil { hidden.append(whole) }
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
            result.replaceCharacters(in: NSRange(location: part.location - start, length: part.length), with: String(repeating: "•", count: part.length))
        }
        return result as String
    }

    override func accessibilityValue() -> String? { masked(string, from: 0) }
    override func accessibilityString(for range: NSRange) -> String? { super.accessibilityString(for: range).map { masked($0, from: range.location) } }
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? { accessibilityString(for: range).map { NSAttributedString(string: $0) } }
    override func accessibilitySelectedText() -> String? { accessibilityString(for: selectedRange()) }
    override func accessibilityRTF(for range: NSRange) -> Data? { nil }

    // MARK: Guides

    override func draw(_ dirtyRect: NSRect) {
        (NSColor(named: "indentGuide") ?? .separatorColor).setFill()
        for rect in guideRects(in: dirtyRect) { rect.fill() }
        super.draw(dirtyRect)
    }

    /// Code does not wrap, so a line on the screen is a line of the text.
    func guideRects(in area: NSRect) -> [NSRect] {
        guard let guides, let layoutManager, let textContainer, let font = typingAttributes[.font] as? NSFont else { return [] }
        let width = CGFloat(guides.step) * ("0" as NSString).size(withAttributes: [.font: font]).width
        let origin = textContainerOrigin, left = origin.x + textContainer.lineFragmentPadding
        // The whole width: the changed part of a line may be to the right of its guides.
        let rows = NSRect(x: 0, y: area.minY - origin.y, width: textContainer.size.width, height: area.height)
        var rects: [NSRect] = []
        layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(forBoundingRect: rows, in: textContainer)) { line, _, _, glyphs, _ in
            for level in 0..<guides.count(at: layoutManager.characterIndexForGlyph(at: glyphs.location)) {
                rects.append(NSRect(x: (left + CGFloat(level) * width).rounded(), y: origin.y + line.minY, width: 1, height: line.height))
            }
        }
        return rects.filter { $0.intersects(area) }
    }
}
