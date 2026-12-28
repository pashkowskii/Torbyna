import AppKit
import SwiftUI
import Testing
import TorbynaCore
@testable import Torbyna

/// What VoiceOver reads and when it speaks by itself.
@MainActor
struct AccessibilityTests {
    /// The panel in a window outside the screen
    @MainActor final class Panel {
        let model: PanelModel
        let window: NSWindow

        init(_ items: [ClipItem]) async throws {
            // SwiftUI makes the elements only for those who read them.
            Self.read(true)
            model = PanelModel(repository: try DatabaseClipRepository.temporary(items), recording: .on)
            model.settings.language = .english
            model.pasteboard = .withUniqueName()
            await model.prepareForOpening(targetIsTerminal: false)
            window = NSWindow(contentRect: NSRect(x: -3000, y: 0, width: 880, height: 560), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: PanelView(model: model, hasGlass: false))
            window.orderFrontRegardless()
            await model.waitForPreview()
            try await settle()
        }

        func close() {
            window.close()
            Self.read(false)
        }

        private static func read(_ isOn: Bool) { NSApp.accessibilitySetValue(isOn, forAttribute: .init(rawValue: "AXEnhancedUserInterface")) }

        var elements: [Element] {
            func all(_ element: Any) -> [Element] {
                guard let element = element as? NSObject else { return [] }
                return [Element(element)] + (element.value(forKey: "accessibilityChildren") as? [Any] ?? []).flatMap(all)
            }
            return window.contentView.map(all) ?? []
        }

        func element(_ label: String) async throws -> Element { try await found { elements.first { $0.label == label } } }
    }

    @MainActor struct Element {
        let role, label, help: String
        let actions: [String]

        init(_ element: NSObject) {
            func text(_ key: String) -> String { element.value(forKey: key) as? String ?? "" }
            (role, label, help) = (text("accessibilityRole"), text("accessibilityLabel"), text("accessibilityHelp"))
            actions = (element.value(forKey: "accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? []).map(\.name)
        }
    }

    private func text(_ text: String, isPinned: Bool = false, minutes: Double = 1) -> ClipItem {
        ClipItem(content: .text(text), type: ClipType(.text), lastCopiedAt: Date() - minutes * 60, pinnedAt: isPinned ? Date() : nil)
    }

    /// The keyboard opens the same menu as a right click.
    @Test func menuOfTheSelectedRow() async throws {
        let panel = try await Panel([text("tulips"), text("roses", isPinned: true)])
        defer { panel.close() }
        func titles() -> [String] { panel.model.selectedRow?.makeMenu?().items.map(\.title) ?? [] }
        #expect(titles().contains("Pin") && !titles().contains("Unpin"))
        await panel.model.perform(.move(-1))
        try await settle()
        #expect(titles().contains("Unpin") && !titles().contains("Pin"))
    }

    /// The list fades out at the bottom of the panel, and the selected row must not.
    @Test func selectedRowIsAboveTheFade() async throws {
        let panel = try await Panel((0..<30).map { text("item \($0)", minutes: 1 + Double($0) / 60) })
        defer { panel.close() }
        for _ in 0..<12 {
            await panel.model.perform(.move(1))
            try await settle()
        }
        let row = try #require(panel.model.selectedRow)
        let list = try #require(row.enclosingScrollView)
        #expect(list.convert(list.bounds, to: nil).minY + 14 <= row.convert(row.bounds, to: nil).minY + 0.5)
    }

    @Test func problemsAreSpoken() async throws {
        let panel = try await Panel([text("tulips")])
        defer { panel.close() }
        var spoken: [String] = []
        let post = Announcement.post
        Announcement.post = { spoken.append($0) }
        defer { Announcement.post = post }
        panel.model.onWrite = { _ in .fileUnavailable }
        await panel.model.perform(.primary)
        try await settle()
        #expect(spoken.contains("File unavailable. It was moved or deleted. The clipboard is unchanged."))
        panel.model.diskError = true
        try await settle()
        #expect(spoken.contains("History wasn’t saved. Couldn’t write to disk. The database is unchanged."))
        panel.model.showRecording(.off)
        try await settle()
        #expect(!spoken.contains { $0.contains("Recording is off") })
    }
}
