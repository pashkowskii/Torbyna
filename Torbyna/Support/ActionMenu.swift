import AppKit
import SwiftUI

/// A menu that opens the same way from the mouse, a button or the keyboard.
@MainActor
final class ActionMenu: NSMenu {
    @discardableResult
    func add(
        _ title: String,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [],
        isOn: Bool = false,
        count: Int = 0,
        isDestructive: Bool = false,
        isEnabled: Bool = true,
        image: NSImage? = nil,
        font: NSFont? = nil,
        action: @escaping @MainActor () -> Void
    ) -> ActionMenu {
        let item = ActionMenuItem(title: title, key: key, handler: action)
        item.isUsable = isEnabled
        item.keyEquivalentModifierMask = modifiers
        item.state = isOn ? .on : .off
        item.image = image
        if count > 0 { item.badge = NSMenuItemBadge(count: count) }
        if isDestructive, let color = NSColor(named: "danger") {
            item.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.foregroundColor: color, .font: NSFont.menuFont(ofSize: 0)]
            )
        }
        if let font { item.attributedTitle = NSAttributedString(string: title, attributes: [.font: font]) }
        addItem(item)
        return self
    }

    @discardableResult
    func add(_ title: String, submenu: ActionMenu, isEnabled: Bool = true) -> ActionMenu {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        // Without a submenu and an action the system shows it as disabled.
        item.submenu = isEnabled ? submenu : nil
        addItem(item)
        return self
    }

    /// Returns after the menu closes.
    func open(under view: NSView) {
        let y = view.isFlipped ? view.bounds.maxY + 4 : view.bounds.minY - 4
        popUp(positioning: nil, at: NSPoint(x: view.bounds.minX, y: y), in: view)
    }
}

@MainActor
private final class ActionMenuItem: NSMenuItem, NSMenuItemValidation {
    var isUsable = true
    private let handler: @MainActor () -> Void

    init(title: String, key: String, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { isUsable }

    @objc private func run() { handler() }
}

/// A place in SwiftUI that a menu opens under.
@MainActor
final class MenuAnchor {
    /// SwiftUI may show a new button before the one it replaces has faded out, so there can be several for a moment.
    private var places: [Weak] = []
    private struct Weak { weak var view: NSView? }

    /// The newest button that is on the screen
    var view: NSView? { places.last { $0.view?.window != nil }?.view }

    fileprivate func add(_ view: NSView) {
        places.removeAll { $0.view == nil || $0.view === view }
        places.append(Weak(view: view))
    }

    func open(_ menu: ActionMenu) {
        guard let view else { return }
        menu.open(under: view)
    }
}

struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    func makeNSView(context: Context) -> PlaceView { PlaceView(anchor: anchor) }
    func updateNSView(_ view: PlaceView, context: Context) { view.anchor = anchor }

    final class PlaceView: NSView {
        var anchor: MenuAnchor { didSet { if anchor !== oldValue, window != nil { anchor.add(self) } } }

        init(anchor: MenuAnchor) {
            self.anchor = anchor
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { anchor.add(self) }
        }
    }
}

/// Catches only right clicks and Control-clicks. All other events reach the row below.
struct RightClickCatcher: NSViewRepresentable {
    /// Gives the place whose menu the keyboard opens.
    var onUpdate: ((CatcherView) -> Void)?
    let menu: @MainActor () -> ActionMenu

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.makeMenu = menu
        onUpdate?(view)
    }

    final class CatcherView: NSView {
        var makeMenu: (@MainActor () -> ActionMenu)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let isRightClick =
                event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return isRightClick ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { open(event) }
        override func mouseDown(with event: NSEvent) { open(event) }

        func openMenu() {
            if window != nil { makeMenu?().open(under: self) }
        }

        private func open(_ event: NSEvent) {
            makeMenu?().popUp(positioning: nil, at: convert(event.locationInWindow, from: nil), in: self)
        }
    }
}
