import AppKit
import Testing
import TorbynaCore

@testable import Torbyna

/// Copies that cannot be written. Originals of images lie in a folder of their own, and without the right to write there only texts are saved.
@MainActor
final class HistoryStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)")
    private let suite = temporarySuite(), keys = MemoryKeyStore()
    nonisolated(unsafe) private let pasteboard = NSPasteboard.withUniqueName()
    private var storage: URL { folder.appending(path: "Storage") }

    init() throws { try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true) }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        pasteboard.releaseGlobally()
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.appending(path: "Storage").path)
        try? FileManager.default.removeItem(at: folder)
    }

    private func allowImages(_ isAllowed: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: isAllowed ? 0o700 : 0o500], ofItemAtPath: storage.path)
    }

    private func png() -> Data {
        NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 40,
            pixelsHigh: 20,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        .representation(using: .png, properties: [:])!
    }

    private func launch() async throws -> AppController {
        let app = AppController(folder: folder, defaults: try #require(UserDefaults(suiteName: suite)), keys: keys, pasteboard: pasteboard)
        await app.start(showsMenuBar: false)
        app.model.setRecording(.on)
        return app
    }

    private func titles(_ repository: (any ClipRepository)?) async throws -> [String] {
        try await #require(repository).list(ClipQuery(), after: nil, limit: 50).items.map(\.snippet)
    }

    @Test func failedCopyDoesNotHoldUpTheOthers() async throws {
        let store = HistoryStore(folder: folder, keys: keys, limits: { .unlimited })
        #expect(await store.open())
        let start = Date()
        try allowImages(false)
        await store.save(ClipCapture(.image(png()), date: start))
        #expect(store.hasFailed)
        await store.save(ClipCapture(.text("one"), date: start + 1))
        await store.save(ClipCapture(.text("two"), date: start + 2))
        #expect(try await titles(store.repository) == ["two", "one"])
        #expect(store.hasFailed)
        try allowImages(true)
        await store.save(ClipCapture(.text("three"), date: start + 3))
        #expect(try await titles(store.repository) == ["three", "two", "one", "40 × 20"])
        #expect(!store.hasFailed)
    }

    @Test func tryingAgainWhileItOpensDoesNotOpenItTwice() async throws {
        let app = try await launch()
        app.prepareToQuit()
        let slow = SlowKeyStore(try #require(try keys.load()))
        let next = AppController(folder: folder, defaults: try #require(UserDefaults(suiteName: suite)), keys: slow, pasteboard: pasteboard)
        async let start: Void = next.start(showsMenuBar: false)
        try await Task.sleep(for: .milliseconds(100))
        #expect(next.model.repository == nil)
        await next.model.retry()
        await start
        #expect(next.model.repository != nil && slow.loads == 1)
    }

    @Test func historyOfANewerVersionIsNamed() async throws {
        let newer = NewerHistory()
        let app = AppController(folder: folder, defaults: try #require(UserDefaults(suiteName: suite)), keys: newer, pasteboard: pasteboard)
        await app.start(showsMenuBar: false)
        app.model.setRecording(.on)
        #expect(app.model.content == .openFailed && app.model.openingError == .newerDatabase && !app.model.isKeyUnavailable)
    }

    @Test func quittingTriesTheWaitingCopiesOnceMore() async throws {
        let app = try await launch()
        try allowImages(false)
        pasteboard.clearContents()
        pasteboard.setData(png(), forType: .png)
        app.monitor.poll()
        for _ in 0..<100 where app.model.banners.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        try allowImages(true)
        app.prepareToQuit()
        #expect(try await titles(launch().model.repository) == ["40 × 20"])
    }

    /// If the time ends, a deleted item may stay, but nothing that was written by the user may be lost.
    @Test func quittingWritesTheChangesFirst() async throws {
        let app = try await launch()
        let items = ["one", "two"].map { ClipItem(content: .text($0), type: ClipType(.text), lastCopiedAt: Date()) }
        let repository = SlowRepository(try DatabaseClipRepository.temporary(items))
        await app.model.replaceRepository(repository)
        app.model.edit("one, edited", of: items[0])
        await app.model.delete(items[1].id)
        app.prepareToQuit()
        #expect(await repository.changes == ["drafts", "deletion"])
    }

    /// Nobody moved a file: the copy inside the history is lost.
    @Test func lostImageIsNotCalledAFile() async throws {
        let app = try await launch()
        let id = try #require(await app.model.onSaveImage(ClipCapture(.image(png()))))
        await app.model.prepareForOpening(targetIsTerminal: false)
        try FileManager.default.removeItem(at: storage)
        await app.model.choose(id, .copy)
        #expect(app.model.banners == [.imageUnavailable])
    }

    @Test func bannerGoesAwayWhenTheCopiesAreSaved() async throws {
        let app = try await launch()
        try allowImages(false)
        pasteboard.clearContents()
        pasteboard.setData(png(), forType: .png)
        app.monitor.poll()
        for _ in 0..<100 where app.model.banners.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(app.model.banners == [.diskError])
        try allowImages(true)
        pasteboard.clearContents()
        pasteboard.setString("made up", forType: .string)
        app.monitor.poll()
        for _ in 0..<100 where !app.model.banners.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(app.model.banners.isEmpty)
        #expect(try await titles(app.model.repository) == ["made up", "40 × 20"])
    }
}

/// Opening fails like with a database of a newer version.
private struct NewerHistory: HistoryKeyStore {
    func load() throws -> HistoryKey? { throw ClipRepositoryError.newerDatabase }
    func save(_ key: HistoryKey) throws {}
}

/// The keychain that waits for the user
private final class SlowKeyStore: HistoryKeyStore, @unchecked Sendable {
    private let key: HistoryKey, lock = NSLock()
    private var count = 0
    var loads: Int { lock.withLock { count } }

    init(_ key: HistoryKey) { self.key = key }

    func load() throws -> HistoryKey? {
        lock.withLock { count += 1 }
        Thread.sleep(forTimeInterval: 0.5)
        return key
    }
    func save(_ key: HistoryKey) throws { throw ClipRepositoryError.keyUnavailable }
}
