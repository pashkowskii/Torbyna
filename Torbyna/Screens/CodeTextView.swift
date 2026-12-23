import AppKit
import TorbynaCore

/// A text view with thin lines at the levels of indentation. They are only drawn behind the letters and are not a part of the text.
final class CodeTextView: NSTextView {
    /// Takes the keyboard when it appears.
    var takesFocus = false
    /// `nil` for plain text.
    var guides: IndentGuides? { didSet { needsDisplay = true } }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard takesFocus else { return }
        // Never changes focus in the middle of a SwiftUI update.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window?.makeFirstResponder(self)
        }
    }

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
