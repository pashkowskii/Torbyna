import Foundation
import Testing

@testable import TorbynaCore

struct SelectionTests {
    let list = summaries(makeItem("p", pinnedMinutesAgo: 1), makeItem("a"), makeItem("b"))

    @Test func initialSelection() {
        #expect(SelectionRules.initial(in: list, isSearching: false) == list[1].id)
        #expect(SelectionRules.initial(in: list, isSearching: true) == list[0].id)
        #expect(SelectionRules.initial(in: [list[0]], isSearching: false) == list[0].id)
        #expect(SelectionRules.initial(in: [], isSearching: false) == nil)
    }

    @Test func arrowsStopAtEdges() {
        #expect(SelectionRules.moved(from: list[1].id, by: 1, in: list) == list[2].id)
        #expect(SelectionRules.moved(from: list[2].id, by: 1, in: list) == list[2].id)
        #expect(SelectionRules.moved(from: list[0].id, by: -1, in: list) == list[0].id)
        #expect(SelectionRules.moved(from: nil, by: 1, in: list) == list[0].id)
        #expect(SelectionRules.moved(from: nil, by: 1, in: []) == nil)
    }

    @Test func deletionPicksNextThenPrevious() {
        #expect(SelectionRules.afterRemoving([list[1].id], from: list) == list[2].id)
        #expect(SelectionRules.afterRemoving([list[2].id], from: list) == list[1].id)
        #expect(SelectionRules.afterRemoving([list[0].id], from: [list[0]]) == nil)
    }

    @Test func numberShortcuts() {
        #expect(SelectionRules.item(forShortcut: 1, in: list) == list[0].id)
        #expect(SelectionRules.item(forShortcut: 4, in: list) == nil)
        #expect(SelectionRules.item(forShortcut: 0, in: list) == nil)
    }
}

struct SectionTests {
    @Test func groupsByDay() {
        let items = summaries(
            makeItem("p", minutesAgo: 5000, pinnedMinutesAgo: 1),
            makeItem("today", minutesAgo: 719),
            makeItem("yesterday", minutesAgo: 721),
            makeItem("old", minutesAgo: 3 * 1440)
        )
        let titles = ClipSection.split(items, now: noon, calendar: kyiv).map(\.title)
        let oldDay = kyiv.date(from: DateComponents(year: 2026, month: 12, day: 19))!
        #expect(titles == [.pinned, .today, .yesterday, .day(oldDay)])
    }

    @Test func timeLabels() {
        func label(_ minutes: Double, pinned: Bool = false) -> ClipTimeLabel {
            let item = ClipSummary(makeItem("x", minutesAgo: minutes, pinnedMinutesAgo: pinned ? 0 : nil))
            return .make(for: item, now: noon, calendar: kyiv)
        }
        #expect(label(-5) == .justNow)
        #expect(label(0.5) == .justNow)
        #expect(label(8) == .minutes(8))
        #expect(label(90) == .clock(noon.addingTimeInterval(-90 * 60)))
        #expect(label(90, pinned: true) == .hours(1))
        #expect(label(3 * 1440, pinned: true) == .days(3))
    }
}

struct PanelRulesTests {
    @Test func escapeOrder() {
        // Everything is open at once: every press closes the topmost thing.
        var open = (
            question: true, editor: true, settings: true, picker: true, image: true, line: true, find: true, whole: true, editing: true,
            calendar: true
        )
        func action() -> EscapeAction {
            .resolve(
                hasQuestion: open.question,
                hasEditor: open.editor,
                hasSettings: open.settings,
                hasPicker: open.picker,
                hasImage: open.image,
                hasLine: open.line,
                hasFind: open.find,
                hasWholePanel: open.whole,
                isEditing: open.editing,
                hasCalendar: open.calendar,
                queryText: "deal"
            )
        }
        #expect(action() == .cancelQuestion)
        open.question = false
        #expect(action() == .closeEditor)
        open.editor = false
        #expect(action() == .closeSettings)
        open.settings = false
        #expect(action() == .closePicker)
        open.picker = false
        #expect(action() == .closeImage)
        open.image = false
        #expect(action() == .forgetLine)
        open.line = false
        #expect(action() == .closeFind)
        open.find = false
        #expect(action() == .closeWholePanel)
        open.whole = false
        #expect(action() == .leaveText)
        open.editing = false
        #expect(action() == .closeCalendar)
        open.calendar = false
        #expect(action() == .clearQuery)
        #expect(EscapeAction.resolve(queryText: "") == .close)
    }

    @Test func settingsSectionsStopAtTheEnds() {
        #expect(SettingsSection.general.moved(by: 1) == .history && SettingsSection.general.moved(by: -1) == .general)
        #expect(SettingsSection.organizer.moved(by: 1) == .organizer && SettingsSection.organizer.moved(by: -1) == .privacy)
    }

    @Test func terminalOnlyCopies() {
        #expect(PrimaryAction.resolve(autoPaste: true, targetIsTerminal: false) == .paste)
        #expect(PrimaryAction.resolve(autoPaste: true, targetIsTerminal: true) == .copy)
        #expect(PrimaryAction.resolve(autoPaste: false, targetIsTerminal: false) == .copy)
    }

    @Test func contentStates() {
        let empty = ClipList(items: [], historyIsEmpty: true)
        let none = ClipList(items: [], historyIsEmpty: false)
        let some = ClipList(items: summaries(makeItem("a")), historyIsEmpty: false)
        func content(_ list: ClipList, _ query: ClipQuery = ClipQuery(), _ state: RecordingState = .on, denied: Bool = false)
            -> PanelContent
        {
            .resolve(recording: state, accessDenied: denied, list: list, query: query)
        }
        #expect(content(some, ClipQuery(), .neverEnabled, denied: true) == .firstRun)
        #expect(PanelContent.resolve(recording: .on, openFailed: true, accessDenied: true, list: empty, query: ClipQuery()) == .openFailed)
        #expect(content(some, denied: true) == .accessDenied)
        #expect(content(empty, ClipQuery(text: "x")) == .emptyHistory)
        #expect(content(none, ClipQuery(text: "x")) == .noMatches(canClearQuery: true, canResetFilter: false))
        #expect(content(none, ClipQuery(filter: .pinned)) == .noMatches(canClearQuery: false, canResetFilter: true))
        #expect(content(some) == .list)
    }

    @Test func banners() {
        #expect(PanelContent.banners(recording: .on, diskError: false).isEmpty)
        #expect(PanelContent.banners(recording: .off, diskError: false) == [.recordingOff])
        #expect(PanelContent.banners(recording: .paused(until: nil), diskError: true) == [.diskError, .paused(until: nil)])
        #expect(PanelContent.banners(recording: .on, diskError: false, accessDenied: true) == [.accessDenied])
        #expect(PanelContent.banners(recording: .off, diskError: false, accessDenied: true) == [.recordingOff])
    }

    @Test func pauseEnd() {
        #expect(PauseOption.fifteenMinutes.end(from: noon) == noon.addingTimeInterval(900))
        #expect(PauseOption.oneHour.end(from: noon) == noon.addingTimeInterval(3600))
        #expect(PauseOption.untilResumed.end(from: noon) == nil)
    }

    @Test func typeOptionsAreCompleteAndUnique() {
        #expect(ClipType.allOptions.count == ClipLanguage.allCases.count + 8)
        #expect(Set(ClipType.allOptions).count == ClipType.allOptions.count)
        #expect(Set(ClipType.allOptions.map(\.kind)) == Set(ClipKind.allCases).subtracting([.image, .file]))
        #expect(Set(ClipType.allOptions.compactMap(\.language)) == Set(ClipLanguage.allCases))
    }
}
