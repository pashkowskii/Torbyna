import Dispatch

/// Threads for reading images and files. On the shared ones Vision could wait for itself forever.
public final class ReadingThreads: TaskExecutor {
    public static let shared = ReadingThreads()

    private let queue = DispatchQueue(label: "ReadingThreads", qos: .utility, attributes: .concurrent)

    private init() {}

    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
