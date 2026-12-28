import AppKit
import SwiftUI
import Testing
import TorbynaCore

@testable import Torbyna

/// The calendar, the type picker and the menus on top of the preview.
@MainActor
struct OverlayTests {
    private func makeModel() async -> PanelModel {
        let now = Date()
        let items = [
            ClipItem(content: .text("func a()"), type: .code(.go), lastCopiedAt: now - 10),
            ClipItem(content: .text("const b = 1"), type: .code(nil), lastCopiedAt: now - 20),
            ClipItem(content: .text("a note"), type: ClipType(.text), lastCopiedAt: now - 30),
            ClipItem(content: .text("func old()"), type: .code(.go), lastCopiedAt: now - 3 * 86_400)
        ]
        // swiftlint:disable:next force_try
        let model = PanelModel(repository: try! DatabaseClipRepository.temporary(items), recording: .on)
        await model.prepareForOpening(targetIsTerminal: false)
        return model
    }

    private func type(_ model: PanelModel, _ index: Int = 0) -> ClipType { model.list.items[index].type }
    private func openPicker(_ model: PanelModel) async throws { await model.openPicker(try #require(model.selection)) }

    // MARK: Type picker

    @Test func keyboardChoosesType() async throws {
        let model = await makeModel()
        try await openPicker(model)
        #expect(model.keyPlace == .picker && model.focus == .picker && model.picker?.highlighted == .type(.code(.go)))
        model.searchType("yml")
        #expect(model.picker?.highlighted == .type(.code(.yaml)))
        model.searchType("script")
        let options = try #require(model.picker?.options)
        #expect(options.count > 1 && model.picker?.highlighted == .type(options[0]))
        await model.perform(.moveType(1))
        await model.perform(.chooseType)
        #expect(model.picker == nil && type(model) == options[1] && model.focus == .search)

        // Clearing the search goes back to the current type.
        try await openPicker(model)
        model.searchType("json")
        model.searchType("")
        #expect(model.picker?.highlighted == .type(options[1]))
        // Tab reaches the button under the list.
        await model.perform(.focusNext)
        #expect(model.picker?.highlighted == .automatic)
        await model.perform(.focusPrevious)
        #expect(model.picker?.highlighted == .type(options[1]))
        await model.perform(.focusNext)
        await model.perform(.chooseType)
        let item = try await model.repository?.item(try #require(model.selection))
        #expect(model.picker == nil && item?.isManual == false)
    }

    @Test func edgesOfTypePicker() async throws {
        let model = await makeModel()
        try await openPicker(model)
        for _ in 0..<200 { await model.perform(.moveType(-1)) }
        #expect(model.picker?.highlighted == model.picker?.options.first.map { .type($0) })
        for _ in 0..<200 { await model.perform(.moveType(1)) }
        #expect(model.picker?.highlighted == .automatic)
        // Nothing is found, so Enter does nothing.
        model.searchType("no such type")
        #expect(model.picker?.options.isEmpty == true && model.picker?.highlighted == nil)
        await model.perform(.chooseType)
        #expect(model.picker != nil)
        await model.perform(.moveType(1))
        #expect(model.picker?.highlighted == .automatic)
    }

    @Test func sameTypeOnlyClosesPicker() async throws {
        let model = await makeModel()
        let id = try #require(model.selection)
        try await openPicker(model)
        await model.perform(.chooseType)
        #expect(model.picker == nil && model.focus == .search)
        #expect(try await model.repository?.item(id).isManual == false)
    }

    @Test func pickerBelongsToItsItem() async throws {
        let model = await makeModel()
        let id = try #require(model.selection)
        try await openPicker(model)
        // A new copy in the background does not close it.
        try await model.repository?.add(ClipCapture(.text("one more")), limits: .unlimited)
        await model.historyChanged()
        #expect(model.picker?.itemID == id)
        try await model.repository?.delete(id)
        await model.historyChanged()
        #expect(model.picker == nil && model.focus == .search)

        let file = try await model.repository?.add(ClipCapture(.files([URL(filePath: "/made-up/a.txt")])), limits: .unlimited)
        await model.historyChanged()
        await model.openPicker(try #require(file))
        #expect(model.picker == nil)
    }

    // MARK: Focus

    @Test func focusReturnsToWhereItWas() async throws {
        let model = await makeModel()
        for focus in [PanelFocus.search, .sections, .list, .preview, .text] {
            model.focus = focus
            try await openPicker(model)
            await model.perform(.escape)
            #expect(model.picker == nil && model.focus == focus)

            await model.perform(.toggleCalendar)
            #expect(model.focus == .calendar)
            await model.perform(.toggleCalendar)
            #expect(!model.isCalendarOpen && model.focus == focus)

            await model.perform(.openSettings)
            await model.perform(.escape)
            #expect(model.settingsSection == nil && model.focus == focus)
        }
    }

    @Test func focusNeverReturnsToTextOfAnotherItem() async {
        let model = await makeModel()
        await model.perform(.edit)
        #expect(model.focus == .text)
        // A click does not leave the cursor in the text under the calendar.
        await model.toggleCalendar()
        #expect(model.focus == .calendar)
        await model.chooseDay(Calendar.current.day(model.today, offset: -3))
        #expect(model.list.items.count == 1)
        await model.perform(.escape)
        #expect(model.focus == .list)
    }

    @Test func onlyOneIsOpen() async throws {
        let model = await makeModel()
        model.focus = .list
        await model.perform(.toggleCalendar)
        try await openPicker(model)
        #expect(!model.isCalendarOpen && model.picker != nil)
        await model.perform(.toggleCalendar)
        #expect(model.isCalendarOpen && model.picker == nil)
        await model.perform(.escape)
        #expect(model.focus == .list)
        try await openPicker(model)
        await model.perform(.focusSearch)
        #expect(model.picker == nil && model.focus == .search)
        try await openPicker(model)
        await model.perform(.openSettings)
        #expect(model.picker == nil && model.settingsSection == .general)
    }

    @Test func escapeClosesOneThingAtATime() async throws {
        let model = await makeModel()
        var closed = 0
        model.onClose = { closed += 1 }
        await model.search("func")
        await model.perform(.edit)
        try await openPicker(model)
        await model.perform(.escape)
        #expect(model.picker == nil && model.focus == .text)
        await model.perform(.escape)
        #expect(model.focus == .list && model.query.text == "func")
        await model.perform(.toggleCalendar)
        await model.perform(.openSettings)
        await model.perform(.escape)
        #expect(model.settingsSection == nil && model.isCalendarOpen && model.focus == .calendar)
        await model.perform(.escape)
        #expect(!model.isCalendarOpen && model.query.text == "func")
        await model.perform(.escape)
        #expect(model.query.text.isEmpty && closed == 0)
        await model.perform(.escape)
        #expect(closed == 1)
    }

    @Test func calendarClosesWithTheLastItem() async {
        let model = await makeModel()
        await model.perform(.toggleCalendar)
        await model.clearHistory(includingKept: true)
        #expect(model.content == .emptyHistory && !model.isCalendarOpen)
    }

    // MARK: Menus

    @Test func languagesHaveNumbers() async {
        let model = await makeModel()
        await model.waitForCounts()
        #expect(model.count(of: .go) == 2 && model.count(of: nil) == 1 && model.count(of: .ruby) == 0)
        await model.choose(.today)
        await model.search("func")
        await model.waitForCounts()
        #expect(model.count(of: .go) == 1 && model.count(of: nil) == 0)

        let menu = ActionMenu().add("Go", count: 2, image: ClipPresentation(.code(.go)).menuImage) {}.add("Ruby") {}
        #expect(menu.items[0].badge != nil && menu.items[0].image != nil && menu.items[1].badge == nil)
        // Every sign can be drawn.
        for type in ClipType.allOptions { #expect(ClipPresentation(type).menuImage != nil) }
    }

    /// A row moves to another group when its item is pinned, and must not keep the old data there.
    @Test func rowFollowsItsItemToAnotherGroup() async throws {
        let model = await makeModel()
        model.settings.language = .english
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 880, height: 560),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: PanelView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        func catchers(_ view: NSView) -> [RightClickCatcher.CatcherView] {
            (view as? RightClickCatcher.CatcherView).map { [$0] } ?? view.subviews.flatMap(catchers)
        }
        /// The items whose menu offers "Unpin".
        func unpinnable() -> Set<UUID> {
            Set(catchers(host).compactMap { row in row.makeMenu?().items.contains { $0.title == "Unpin" } == true ? model.selection : nil })
        }
        func waitFor(_ expected: Set<UUID>) async throws -> Bool {
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(50))
                if catchers(host).count == model.list.items.count, unpinnable() == expected { return true }
            }
            return false
        }
        let ids = model.list.items.map(\.id)
        #expect(try await waitFor([]))
        await model.togglePin(ids[2])
        #expect(try await waitFor([ids[2]]))
        await model.togglePin(ids[0])
        #expect(try await waitFor([ids[0], ids[2]]))
        await model.togglePin(ids[2])
        #expect(try await waitFor([ids[0]]))
    }

    @Test func tagsOpenForTheSelectedItem() async {
        let model = await makeModel()
        var opened: [UUID?] = []
        model.onOpenTags = { opened.append(model.shown?.item.id) }
        await model.perform(.move(1))
        await model.perform(.openTags)
        #expect(opened == [model.selection] && model.focus == .search)
        await model.search("missing")
        await model.perform(.openTags)
        #expect(opened.count == 1)
    }
}
