import AppKit
import TorbynaCore
import SwiftUI

/// Clicks and drags over the days of the calendar.
struct DayMouseArea: NSViewRepresentable {
    /// The day at a point counted from the top left corner. `nil` where there is nothing to choose.
    let day: (CGPoint) -> Date?
    /// The day and whether Shift was held.
    let onClick: (Date, Bool) -> Void
    let onDrag: (DaySelection) -> Void
    /// The day under the button that is held down.
    var onPress: (Date?) -> Void = { _ in }

    func makeNSView(context: Context) -> AreaView { AreaView() }
    func updateNSView(_ view: AreaView, context: Context) { view.area = self }

    final class AreaView: NSView {
        var area: DayMouseArea?
        private var start: Date?
        /// The last days reported in this drag. `nil` until the pointer leaves the first day.
        private var dragged: DaySelection?

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        /// Lets the pointer through, so that the days below show their hints.
        override func hitTest(_ point: NSPoint) -> NSView? { NSApp.currentEvent?.type == .mouseMoved ? nil : super.hitTest(point) }

        override func mouseDown(with event: NSEvent) {
            start = day(event)
            dragged = nil
            area?.onPress(start)
            guard let start, event.modifierFlags.contains(.shift) else { return }
            area?.onClick(start, true)
            self.start = nil
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start, let day = day(event), day != start || dragged != nil else { return }
            let days = DaySelection(start, day)
            guard days != dragged else { return }
            dragged = days
            area?.onPress(nil)
            area?.onDrag(days)
        }

        /// A click acts when the button goes up, so that a drag does not first choose its first day.
        override func mouseUp(with event: NSEvent) {
            if let start, dragged == nil { area?.onClick(start, false) }
            start = nil
            dragged = nil
            area?.onPress(nil)
        }

        private func day(_ event: NSEvent) -> Date? { area?.day(convert(event.locationInWindow, from: nil)) }
    }
}
