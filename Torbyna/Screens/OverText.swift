import AppKit
import TorbynaCore

/// Something small that lies over the text and has its own clicks. The pointer over it is an arrow.
class OverText: NSView {
    override var isFlipped: Bool { true }
    fileprivate(set) var isUnderPointer = false { didSet { if isUnderPointer != oldValue { needsDisplay = true } } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        )
    }
    override func mouseEntered(with event: NSEvent) { isUnderPointer = true }
    override func mouseExited(with event: NSEvent) { isUnderPointer = false }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    fileprivate func drawSign(_ name: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, in area: NSRect, isTurned: Bool = false)
    {
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
        guard let sign = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look),
            let context = NSGraphicsContext.current?.cgContext
        else { return }
        context.saveGState()
        context.translateBy(x: area.midX, y: area.midY)
        if isTurned { context.rotate(by: .pi / 2) }
        sign.draw(
            in: NSRect(x: -sign.size.width / 2, y: -sign.size.height / 2, width: sign.size.width, height: sign.size.height),
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
        context.restoreGState()
    }
}

/// Chooses the row or the column of the cell with the cursor. The second click and the right one open its menu.
final class TableHandle: OverText {
    static let rowSize = NSSize(width: 11, height: 24), columnSize = NSSize(width: 24, height: 11)

    let isRow: Bool
    var isChosen = false { didSet { if isChosen != oldValue { needsDisplay = true } } }
    var onChoose: () -> Void = {}
    var onMenu: () -> ActionMenu? = { nil }

    init(isRow: Bool) {
        self.isRow = isRow
        super.init(frame: NSRect(origin: .zero, size: isRow ? Self.rowSize : Self.columnSize))
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.menuButton)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        let isActive = isUnderPointer || isChosen
        (NSColor(named: isActive ? "accent" : "popup") ?? .windowBackgroundColor).setFill()
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        shape.fill()
        if !isActive {
            (NSColor(named: "line") ?? .separatorColor).setStroke()
            shape.stroke()
        }
        drawSign(
            "ellipsis",
            size: 9,
            weight: .bold,
            color: NSColor(named: isActive ? "onAccent" : "text") ?? .labelColor,
            in: bounds,
            isTurned: isRow
        )
    }

    override func mouseDown(with event: NSEvent) {
        if isChosen || event.modifierFlags.contains(.control) { openMenu() } else { onChoose() }
    }
    override func rightMouseDown(with event: NSEvent) { openMenu() }

    private func openMenu() {
        if !isChosen { onChoose() }
        onMenu()?.popUp(positioning: nil, at: isRow ? NSPoint(x: bounds.maxX + 4, y: 0) : NSPoint(x: 0, y: bounds.maxY + 4), in: self)
        isUnderPointer = false
    }

    override func accessibilityPerformPress() -> Bool {
        openMenu()
        return true
    }
}

/// "Enlarge" and "Delete" in the corner of a selected picture
final class PictureButtons: OverText {
    static let height: CGFloat = 32
    private static let button: CGFloat = 28, margin: CGFloat = 2

    var canEnlarge = true { didSet { if canEnlarge != oldValue { needsDisplay = true } } }
    var onEnlarge: () -> Void = {}
    var onDelete: () -> Void = {}
    var width: CGFloat { (canEnlarge ? 2 : 1) * Self.button + 2 * Self.margin }
    private var isLastUnderPointer = false, pressed: Bool?

    init() {
        super.init(frame: .zero)
        isHidden = true
        // Screen readers have the same in the menu of the picture and by its keys.
        setAccessibilityElement(false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func area(isLast: Bool) -> NSRect {
        NSRect(x: Self.margin + (isLast && canEnlarge ? Self.button : 0), y: Self.margin, width: Self.button, height: Self.button)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.height / 2, yRadius: Self.height / 2)
        (NSColor(named: "popup") ?? .windowBackgroundColor).setFill()
        shape.fill()
        (NSColor(named: "line") ?? .separatorColor).setStroke()
        shape.stroke()
        if isUnderPointer {
            (NSColor(named: "hover") ?? .quaternaryLabelColor).setFill()
            NSBezierPath(ovalIn: area(isLast: isLastUnderPointer)).fill()
        }
        if canEnlarge {
            drawSign(
                "arrow.up.left.and.arrow.down.right",
                size: 12,
                weight: .medium,
                color: NSColor(named: "text") ?? .labelColor,
                in: area(isLast: false)
            )
        }
        drawSign("trash", size: 12.5, weight: .medium, color: NSColor(named: "danger") ?? .systemRed, in: area(isLast: true))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    private func isLast(_ event: NSEvent) -> Bool { !canEnlarge || convert(event.locationInWindow, from: nil).x > bounds.midX }
    override func mouseEntered(with event: NSEvent) {
        isLastUnderPointer = isLast(event)
        super.mouseEntered(with: event)
    }
    override func mouseMoved(with event: NSEvent) {
        if isLastUnderPointer != isLast(event) { (isLastUnderPointer, needsDisplay) = (isLast(event), true) }
    }
    override func mouseDown(with event: NSEvent) { pressed = isLast(event) }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard bounds.contains(convert(event.locationInWindow, from: nil)), pressed == isLast(event) else { return }
        if isLast(event) { onDelete() } else { onEnlarge() }
    }
}

/// A wide table goes on behind the edge.
final class EdgeShadow: NSView {
    static let width: CGFloat = 18
    /// Where there is more
    var edges: (left: Bool, right: Bool) = (false, false) {
        didSet { if edges != oldValue { (isHidden, needsDisplay) = (!edges.left && !edges.right, true) } }
    }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let color = NSColor(named: "text") ?? .labelColor
        guard let gradient = NSGradient(starting: color.withAlphaComponent(0.14), ending: color.withAlphaComponent(0)) else { return }
        if edges.left { gradient.draw(in: NSRect(x: 0, y: 0, width: Self.width, height: bounds.height), angle: 0) }
        if edges.right {
            gradient.draw(in: NSRect(x: bounds.maxX - Self.width, y: 0, width: Self.width, height: bounds.height), angle: 180)
        }
    }
}
