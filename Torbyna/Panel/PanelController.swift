import AppKit
import TorbynaCore
import SwiftUI
import UniformTypeIdentifiers

/// The panel under the menu bar icon: showing, closing, focus and local shortcuts.
@MainActor
final class PanelController: NSObject, NSPopoverDelegate {
    private static let size = NSSize(width: 880, height: 560)
    private static let minimumWidth: CGFloat = 720
    /// The distance to both edges of the screen.
    private static let margins: CGFloat = 32
    /// The room that a popover keeps for its arrow on every side of a full-size content.
    private static let arrowRoom: CGFloat = 13
    /// Pasted lines may run as commands there, so these apps only get a copy.
    static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty", "com.github.wez.wezterm",
    ]

    let model: PanelModel
    var onVisibilityChange: (Bool) -> Void = { _ in }
    /// Debug menu only: treat the previous app as a terminal.
    var forcesTerminalTarget = false

    private let popover = NSPopover()
    private var keyMonitor: Any?
    private var clock: Task<Void, Never>?
    private var previousApp: NSRunningApplication?
    /// The app and window that were active before the panel opened.
    private(set) var pasteTarget: PasteTarget?
    private var closingClick: TimeInterval?
    private weak var iconWindow: NSWindow?

    init(model: PanelModel) {
        self.model = model
        super.init()
        popover.behavior = .transient
        // The background of the panel covers the arrow too.
        popover.hasFullSizeContent = true
        popover.delegate = self
        model.onClose = { [weak self] in self?.close(returningFocus: true) }
        model.onChooseApplication = { [weak self] in self?.chooseApplication() }
    }

    /// The size of the panel on a screen with this visible area.
    static func size(on visible: NSSize) -> NSSize {
        // 16 pt to the lower edge plus about 14 pt for the popover arrow.
        NSSize(width: min(size.width, max(minimumWidth, visible.width - margins)), height: min(size.height, visible.height - 30))
    }

    var isShown: Bool { popover.isShown }

    func toggle(from button: NSStatusBarButton) {
        if popover.isShown { return close(returningFocus: true) }
        // This very click has already closed the panel as a click outside it.
        if let closingClick, closingClick == NSApp.currentEvent?.timestamp {
            self.closingClick = nil
            return
        }
        Task { await show(from: button) }
    }

    func show(from button: NSStatusBarButton, afterPreparing setUp: () async -> Void = {}) async {
        guard !popover.isShown else { return }
        // Activation makes Torbyna itself the active app, so remember the previous one now.
        let front = NSWorkspace.shared.frontmostApplication
        if front != .current {
            previousApp = front
            pasteTarget = front.map { PasteTarget(pid: $0.processIdentifier, window: PasteTarget.focusedWindow(of: $0.processIdentifier)) }
        }
        let isTerminal = forcesTerminalTarget || Self.terminalBundleIDs.contains(previousApp?.bundleIdentifier ?? "")
        let visible = button.window?.screen?.visibleFrame.size ?? Self.size
        let size = Self.size(on: visible)
        await model.prepareForOpening(targetIsTerminal: isTerminal, isNarrow: size.width < Self.size.width)
        await setUp()

        applyTheme()
        popover.contentSize = NSSize(width: size.width + 2 * Self.arrowRoom, height: size.height + 2 * Self.arrowRoom)
        let content = NSHostingController(rootView: PanelView(model: model))
        // The panel size is fixed and does not depend on the screen content.
        content.sizingOptions = []
        // The final size is needed before showing, otherwise the list scrolls against a temporary height.
        content.view.frame = NSRect(origin: .zero, size: popover.contentSize)
        popover.contentViewController = content
        // macOS often refuses the plain `activate()` here. Then the first click in the panel activates the app,
        // and that late activation takes the focus back from the previous app after an item was chosen.
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        iconWindow = button.window
        startKeyMonitor()
        startClock()
        onVisibilityChange(true)
    }

    func close(returningFocus: Bool) {
        guard popover.isShown else { return }
        popover.performClose(nil)
        if returningFocus { returnFocus() }
    }

    func applyTheme() {
        popover.appearance = model.settings.theme.appearance
    }

    func returnFocus() {
        guard let previousApp, !previousApp.isTerminated else { return }
        NSApp.yieldActivation(to: previousApp)
        previousApp.activate(from: .current)
    }

    // MARK: NSPopoverDelegate

    func popoverWillClose(_ notification: Notification) {
        closingClick = NSApp.currentEvent?.type == .leftMouseDown ? NSApp.currentEvent?.timestamp : nil
        if isClickOnIcon(NSApp.currentEvent) { returnFocus() }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        clock?.cancel()
        onVisibilityChange(false)
        Task { await model.finishDeletion() }
    }

    /// A click on the icon closes the panel as a click outside it, and the button does not report it.
    /// The last event can also be an old one, for example the click that opened the panel.
    private func isClickOnIcon(_ event: NSEvent?) -> Bool {
        guard let event, [.leftMouseDown, .leftMouseUp].contains(event.type), let icon = iconWindow, event.window === icon else { return false }
        return ProcessInfo.processInfo.systemUptime - event.timestamp < 0.5
    }

    // MARK: Keyboard

    /// A local monitor sees only this app's events and never touches other apps.
    private func startKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isHandled = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return isHandled ? nil : event
        }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let window = popover.contentViewController?.view.window, event.window === window else { return false }
        // Unfinished input method composition belongs to the field.
        if (window.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        guard let command = PanelKeyMap.command(for: event, place: model.keyPlace) else { return false }
        // A key that is still held after choosing a type would copy the item too.
        if event.isARepeat, [.primary, .copy, .chooseType, .chooseDay].contains(command) { return true }
        Task {
            await model.perform(command)
            if command == .focusSearch {
                // The field receives focus on the next run loop pass.
                DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
            }
        }
        return true
    }

    private func startClock() {
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                self?.model.tick()
            }
        }
    }

    // MARK: Choosing an app to exclude

    private func chooseApplication() -> String? {
        popover.behavior = .applicationDefined
        defer {
            popover.behavior = .transient
            popover.contentViewController?.view.window?.makeKey()
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(filePath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}

extension AppTheme {
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
