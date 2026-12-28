import AppKit

extension NSAttributedString.Key {
    /// A part of the text that is blurred on the screen. The text itself stays as it is.
    static let secret = NSAttributedString.Key("TorbynaSecret")
}

/// A cell that keeps its lines and its fill while the selection is hidden.
final class CellBlock: NSTextTableBlock {
    override func drawBackground(withFrame frame: NSRect, in view: NSView?, characterRange range: NSRange, layoutManager: NSLayoutManager) {
        guard let view else { return }
        let manager = layoutManager as? BlurLayoutManager
        manager?.isInCell = true
        super.drawBackground(withFrame: frame, in: view, characterRange: range, layoutManager: layoutManager)
        manager?.isInCell = false
    }
}

/// Draws blurred made-up letters instead of the parts marked as secret.
final class BlurLayoutManager: NSLayoutManager {
    /// A picture and a found word have their own mark. A view without the focus uses a gray of its own, whatever its attributes say.
    var hidesSelection = false
    /// The lines and the fill of a cell are being drawn. They come the same way as the selection.
    fileprivate var isInCell = false

    override func fillBackgroundRectArray(_ rects: UnsafePointer<NSRect>, count: Int, forCharacterRange range: NSRange, color: NSColor) {
        // Everything that is not the background of the letters themselves is the selection.
        if hidesSelection, !isInCell, textStorage?.attribute(.backgroundColor, at: range.location, effectiveRange: nil) == nil { return }
        super.fillBackgroundRectArray(rects, count: count, forCharacterRange: range, color: color)
    }

    override func drawGlyphs(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        guard let textStorage else { return super.drawGlyphs(forGlyphRange: glyphs, at: origin) }
        textStorage.enumerateAttribute(.secret, in: characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)) { value, characters, _ in
            let part = NSIntersectionRange(glyphRange(forCharacterRange: characters, actualCharacterRange: nil), glyphs)
            guard part.length > 0 else { return }
            if value == nil { super.drawGlyphs(forGlyphRange: part, at: origin) } else { drawBlurred(part, characters, at: origin) }
        }
    }

    private func drawBlurred(_ glyphs: NSRange, _ characters: NSRange, at origin: NSPoint) {
        guard let font = textStorage?.attribute(.font, at: characters.location, effectiveRange: nil) as? NSFont else { return }
        enumerateLineFragments(forGlyphRange: glyphs) { line, used, container, lineGlyphs, _ in
            let part = NSIntersectionRange(lineGlyphs, glyphs)
            let area = self.boundingRect(forGlyphRange: part, in: container)
            // The bounds of a line break reach to the edge of the container.
            let width = min(area.maxX, used.maxX) - area.minX
            guard width > 1 else { return }
            let baseline = origin.y + line.minY + self.location(forGlyphAt: part.location).y
            // Views draw on the main thread only.
            nonisolated(unsafe) let font = font
            MainActor.assumeIsolated { Self.drawLetters(from: origin.x + area.minX, width: width, baseline: baseline, font: font) }
        }
    }

    @MainActor private static func drawLetters(from left: CGFloat, width: CGFloat, baseline: CGFloat, font: NSFont) {
        let letter = ("0" as NSString).size(withAttributes: [.font: font]).width
        let count = max(1, Int((width / letter).rounded()))
        let visible = NSGraphicsContext.current?.cgContext.boundingBoxOfClipPath ?? .infinite
        let margin = BlurredText.margin
        // A very long line consists of pieces, and only the visible ones are drawn.
        let piece = 64
        for start in stride(from: 0, to: count, by: piece) {
            let x = left + CGFloat(start) * letter
            let pieceWidth = min(CGFloat(piece) * letter, left + width - x)
            guard x - margin < visible.maxX, x + pieceWidth + margin > visible.minX else { continue }
            let image = BlurredText.image(min(piece, count - start), font: font, color: NSColor(named: "text") ?? .labelColor)
            let place = NSRect(
                x: x - margin,
                y: baseline - font.ascender - margin,
                width: pieceWidth + 2 * margin,
                height: image.size.height
            )
            image.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}
