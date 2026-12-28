import AppKit
import SwiftUI

/// The window of the panel when it is opened from the keyboard. The app under it stays active, so its cursor and its full screen stay in place.
@MainActor
final class CenterPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(size: NSSize, content: some View) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let host = NSHostingController(rootView: content.modifier(CenterPanelBackground()))
        host.sizingOptions = []
        host.view.frame = NSRect(origin: .zero, size: size)
        contentViewController = host
        setContentSize(size)
        title = "Torbyna"
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    /// Everything is laid out before the window is needed.
    func layOut() { contentView?.layoutSubtreeIfNeeded() }

    func place(_ size: NSSize, on screen: NSScreen) { setFrame(Self.frame(size, in: screen.visibleFrame), display: false) }

    static func frame(_ size: NSSize, in visible: NSRect) -> NSRect {
        NSRect(
            x: (visible.midX - size.width / 2).rounded(),
            y: (visible.midY - size.height / 2).rounded(),
            width: size.width,
            height: size.height
        )
    }
}

/// A popover gets its glass and corners from macOS, this window has to draw them.
private struct CenterPanelBackground: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let isGlass = PanelGlass.isUsed(
            isAvailable: PanelGlass.isAvailable,
            reducesTransparency: reducesTransparency,
            increasesContrast: contrast == .increased
        )
        let shape = RoundedRectangle(cornerRadius: PanelGlass.isAvailable ? 23 : 12, style: .continuous)
        let clipped = content.clipShape(shape)
        #if compiler(>=6.2)
            if isGlass, #available(macOS 26, *) {
                clipped.background { Color.clear.glassEffect(.regular, in: shape) }
            } else {
                clipped.overlay { shape.strokeBorder(Theme.line).allowsHitTesting(false) }
            }
        #else
            clipped.overlay { shape.strokeBorder(Theme.line).allowsHitTesting(false) }
        #endif
    }
}

/// The screen where the user works.
@MainActor
enum ActiveScreen {
    /// The screen of the front window of the app. Without windows it is the one with the pointer.
    static func current(for pid: pid_t?) -> NSScreen? {
        let screens = NSScreen.screens
        if let pid, let window = frontWindow(of: pid), let first = screens.first,
            let index = index(of: flipped(window, height: first.frame.maxY), in: screens.map(\.frame))
        {
            return screens[index]
        }
        return screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? .main ?? screens.first
    }

    /// macOS gives the places of windows without a permission. Titles and pictures are not asked for.
    private static func frontWindow(of pid: pid_t) -> CGRect? {
        let windows =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        for window in windows where window[kCGWindowOwnerPID] as? pid_t == pid && window[kCGWindowLayer] as? Int == 0 {
            // Some apps keep tiny invisible windows in front.
            if let bounds = window[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                frame.width > 50, frame.height > 50
            {
                return frame
            }
        }
        return nil
    }

    /// Windows are counted from the top of the first screen, screens from its bottom.
    static func flipped(_ frame: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
    }

    /// The screen that shows the biggest part of the window.
    static func index(of window: CGRect, in screens: [CGRect]) -> Int? {
        let areas = screens.map { screen in
            let part = screen.intersection(window)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let largest = areas.max(), largest > 0 else { return nil }
        return areas.firstIndex(of: largest)
    }
}
