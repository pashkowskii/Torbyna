import Foundation

/// Keeps consent, the off switch and the pause after a restart.
public struct RecordingStore {
    private let defaults: UserDefaults
    private static let stateKey = "recordingState"
    private static let pauseEndKey = "recordingPauseEnd"

    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// A temporary pause that has already ended turns into recording.
    public func load(at now: Date = Date()) -> RecordingState {
        switch defaults.string(forKey: Self.stateKey) {
        case "on": return .on
        case "off": return .off
        case "paused":
            guard let end = defaults.object(forKey: Self.pauseEndKey) as? Date else { return .paused(until: nil) }
            return end > now ? .paused(until: end) : .on
        default: return .neverEnabled
        }
    }

    public func save(_ state: RecordingState) {
        let (name, end): (String?, Date?) =
            switch state {
            case .neverEnabled: (nil, nil)
            case .on: ("on", nil)
            case .off: ("off", nil)
            case .paused(let until): ("paused", until)
            }
        // The end goes first: an interrupted save must not turn a temporary pause into recording.
        defaults.set(end, forKey: Self.pauseEndKey)
        defaults.set(name, forKey: Self.stateKey)
    }
}
