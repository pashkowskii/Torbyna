import AppKit
import TorbynaCore

/// A text view for code. The thin lines at the levels of indentation are only drawn behind the letters and are not a part of the text.
/// Brackets and new lines follow the rules of `CodeEditing`.
final class CodeTextView: NSTextView {
    /// Takes the keyboard when it appears.
    var takesFocus = false
    /// `nil` for plain text.
    var guides: IndentGuides? { didSet { needsDisplay = true } }
    /// How to indent a code that has no indentation yet.
    var prefersTabs = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard takesFocus else { return }
        // Never changes focus in the middle of a SwiftUI update.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window?.makeFirstResponder(self)
        }
    }

    // MARK: Brackets and new lines

    /// Marks a closing bracket that was added without the user. The mark moves with the letter and disappears with it.
    private static let added = NSAttributedString.Key("TorbynaAddedBracket")

    private func isAdded(_ place: Int) -> Bool { textStorage?.attribute(Self.added, at: place, effectiveRange: nil) != nil }

    /// Plain text, several cursors and unfinished input method composition keep the usual behavior.
    private var editsCode: Bool { isEditable && guides != nil && selectedRanges.count == 1 && !hasMarkedText() }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        // A real key press does not name the place, a replacement from the input method does.
        if editsCode, replacementRange.location == NSNotFound, let typed = string as? String,
           let edit = CodeEditing.typing(typed, in: self.string as NSString, selection: selectedRange(), isAdded: isAdded) {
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
        apply(CodeEditing.newLine(in: string as NSString, selection: selectedRange(), guides: guides, prefersTabs: prefersTabs))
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
