import Dispatch

/// Threads for reading images and files, apart from the few that all Swift tasks share, one for each core.
/// Vision needs a shared thread itself while the caller waits for it: with all of them waiting, none would ever go on.
public final class ReadingThreads: TaskExecutor {
    public static let shared = ReadingThreads()

    private let queue = DispatchQueue(label: "ReadingThreads", qos: .utility, attributes: .concurrent)

    private init() {}

    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
