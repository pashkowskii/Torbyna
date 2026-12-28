import Foundation
import Testing
import os

@testable import TorbynaCore

/// For the suites that read images: the tests run on the same threads as the reading in the app.
struct ReadingImages: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await withTaskExecutorPreference(ReadingThreads.shared) { try await function() }
    }
}

extension Trait where Self == ReadingImages {
    static var readsImages: Self { Self() }
}

struct ReadingThreadsTests {
    /// Every task waits until all of them have started. The shared threads would not be enough for that.
    @Test func waitingTasksDoNotStopEachOther() async {
        let count = ProcessInfo.processInfo.activeProcessorCount * 2
        let started = OSAllocatedUnfairLock(initialState: 0)
        let met = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<count {
                group.addTask(executorPreference: ReadingThreads.shared) {
                    started.withLock { $0 += 1 }
                    for _ in 0..<1_000 where started.withLock({ $0 }) < count { usleep(10_000) }
                    return started.withLock { $0 } == count
                }
            }
            return await group.reduce(true) { $0 && $1 }
        }
        #expect(met)
    }
}
