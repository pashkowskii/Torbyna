import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// What VoiceOver reads and when it speaks by itself. One by one, because the panels share the switch for screen readers.
@MainActor @Suite(.serialized)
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
            window = NSWindow(
                contentRect: NSRect(x: -3000, y: 0, width: 880, height: 560),
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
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

        /// The way of a screen reader. Its method is deprecated and has no replacement, so it is called by its name.
        private static func read(_ isOn: Bool) {
            let method = NSSelectorFromString("accessibilitySetValue:forAttribute:")
            NSApp.perform(method, with: isOn as NSNumber, with: "AXEnhancedUserInterface")
        }

        /// All the texts, also of the views without a name.
        var texts: [String] { elements.map { $0.label + $0.value } }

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
        let role, label, value, help: String
        let actions: [String]

        init(_ element: NSObject) {
            func text(_ key: String) -> String { element.value(forKey: key) as? String ?? "" }
            (role, label, value, help) = (
                text("accessibilityRole"), text("accessibilityLabel"), text("accessibilityValue"), text("accessibilityHelp")
            )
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

    @Test func namesHaveNoSignsOfKeys() async throws {
        let panel = try await Panel([text("tulips"), text("roses", isPinned: true)])
        defer { panel.close() }
        await panel.model.perform(.delete)
        for name in ["Copy", "Undo", "Pause Recording"] { #expect(try await panel.element(name).role == "AXButton") }
        panel.model.showRecording(.off)
        _ = try await panel.element("Resume Recording")
        #expect(!panel.elements.contains { $0.label.contains { "↵⌘⇧⌃".contains($0) } })
    }

    @Test func rowsTellWhatIsPinned() async throws {
        let panel = try await Panel([text("tulips"), text("roses", isPinned: true)])
        defer { panel.close() }
        let pinned = try await panel.element("Pinned item, Text, roses, 1 min ago")
        let usual = try await panel.element("Text, tulips, 1 min ago")
        for row in [pinned, usual] { #expect(row.actions.contains("Tags") && row.actions.contains("Edit on the Whole Panel")) }
    }

    @Test func imageTellsThatItCanBeEnlarged() async throws {
        let panel = try await Panel([text("tulips")])
        defer { panel.close() }
        let context = try #require(
            CGContext(
                data: nil,
                width: 200,
                height: 120,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let image = try #require(context.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        let added = try await panel.model.repository?.add(ClipCapture(.image(png), date: Date()), limits: .unlimited)
        let id = try #require(added)
        await panel.model.historyChanged()
        panel.model.select(id)
        _ = try await found { panel.elements.first { $0.label == "Item content" && $0.help == "Enlarge" } }
    }

    @Test func emptyPlacesTellWhatToDo() async throws {
        let panel = try await Panel([])
        defer { panel.close() }
        let model = panel.model
        let invitation = "Copy something with ⌘C. It will appear here."
        let older = "Older items are still available."
        _ = try await found { panel.texts.first { $0 == invitation } }
        model.showRecording(.paused(until: nil))
        _ = try await found { panel.texts.first { $0 == "Nothing here yet" } }
        #expect(!panel.texts.contains(invitation) && !panel.texts.contains { $0.contains(older) })

        let tag = ClipTag(name: "garden", color: .green)
        let repository = try DatabaseClipRepository.temporary([text("tulips")])
        try await repository.saveTag(tag)
        await model.replaceRepository(repository)
        _ = try await found { panel.texts.first { $0.contains(older) } }
        for (filter, hint) in [(ClipFilter.pinned, "Pin an item with ⌘P."), (.tag(tag.id), "Put this tag on an item with ⌘T.")] {
            await model.apply(filter)
            _ = try await found { panel.texts.first { $0 == hint } }
            await model.search("nothing like this")
            _ = try await found { panel.texts.first { $0 == "No matches found" } }
            #expect(!panel.texts.contains(hint))
            await model.search("")
        }
    }

    @Test func daysToComeAreNotButtons() async throws {
        let panel = try await Panel([text("tulips")])
        defer { panel.close() }
        let model = panel.model
        await model.perform(.toggleCalendar)
        let days = (-1...1).compactMap { model.calendar.date(byAdding: .day, value: $0, to: model.today) }.filter {
            model.calendar.month(of: $0) == model.month
        }
        for day in days {
            let date = model.l10n.date(day, now: model.now, calendar: model.calendar)
            let cell = try await found { panel.elements.first { $0.label.hasPrefix(date) } }
            #expect(
                day > model.today
                    ? cell.role != "AXButton" && cell.label == date : cell.role == "AXButton" && cell.label.hasPrefix(date + ", "),
                "\(cell)"
            )
        }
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
