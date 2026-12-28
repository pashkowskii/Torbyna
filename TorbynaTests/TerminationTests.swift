import Foundation
import Testing

@testable import Torbyna

@MainActor
struct TerminationTests {
    @Test func signalQuitsTheAppButStopsItsShortProcesses() async throws {
        var quits = 0
        let source = AppDelegate.onTermination { quits += 1 }
        defer {
            source.cancel()
            signal(SIGTERM, SIG_DFL)
        }
        kill(getpid(), SIGTERM)
        for _ in 0..<100 where quits == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(quits == 1)

        // It waits for its input and would end by itself only after 20 s.
        let process = Process()
        let input = Pipe()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [SyntaxHighlighter.argument, "20"]
        process.standardInput = input
        try process.run()
        try await Task.sleep(for: .milliseconds(300))
        process.terminate()
        for _ in 0..<250 where process.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!process.isRunning)
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        #expect(process.terminationReason == .uncaughtSignal && process.terminationStatus == SIGTERM)
    }
}
