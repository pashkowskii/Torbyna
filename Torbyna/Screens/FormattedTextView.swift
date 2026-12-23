import AppKit
import TorbynaCore
import SwiftUI

/// A copied text the way it looks in its document, in the fonts and colors of the panel. It cannot be edited.
struct FormattedTextPreview: NSViewRepresentable {
    let text: FormattedText
    /// The places of passwords that are blurred now
    let hidden: [NSRange]
    let words: FoundWords
    let l10n: L10n
    var parts: [TextPart] = []
    var isFocused = false
    var onFocus: () -> Void = {}

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = FormattedTextView.scrollableTextView()
        (scroll.documentView as? FormattedTextView)?.prepare(in: scroll, topMargin: 14)
        (scroll.documentView as? FormattedTextView)?.isEditable = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? FormattedTextView else { return }
        view.setAccessibilityLabel(l10n("Item content"))
        view.onFocus = onFocus
        view.isCovered = !context.environment.isEnabled
        view.wantsFocus = isFocused
        view.parts = parts
        view.show(.init(text: text, hidden: hidden, words: words, l10n: l10n))
    }
}

final class FormattedTextView: CodeTextView {
    struct Content: Equatable {
        let text: FormattedText
        let hidden: [NSRange]
        let words: FoundWords
        let l10n: L10n
    }

    private(set) var content: Content?
    /// The text and the columns of tables are laid out for this width.
    private var shownWidth: CGFloat = 0

    func show(_ new: Content) {
        let old = content
        content = new
        if old?.text != new.text || old?.l10n != new.l10n {
            layoutText()
            scroll(.zero)
        } else if old?.hidden != new.hidden {
            hide(new.hidden)
        }
        if old != new { markWords(showsFirst: old?.words != new.words || old?.text != new.text) }
        if old?.text != new.text { staysAtStart = wantedPlace == nil }
    }

    /// The text gets its height piece by piece, and that may move its beginning out of sight before anyone scrolls.
    private var staysAtStart = false

    override func scrollWheel(with event: NSEvent) {
        staysAtStart = false
        super.scrollWheel(with: event)
    }

    override func keyDown(with event: NSEvent) {
        staysAtStart = false
        super.keyDown(with: event)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        keepStart()
    }

    private func keepStart() {
        guard staysAtStart, wantedPlace == nil, let scroll = enclosingScrollView, scroll.contentView.bounds.minY > 0, scroll.contentView.bounds.minY <= textContainerInset.height else { return }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func markWords(showsFirst: Bool) {
        guard let content else { return }
        mark(content.words.isEmpty ? [] : content.words.ranges(in: string, outside: content.hidden + markers), showsFirst: showsFirst)
    }

    /// Dots and numbers of lists are not a part of the copied text.
    private var markers: [NSRange] = []

    private func layoutText() {
        guard let content, let scroll = enclosingScrollView, let textContainer else { return }
        shownWidth = scroll.contentSize.width
        // The new letters have no marks yet.
        mark([], showsFirst: false)
        let margins = 2 * (textContainerInset.width + textContainer.lineFragmentPadding)
        let layout = FormattedLayout(content.text, width: max(shownWidth - margins, 120), l10n: content.l10n)
        // A table with many columns does not get narrower than its words, it scrolls sideways. The text around it stays in sight.
        let isWide = layout.width > shownWidth - margins + 0.5
        isHorizontallyResizable = isWide
        scroll.hasHorizontalScroller = isWide
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textContainer.widthTracksTextView = !isWide
        // The system does not count the width of a table.
        let whole = isWide ? layout.width + margins : shownWidth
        minSize = NSSize(width: isWide ? whole : 0, height: 0)
        autoresizingMask = isWide ? [] : [.width]
        setFrameSize(NSSize(width: whole, height: frame.height))
        textContainer.size = NSSize(width: whole - 2 * textContainerInset.width, height: .greatestFiniteMagnitude)
        markers = layout.markers
        typingAttributes = [.font: FormattedLayout.font(14)]
        textStorage?.setAttributedString(layout.text)
        hide(content.hidden)
    }

    // MARK: Width

    /// The first text comes before the view has a size, and the preview gets wider with the narrow sidebar.
    override func layout() {
        if content != nil, let scroll = enclosingScrollView, scroll.contentSize.width > 0, abs(scroll.contentSize.width - shownWidth) > 0.5 {
            let selection = selectedRange(), isWaiting = wantedPlace != nil, isAtTop = scroll.contentView.bounds.minY <= 1
            layoutText()
            setSelectedRange(selection)
            markWords(showsFirst: isWaiting)
            // The new letters may move the beginning of the text out of sight.
            if isAtTop, !isWaiting {
                super.layout()
                scroll.contentView.scroll(to: .zero)
                return scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        super.layout()
        keepStart()
    }

    // MARK: Copying

    /// A selected part is copied as a plain text, cells of a row are separated by tabs.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let content else { return false }
        return pasteboard.setString(selectedPlainText(content.text), forType: .string)
    }

    private func selectedPlainText(_ text: FormattedText) -> String {
        let plain = text.plainString as NSString
        return selectedRanges.map(\.rangeValue).filter { NSMaxRange($0) <= plain.length }.map(plain.substring).joined(separator: "\n").replacingOccurrences(of: "\u{FFFC}", with: "")
    }

    // MARK: Screen readers

    /// A picture is read by its name.
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        guard let text = accessibilityString(for: range) else { return nil }
        let result = NSMutableAttributedString(string: text)
        textStorage?.enumerateAttribute(.pictureName, in: NSIntersectionRange(range, NSRange(location: 0, length: textStorage?.length ?? 0))) { name, part, _ in
            guard let name else { return }
            result.addAttribute(.accessibilityCustomText, value: name, range: NSRange(location: part.location - range.location, length: part.length))
        }
        return result
    }

    // MARK: Drawing

    override func drawBack(in area: NSRect) {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else { return }
        let origin = textContainerOrigin
        let glyphs = layoutManager.glyphRange(forBoundingRect: area.offsetBy(dx: -origin.x, dy: -origin.y), in: textContainer)
        let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), all = NSRange(location: 0, length: textStorage.length)

        func blocks(_ key: NSAttributedString.Key, _ draw: (Any, NSRect) -> Void) {
            var place = visible.location
            while place < NSMaxRange(visible) {
                var range = NSRange()
                let value = textStorage.attribute(key, at: place, longestEffectiveRange: &range, in: all)
                if let value { draw(value, frame(of: range, layoutManager).offsetBy(dx: origin.x, dy: origin.y)) }
                place = NSMaxRange(range)
            }
        }
        blocks(.codeBlock) { value, frame in
            guard let block = value as? FormattedLayout.Block else { return }
            FormattedColors.fill.setFill()
            NSBezierPath(roundedRect: NSRect(x: frame.minX + block.left, y: frame.minY - 7, width: frame.width - block.left, height: frame.height + 14), xRadius: 8, yRadius: 8).fill()
        }
        blocks(.quoteBars) { value, frame in
            guard let block = value as? FormattedLayout.Block else { return }
            (NSColor(named: "accent") ?? .controlAccentColor).setFill()
            for level in 0..<block.count {
                NSBezierPath(roundedRect: NSRect(x: frame.minX + block.left + CGFloat(level) * FormattedLayout.quoteStep, y: frame.minY, width: 3, height: frame.height), xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
        blocks(.rule) { value, frame in
            guard let block = value as? FormattedLayout.Block else { return }
            (NSColor(named: "line") ?? .separatorColor).setFill()
            NSRect(x: frame.minX + block.left, y: frame.midY.rounded(), width: frame.width - block.left, height: 1).fill()
        }
        for key in [NSAttributedString.Key.inlineCode, .textMark] {
            textStorage.enumerateAttribute(key, in: visible) { value, range, _ in
                guard let color = value as? NSColor else { return }
                color.setFill()
                for rect in pieces(of: range, layoutManager, textContainer) {
                    NSBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y), xRadius: key == .inlineCode ? 4 : 3, yRadius: key == .inlineCode ? 4 : 3).fill()
                }
            }
        }
    }

    /// From the first line to the last one, the whole width of the column.
    private func frame(of range: NSRange, _ manager: NSLayoutManager) -> NSRect {
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return .zero }
        let first = glyphs.location, last = NSMaxRange(glyphs) - 1
        let line = manager.lineFragmentRect(forGlyphAt: first, effectiveRange: nil)
        let top = manager.lineFragmentUsedRect(forGlyphAt: first, effectiveRange: nil), bottom = manager.lineFragmentUsedRect(forGlyphAt: last, effectiveRange: nil)
        // In a cell the line is as wide as the cell, elsewhere as the visible part of the text.
        let isInCell = (textStorage?.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.isEmpty == false
        let padding = isInCell ? 0 : textContainer?.lineFragmentPadding ?? 0, spacing = (textStorage?.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
        let right = isInCell ? line.maxX : min(line.maxX, shownWidth - 2 * textContainerInset.width) - padding
        return NSRect(x: line.minX + padding, y: top.minY, width: max(right - line.minX - padding, 0), height: bottom.maxY - spacing - top.minY)
    }

    private func pieces(of range: NSRange, _ manager: NSLayoutManager, _ container: NSTextContainer) -> [NSRect] {
        guard range.length > 0, let font = textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return [] }
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var result: [NSRect] = []
        manager.enumerateLineFragments(forGlyphRange: glyphs) { line, used, _, lineGlyphs, _ in
            let part = NSIntersectionRange(lineGlyphs, glyphs)
            guard part.length > 0 else { return }
            let bounds = manager.boundingRect(forGlyphRange: part, in: container), width = min(bounds.maxX, used.maxX) - bounds.minX
            guard width > 0 else { return }
            let baseline = line.minY + manager.location(forGlyphAt: part.location).y
            result.append(NSRect(x: bounds.minX - 2, y: baseline - font.ascender - 1.5, width: width + 4, height: font.ascender - font.descender + 3))
        }
        return result
    }
}

extension NSAttributedString.Key {
    static let codeBlock = NSAttributedString.Key("TorbynaCodeBlock")
    static let quoteBars = NSAttributedString.Key("TorbynaQuote")
    static let rule = NSAttributedString.Key("TorbynaRule")
    static let inlineCode = NSAttributedString.Key("TorbynaInlineCode")
    static let textMark = NSAttributedString.Key("TorbynaTextMark")
    static let pictureName = NSAttributedString.Key("TorbynaPicture")
}
