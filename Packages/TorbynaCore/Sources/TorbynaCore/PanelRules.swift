import Foundation

/// A screen on top of the list. An empty stack is the list itself.
public enum PanelScreen: Hashable, Sendable {
    case settings
    /// The list of tags and collections.
    case organizer
    /// A new or an existing tag. A new one can be put on the item at once.
    case tagEditor(ClipTag, item: UUID?)
    case collectionEditor(ClipCollection)
}

public enum EscapeAction: Equatable, Sendable {
    case back, closePicker, closeImage, leaveText, closeCalendar, clearQuery, close

    public static func resolve(hasScreen: Bool, hasPicker: Bool = false, hasImage: Bool = false, isEditing: Bool = false, hasCalendar: Bool = false, queryText: String) -> EscapeAction {
        if hasScreen { return .back }
        if hasPicker { return .closePicker }
        if hasImage { return .closeImage }
        if isEditing { return .leaveText }
        if hasCalendar { return .closeCalendar }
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
    /// The chosen item could not be put on the pasteboard.
    case fileUnavailable
    case copyFailed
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

    public static func banners(recording: RecordingState, diskError: Bool) -> [PanelBanner] {
        var banners: [PanelBanner] = diskError ? [.diskError] : []
        switch recording {
        case .paused(let until): banners.append(.paused(until: until))
        case .off: banners.append(.recordingOff)
        case .on, .neverEnabled: break
        }
        return banners
    }
}
