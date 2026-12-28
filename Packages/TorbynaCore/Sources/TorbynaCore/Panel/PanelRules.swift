import Foundation

public enum SettingsSection: CaseIterable, Sendable {
    case general, history, privacy
    /// Tags and collections.
    case organizer

    /// The next or the previous section, or the same one at the end.
    public func moved(by offset: Int) -> SettingsSection {
        let all = Self.allCases
        let index = all.firstIndex(of: self)! + offset
        return all.indices.contains(index) ? all[index] : self
    }
}

/// An editor on top of the history or the settings.
public enum PanelEditor: Hashable, Sendable {
    /// A new or an existing tag. A new one can be put on items at once.
    case tag(ClipTag, items: [UUID] = [])
    case collection(ClipCollection)
}

/// A question on top of everything else before something is deleted for good.
public enum PanelQuestion: Hashable, Sendable {
    case clearHistory
    case deleteTag(ClipTag)
    case deleteCollection(ClipCollection)
    /// The history has more items than the new limits allow.
    case lowerLimits(RetentionLimits, count: Int)
}

public enum EscapeAction: Equatable, Sendable {
    case cancelQuestion, closeEditor, closeSettings, closeLink, closePicker, closeImage, forgetLine, closeFind, closeWholePanel, leaveText,
        closeCalendar, clearChoice, clearQuery, close

    public static func resolve(
        hasQuestion: Bool = false,
        hasEditor: Bool = false,
        hasSettings: Bool = false,
        hasLink: Bool = false,
        hasPicker: Bool = false,
        hasImage: Bool = false,
        hasLine: Bool = false,
        hasFind: Bool = false,
        hasWholePanel: Bool = false,
        isEditing: Bool = false,
        hasCalendar: Bool = false,
        hasChoice: Bool = false,
        queryText: String
    ) -> EscapeAction {
        if hasQuestion { return .cancelQuestion }
        if hasEditor { return .closeEditor }
        if hasSettings { return .closeSettings }
        if hasLink { return .closeLink }
        if hasPicker { return .closePicker }
        if hasImage { return .closeImage }
        if hasLine { return .forgetLine }
        if hasFind { return .closeFind }
        if hasWholePanel { return .closeWholePanel }
        if isEditing { return .leaveText }
        if hasCalendar { return .closeCalendar }
        if hasChoice { return .clearChoice }
        return queryText.isEmpty ? .close : .clearQuery
    }
}

/// What Enter actually does.
public enum PrimaryAction: Equatable, Sendable {
    case paste, copy

    public static func resolve(autoPaste: Bool, targetIsTerminal: Bool) -> PrimaryAction {
        autoPaste && !targetIsTerminal ? .paste : .copy
    }
}

public enum RecordingState: Equatable, Sendable {
    /// The user has not agreed to recording yet.
    case neverEnabled
    case on
    /// Turned off in settings.
    case off
    /// `nil` means until resumed manually.
    case paused(until: Date?)

    public var isPaused: Bool {
        if case .paused = self { true } else { false }
    }
}

public enum PauseOption: CaseIterable, Sendable {
    case fifteenMinutes, oneHour, untilResumed

    public func end(from now: Date) -> Date? {
        switch self {
        case .fifteenMinutes: now.addingTimeInterval(15 * 60)
        case .oneHour: now.addingTimeInterval(60 * 60)
        case .untilResumed: nil
        }
    }
}

public enum PanelBanner: Hashable, Sendable {
    case diskError
    /// The list could not be read.
    case readFailed
    /// The chosen item could not be put on the pasteboard.
    case fileUnavailable
    /// The original of an image in the history is missing or damaged.
    case imageUnavailable
    case copyFailed
    /// The message on the whole panel was closed.
    case accessDenied
    case paused(until: Date?)
    case recordingOff
}

/// What the main panel screen shows.
public enum PanelContent: Equatable, Sendable {
    case firstRun
    /// The database did not open. An empty list would look like a lost history.
    case openFailed
    case accessDenied
    case emptyHistory
    case noMatches(canClearQuery: Bool, canResetFilter: Bool)
    case list

    public static func resolve(
        recording: RecordingState,
        openFailed: Bool = false,
        accessDenied: Bool,
        list: ClipList,
        query: ClipQuery
    ) -> PanelContent {
        if recording == .neverEnabled { return .firstRun }
        if openFailed { return .openFailed }
        if accessDenied { return .accessDenied }
        if list.historyIsEmpty { return .emptyHistory }
        guard list.items.isEmpty else { return .list }
        return .noMatches(canClearQuery: !query.text.isEmpty, canResetFilter: query.filter != .all || query.dates != nil)
    }

    public static func banners(recording: RecordingState, diskError: Bool, accessDenied: Bool = false) -> [PanelBanner] {
        var banners: [PanelBanner] = diskError ? [.diskError] : []
        // While recording is off the access changes nothing.
        if accessDenied, recording == .on { banners.append(.accessDenied) }
        switch recording {
        case .paused(let until): banners.append(.paused(until: until))
        case .off: banners.append(.recordingOff)
        case .on, .neverEnabled: break
        }
        return banners
    }
}
