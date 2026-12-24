import AppKit
import TorbynaCore

/// Reads the formats of a copied text after the text itself is taken.
///
/// Some apps make their formats only when asked, and slowly. `NSPasteboard` cannot be used from two threads, so waiting for them would stop the panel.
/// Therefore a short process of this same app asks for them. It can be ended at any moment, even while the source app does not answer.
/// The formats pass through a pipe and never touch the disk. If they do not come in time, the item stays without them.
@MainActor
final class FormatReader {
    nonisolated static let argument = "--read-formats"
    /// How many seconds a slow app may take for all its formats.
    static let limit = 10
    /// Some apps write the text first and the formats a moment later. The counter does not change again.
    static let lateTime = Duration.seconds(1)
    private let lateTime: Duration

    let formats: AsyncStream<ClipFormats>
    private let output: AsyncStream<ClipFormats>.Continuation
    private let pasteboard: NSPasteboard
    private let count: Int
    private let limit: Int
    private let start = ContinuousClock.now
    private var types: [NSPasteboard.PasteboardType] = []
    private var process: Process?

    /// Reads only what belongs to this value of the counter.
    init(_ pasteboard: NSPasteboard, count: Int, limit: Int = FormatReader.limit, lateTime: Duration = FormatReader.lateTime) {
        (formats, output) = AsyncStream.makeStream()
        self.pasteboard = pasteboard
        self.count = count
        self.limit = limit
        self.lateTime = lateTime
        check()
    }

    /// Looks for formats that came after the text. Call it with every check of the pasteboard.
    func check() {
        let isLate = start + lateTime < .now
        guard !isLate, pasteboard.changeCount == count else {
            if process == nil { output.finish() }
            return
        }
        let types = pasteboard.types ?? []
        guard types != self.types else { return }
        self.types = types
        if ClipFormats.areFormatted(types.map(\.rawValue)) { ask() }
    }

    func stop() {
        output.finish()
        process?.terminate()
        process = nil
    }

    private func ask() {
        process?.terminate()
        let answer = Pipe(), process = Self.process(for: pasteboard, count: count, limit: limit, answer)
        guard (try? process.run()) != nil else { return }
        self.process = process
        let file = answer.fileHandleForReading, id = process.processIdentifier
        Task {
            let formats = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    // An answer that was cut off cannot be decoded.
                    continuation.resume(returning: (try? file.readToEnd()).flatMap { try? ClipFormats.decoded($0) })
                }
            }
            // Stopped, or started again because more formats came.
            guard self.process?.processIdentifier == id else { return }
            self.process = nil
            if let formats { output.yield(formats) }
            check()
        }
    }

    /// The same for ⌘V in the preview, which cannot go on without an answer. It waits no longer than this, whatever the source app does.
    static func readNow(_ pasteboard: NSPasteboard, limit: Duration) -> ClipFormats? {
        guard ClipFormats.areFormatted((pasteboard.types ?? []).map(\.rawValue)) else { return nil }
        let answer = Pipe(), process = process(for: pasteboard, count: pasteboard.changeCount, limit: 2, answer)
        guard (try? process.run()) != nil else { return nil }
        let box = AnswerBox(), isDone = DispatchSemaphore(value: 0), file = answer.fileHandleForReading
        DispatchQueue.global(qos: .userInteractive).async {
            box.data = try? file.readToEnd()
            isDone.signal()
        }
        guard isDone.wait(timeout: .now() + .milliseconds(Int(limit / .milliseconds(1)))) == .success else {
            process.terminate()
            return nil
        }
        return box.data.flatMap { try? ClipFormats.decoded($0) }
    }

    /// The semaphore keeps its two sides apart.
    private final class AnswerBox: @unchecked Sendable { var data: Data? }

    private static func process(for pasteboard: NSPasteboard, count: Int, limit: Int, _ answer: Pipe) -> Process {
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [argument, pasteboard.name.rawValue, String(count), String(limit)]
        process.environment = [:]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = answer
        process.standardError = FileHandle.nullDevice
        return process
    }

    // MARK: Inside the short process

    /// Writes the formats if the pasteboard still has the expected copy, and ends.
    nonisolated static func answerAndExit() -> Never {
        let arguments = CommandLine.arguments
        guard arguments.count == 5, let count = Int(arguments[3]), let limit = UInt32(arguments[4]) else { exit(1) }
        // The default action of this signal ends the process even while the source app is silent.
        alarm(limit)
        if let answer = try? read(NSPasteboard(name: .init(arguments[2])), count: count)?.encoded() { FileHandle.standardOutput.write(answer) }
        exit(0)
    }

    /// Half of the formats is worse than none, so a newer copy gives `nil`.
    nonisolated static func read(_ pasteboard: NSPasteboard, count: Int) -> ClipFormats? {
        // macOS must not show its question because of the formats.
        guard ![.ask, .alwaysDeny].contains(pasteboard.accessBehavior) else { return nil }
        var items: [[ClipFormats.Entry]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var entries: [ClipFormats.Entry] = []
            // Asking for a promised file would make the source app write it to the disk.
            for type in item.types where !type.rawValue.hasPrefix("com.apple.pasteboard.promised-") {
                guard pasteboard.changeCount == count else { return nil }
                if let data = item.data(forType: type) { entries.append(.init(type: type.rawValue, data: data)) }
            }
            items.append(entries)
        }
        return pasteboard.changeCount == count ? ClipFormats(items) : nil
    }
}
