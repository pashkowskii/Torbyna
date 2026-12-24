import AppKit
import SwiftUI

/// A hint for 2 seconds, under the icon or in the middle of the screen. It takes no focus and catches no clicks.
@MainActor
final class CopyHintController {
    private final class HintPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(under button: NSStatusBarButton, _ hint: PanelModel.CopyHint = .copied, l10n: L10n, appearance: NSAppearance?) {
        guard let window = button.window, let screen = window.screen else { return }
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 0)
        show(hint, l10n, appearance) { size in
            NSPoint(x: min(max(icon.midX - size.width / 2, bounds.minX), bounds.maxX - size.width), y: icon.minY - 10 - size.height)
        }
    }

    func show(on screen: NSScreen, _ hint: PanelModel.CopyHint = .copied, l10n: L10n, appearance: NSAppearance?) {
        show(hint, l10n, appearance) { CenterPanel.frame($0, in: screen.visibleFrame).origin }
    }

    private func show(_ hint: PanelModel.CopyHint, _ l10n: L10n, _ appearance: NSAppearance?, at origin: (NSSize) -> NSPoint) {
        hide()
        let content = NSHostingView(rootView: HintView(hint: hint).environment(\.locale, l10n.locale))
        let size = content.fittingSize
        let panel = HintPanel(
            contentRect: NSRect(origin: origin(size), size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.contentView = content
        panel.appearance = appearance
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.panel = panel

        let animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = animates ? 0 : 1
        panel.orderFrontRegardless()
        if animates { fade(panel, to: 1) }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: l10n(hint.text),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])

        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            if animates {
                self?.fade(panel, to: 0)
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        panel?.close()
        panel = nil
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = alpha
        }
    }
}

/// The hint is a window of its own, so it has its own glass.
private struct HintBackground: ViewModifier {
    @Environment(\.isGlass) private var isGlass

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if isGlass, #available(macOS 26, *) {
            // The text is above the glass, not in it: over a light window the glass would turn a dark hint into a light one.
            content.background(Theme.background, in: .capsule).background { Color.clear.glassEffect(.regular, in: .capsule) }
        } else {
            solid(content)
        }
        #else
        solid(content)
        #endif
    }

    private func solid(_ content: Content) -> some View {
        content.background(Theme.background, in: .capsule).overlay { Capsule().strokeBorder(Theme.line) }
    }
}

extension PanelModel.CopyHint {
    var text: LocalizedStringResource { self == .markdown ? "Copied as Markdown. Press ⌘V where you need it" : "Copied. Press ⌘V where you need it" }
}

struct HintView: View {
    var hint = PanelModel.CopyHint.copied

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
            Text(hint.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .modifier(HintBackground())
        .fixedSize()
        .readingGlass()
    }
}
