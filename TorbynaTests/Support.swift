import Foundation
import Testing

/// The name of made-up settings that live in the temporary folder, not among the settings of the user.
func temporarySuite() -> String { FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)").path }

/// Limits of speed are for one test on its own. Other tests run at the same time, and the machines of CI are slower.
func allowed(_ limit: Duration) -> Duration { limit * (ProcessInfo.processInfo.environment["CI"] == nil ? 3 : 15) }

/// A pause for the views to settle. The tests share the main thread, and a busy one can hold the layout and the focus for longer than any fixed time.
/// Therefore it also waits until the thread answers in time twice in a row.
@MainActor func settle(_ time: Duration = .milliseconds(150)) async throws {
    try await Task.sleep(for: time)
    var answers = 0
    let start = ContinuousClock.now
    while answers < 2, ContinuousClock.now - start < .seconds(10) {
        let asked = ContinuousClock.now
        try await Task.sleep(for: .milliseconds(20))
        answers = ContinuousClock.now - asked < .milliseconds(60) ? answers + 1 : 0
    }
}

/// SwiftUI makes a view a moment after the model changes, so the view is waited for.
@MainActor func found<View>(_ find: () throws -> View?, location: SourceLocation = #_sourceLocation) async throws -> View {
    for _ in 0..<100 {
        if let view = try find() { return view }
        try await Task.sleep(for: .milliseconds(50))
    }
    return try #require(try find(), sourceLocation: location)
}
