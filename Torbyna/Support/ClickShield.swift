import AppKit
import SwiftUI

/// Lies between the columns and the type picker. Any click outside the picker only closes it.
struct ClickShield: NSViewRepresentable {
    /// The view stays for a moment while the picker fades out, and must not take the next click then.
    let isActive: () -> Bool
    let onClick: () -> Void

    func makeNSView(context: Context) -> ShieldView { ShieldView() }
    func updateNSView(_ view: ShieldView, context: Context) { (view.isActive, view.onClick) = (isActive, onClick) }

    final class ShieldView: NSView {
        var isActive: () -> Bool = { true }
        var onClick: () -> Void = {}

        override func hitTest(_ point: NSPoint) -> NSView? { isActive() ? super.hitTest(point) : nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onClick() }
        override func rightMouseDown(with event: NSEvent) { onClick() }
        /// The list under the picker stays where it is.
        override func scrollWheel(with event: NSEvent) {}
    }
}
