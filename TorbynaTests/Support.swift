import Foundation

/// The name of made-up settings that live in the temporary folder, not among the settings of the user.
func temporarySuite() -> String { FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)").path }

/// Limits of speed are for one test on its own. Other tests run at the same time, and the machines of CI are slower.
func allowed(_ limit: Duration) -> Duration { limit * (ProcessInfo.processInfo.environment["CI"] == nil ? 3 : 15) }
