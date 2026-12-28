import AppKit
import TorbynaCore
import SwiftUI
import UniformTypeIdentifiers

/// The panel under the menu bar icon or in the middle of the screen: showing, closing, focus and local shortcuts.
@MainActor
final class PanelController: NSObject, NSPopoverDelegate, NSWindowDelegate {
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
    /// The panel opened from the keyboard. Only one of the two is open at a time.
    private var center: CenterPanel?
    /// The next window for the keyboard. Building it takes longer than the rest of the opening, so it is made in advance.
    private var spare: CenterPanel?
    private var spareTask: Task<Void, Never>?
    private var clickMonitor: Any?
    private var isOpening = false
    private var isChoosingApplication = false
    /// The screen where the panel was opened from the keyboard. `nil` if it was opened under the icon.
    private(set) var centerScreen: NSScreen?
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
        // The spare window would build the changed rows only when it opens.
        model.onHistoryChange = { [weak self] in if self?.spare != nil { self?.prepareSpare() } }
        model.onChooseApplication = { [weak self] in self?.chooseApplication() }
    }

    /// The size of the panel on a screen with this visible area.
    static func size(on visible: NSSize) -> NSSize {
        // 16 pt to the lower edge plus about 14 pt for the popover arrow.
        NSSize(width: min(size.width, max(minimumWidth, visible.width - margins)), height: min(size.height, visible.height - 30))
    }

    var isShown: Bool { popover.isShown || center != nil }
    private var window: NSWindow? { center ?? popover.contentViewController?.view.window }

    func toggle(from button: NSStatusBarButton) {
        if isShown { return close(returningFocus: true) }
        // This very click has already closed the panel as a click outside it.
        if let closingClick, closingClick == NSApp.currentEvent?.timestamp {
            self.closingClick = nil
            return
        }
        Task { await show(from: button) }
    }

    func show(from button: NSStatusBarButton, afterPreparing setUp: () async -> Void = {}) async {
        guard !isShown, !isOpening else { return }
        isOpening = true
        defer { isOpening = false }
        rememberPreviousApp()
        dropSpare()
        centerScreen = nil
        let size = await prepare(on: button.window?.screen)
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

    // MARK: In the middle of the screen

    func toggleInCenter() {
        guard !isOpening, !isChoosingApplication else { return }
        if isShown { return close(returningFocus: true) }
        Task { await showInCenter() }
    }

    func showInCenter() async {
        guard !isShown, !isOpening else { return }
        isOpening = true
        defer { isOpening = false }
        rememberPreviousApp()
        guard let screen = ActiveScreen.current(for: previousApp?.processIdentifier) else { return }
        centerScreen = screen
        let size = await prepare(on: screen)

        let panel = spare ?? CenterPanel(size: size, content: PanelView(model: model))
        dropSpare(closing: false)
        panel.place(size, on: screen)
        center = panel
        applyTheme()
        let animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = animates ? 0 : 1
        panel.makeKeyAndOrderFront(nil)
        // Not earlier: the keyboard can go away and come back while the window is being shown.
        // The panel would count as closed then, but stay on the screen.
        panel.delegate = self
        if animates { appear(panel) }
        startKeyMonitor()
        startClock()
        // Clicks in other apps. Those in the panel itself do not come here.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.closingClick = event.timestamp
                self?.close(returningFocus: false)
            }
        }
    }

    /// Only one panel is alive at a time, so the spare one is made after the other is closed.
    func prepareSpare(after delay: Duration = .milliseconds(500)) {
        spareTask?.cancel()
        spareTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, !isShown, !isOpening, model.settings.opensByShortcut else { return }
            spare?.close()
            let panel = CenterPanel(size: Self.size, content: PanelView(model: model))
            // Another theme at the opening would draw everything again.
            panel.appearance = model.settings.theme.appearance
            panel.layOut()
            spare = panel
        }
    }

    private func dropSpare(closing: Bool = true) {
        spareTask?.cancel()
        if closing { spare?.close() }
        spare = nil
    }

    private func appear(_ panel: NSPanel) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.1
            panel.animator().alphaValue = 1
        }
    }

    private func closeCenter() {
        guard let panel = center else { return }
        center = nil
        panel.delegate = nil
        panel.orderOut(nil)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        didClose()
        // SwiftUI may still handle the event that closed the panel.
        DispatchQueue.main.async { panel.close() }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === center, !isChoosingApplication else { return }
        close(returningFocus: false)
    }

    // MARK: Both windows

    /// Activation may make Torbyna itself the active app, so the previous one is remembered first.
    private func rememberPreviousApp() {
        let front = NSWorkspace.shared.frontmostApplication
        guard front != .current else { return }
        previousApp = front
        pasteTarget = front.map { PasteTarget(pid: $0.processIdentifier, window: PasteTarget.focusedWindow(of: $0.processIdentifier)) }
    }

    private func prepare(on screen: NSScreen?) async -> NSSize {
        let isTerminal = forcesTerminalTarget || Self.terminalBundleIDs.contains(previousApp?.bundleIdentifier ?? "")
        let size = Self.size(on: screen?.visibleFrame.size ?? Self.size)
        await model.prepareForOpening(targetIsTerminal: isTerminal, isNarrow: size.width < Self.size.width)
        return size
    }

    func close(returningFocus: Bool) {
        if center != nil {
            closeCenter()
            // Usually the previous app stayed active and gets the keyboard back by itself.
            if returningFocus, NSApp.isActive { returnFocus() }
            return
        }
        guard popover.isShown else { return }
        popover.performClose(nil)
        if returningFocus { returnFocus() }
    }

    func applyTheme() {
        popover.appearance = model.settings.theme.appearance
        center?.appearance = model.settings.theme.appearance
    }

    private func didClose() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        clock?.cancel()
        model.panelClosed()
        model.stopRecordingShortcut()
        model.stopCountingSizes()
        prepareSpare()
        Task {
            await model.finishDeletion()
            await model.saveDrafts()
        }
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
        onVisibilityChange(false)
        didClose()
    }

    func popoverDidClose(_ notification: Notification) {
        // The next opening makes a new one. The old one would follow the model together with the spare window.
        if !popover.isShown { popover.contentViewController = nil }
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
        guard let window, event.window === window else { return false }
        if model.isRecordingShortcut {
            model.recordShortcut(Shortcut(keyCode: event.keyCode, modifiers: event.modifierFlags))
            return true
        }
        // Unfinished input method composition belongs to the field.
        if (window.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let typed = event.characters ?? ""
        guard let command = PanelKeyMap.command(for: event, place: model.keyPlace) else {
            // The field takes this key itself, so input methods work too.
            if PanelKeyMap.startsSearch(typed, event.modifierFlags, place: model.keyPlace) {
                model.focus = .search
                SearchField.takeKeys(in: window)
            }
            return false
        }
        // A letter leaves the row of styles and goes on into the text.
        if model.performNow(command) { return command != .leaveStyles || !PanelKeyMap.isTyping(typed, event.modifierFlags) }
        perform(command)
        return true
    }

    private func perform(_ command: PanelCommand) {
        Task {
            // The key before it may have closed the panel.
            guard keyMonitor != nil else { return }
            await model.perform(command)
            if command == .focusSearch {
                // The field receives focus on the next run loop pass.
                DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
            }
        }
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
        isChoosingApplication = true
        // The panel from the keyboard leaves another app active, and the list of apps would open behind its windows.
        if center != nil { NSApp.activate(ignoringOtherApps: true) }
        defer {
            popover.behavior = .transient
            isChoosingApplication = false
            window?.makeKey()
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(filePath: "/Applications")
        let check = ApplicationCheck(l10n: model.l10n)
        panel.delegate = check
        guard withExtendedLifetime(check, { panel.runModal() }) == .OK, let url = panel.url else { return nil }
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

/// macOS shows the error over the list of apps, and another one can be chosen at once.
final class ApplicationCheck: NSObject, NSOpenSavePanelDelegate {
    private let l10n: L10n

    init(l10n: L10n) { self.l10n = l10n }

    func panel(_ sender: Any, validate url: URL) throws {
        guard Bundle(url: url)?.bundleIdentifier == nil else { return }
        throw CocoaError(.fileReadCorruptFile, userInfo: [
            NSLocalizedDescriptionKey: l10n("This app can’t be added."),
            NSLocalizedRecoverySuggestionErrorKey: l10n("It has no identifier, so its copies can’t be told apart."),
        ])
    }
}
