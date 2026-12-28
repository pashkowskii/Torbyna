import CoreGraphics
import Foundation
import ImageIO
import os

@testable import TorbynaCore

/// Made-up data: 22 December 2026, 12:00 Kyiv time.
let kyiv: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
    return calendar
}()
let noon = kyiv.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!

func makeItem(
    _ content: String,
    _ type: ClipType = ClipType(.text),
    minutesAgo: Double = 0,
    source: String? = nil,
    pinnedMinutesAgo: Double? = nil
) -> ClipItem {
    ClipItem(
        content: .text(content),
        type: type,
        sourceName: source,
        lastCopiedAt: noon.addingTimeInterval(-minutesAgo * 60),
        pinnedAt: pinnedMinutesAgo.map { noon.addingTimeInterval(-$0 * 60) }
    )
}

func summaries(_ items: ClipItem...) -> [ClipSummary] { items.map(ClipSummary.init) }

func capture(_ text: String, minutesAgo: Double = 0, source: String? = nil) -> ClipCapture {
    ClipCapture(.text(text), sourceName: source, date: noon.addingTimeInterval(-minutesAgo * 60))
}

/// A made-up picture of one color.
func pngData(width: Int = 40, height: Int = 20, gray: CGFloat = 0.5) -> Data {
    let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(gray: gray, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

/// An empty folder that is removed after the test.
func withFolder(_ body: (URL) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder)
}

func files(in folder: URL) -> [String] {
    let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? []
    return all.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }.map(\.lastPathComponent).sorted()
}

/// The name of made-up settings that live in the temporary folder, not among the settings of the user.
func temporarySuite() -> String { FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)").path }

/// Limits of speed are for one test on its own. Other tests run at the same time, and the machines of CI are slower.
func allowed(_ limit: Duration) -> Duration { limit * (ProcessInfo.processInfo.environment["CI"] == nil ? 3 : 15) }

/// `nil` if it takes longer than ten seconds. A thread that never returns ends with the process and does not stop the other tests.
func finished<Value: Sendable>(_ body: @escaping @Sendable () -> Value) -> Value? {
    let result = OSAllocatedUnfairLock<Value?>(initialState: nil)
    let done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        let value = body()
        result.withLock { $0 = value }
        done.signal()
    }
    return done.wait(timeout: .now() + 10) == .success ? result.withLock { $0 } : nil
}

extension ClipRepository {
    /// Everything at once. The app loads the list in pages.
    func list(_ query: ClipQuery) async throws -> ClipList { try await list(query, after: nil, limit: .max) }

    func deleteLater(_ id: UUID) async throws { try await deleteLater([id]) }
}

/// Keeps the key in memory. Tests never touch the real key of the app.
final class MemoryKeyStore: HistoryKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var key: HistoryKey?
    private var isLocked = false

    init(_ key: HistoryKey? = nil) { self.key = key }

    func lockKeychain(_ isLocked: Bool) { lock.withLock { self.isLocked = isLocked } }
    func load() throws -> HistoryKey? {
        try lock.withLock {
            if isLocked { throw ClipRepositoryError.keyUnavailable }
            return key
        }
    }
    func save(_ key: HistoryKey) throws {
        try lock.withLock {
            if isLocked || self.key != nil { throw ClipRepositoryError.keyUnavailable }
            self.key = key
        }
    }
}

let keys = MemoryKeyStore(.random())
