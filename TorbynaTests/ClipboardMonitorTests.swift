import AppKit
import Testing
import TorbynaCore

@testable import Torbyna

/// Counts how often somebody asks for the content.
private final class ContentProbe: NSObject, NSPasteboardItemDataProvider {
    var reads = 0
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        reads += 1
        item.setString("made-up", forType: type)
    }
}

/// Every test has its own named pasteboard. `NSPasteboard.general` is never used.
@MainActor
final class ClipboardMonitorTests {
    nonisolated(unsafe) private let pasteboard = NSPasteboard.withUniqueName()
    private var isRecording = true
    private var captured: [ClipCapture.Payload] = []
    private var time = ContinuousClock.now
    private lazy var monitor = makeMonitor()

    deinit { pasteboard.releaseGlobally() }

    private func makeMonitor() -> ClipboardMonitor {
        ClipboardMonitor(pasteboard: pasteboard, isRecording: { self.isRecording }, now: { self.time }) { self.captured.append($0.payload) }
    }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @Test func readsEachCopyOnce() {
        copy("before launch")
        monitor.poll()
        copy("\ta \n")
        monitor.poll()
        monitor.poll()
        #expect(captured == [.text("\ta \n")])
    }

    @Test func contentThatComesLateIsRead() {
        _ = monitor
        pasteboard.clearContents()
        monitor.poll()
        time += .seconds(2)
        monitor.poll()
        #expect(captured.isEmpty)
        // The counter stays the same.
        pasteboard.setString("late", forType: .string)
        monitor.poll()
        monitor.poll()
        #expect(captured == [.text("late")])
        // An empty pasteboard is not watched forever.
        pasteboard.clearContents()
        monitor.poll()
        time += .seconds(4)
        monitor.poll()
        pasteboard.setString("too late", forType: .string)
        monitor.poll()
        #expect(captured.count == 1)
    }

    @Test func lateContentKeepsAllRules() {
        var active = "com.example.secrets"
        var sources: [String?] = []
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            isRecording: { self.isRecording },
            isExcluded: { $0 == "com.example.secrets" },
            activeApp: { .init(bundleID: active, name: "Made-up app") },
            now: { self.time }
        ) { sources.append($0.sourceBundleID) }
        // Cleared in the excluded app, written after a switch.
        pasteboard.clearContents()
        monitor.poll()
        active = "com.example.editor"
        time += .seconds(1)
        pasteboard.setString("made-up", forType: .string)
        monitor.poll()
        #expect(sources.isEmpty)
        // Cleared before a pause, written during it and after it.
        time += .seconds(1)
        monitor.poll()
        pasteboard.clearContents()
        monitor.poll()
        isRecording = false
        monitor.skipCurrent()
        pasteboard.setString("made-up", forType: .string)
        monitor.poll()
        isRecording = true
        monitor.skipCurrent()
        monitor.poll()
        #expect(sources.isEmpty)
        // The source is the app that was active when the pasteboard changed.
        pasteboard.clearContents()
        monitor.poll()
        active = "com.example.other"
        time += .seconds(1)
        pasteboard.setString("made-up", forType: .string)
        monitor.poll()
        #expect(sources == ["com.example.editor"])
    }

    /// Made-up copies at random moments: some are written at once, some up to two seconds after clearing.
    @Test func noCopyIsLost() {
        _ = monitor
        var random = SystemRandomNumberGenerator()
        var untilCheck = 0
        func pass(_ milliseconds: Int) {
            var left = milliseconds
            while left >= untilCheck {
                left -= untilCheck
                time += .milliseconds(untilCheck)
                monitor.poll()
                // The timer of the app may be 50 ms late.
                untilCheck = Int.random(in: 200...250, using: &random)
            }
            untilCheck -= left
            time += .milliseconds(left)
        }
        for number in 0..<1000 {
            pasteboard.clearContents()
            if number.isMultiple(of: 2) { pass(Int.random(in: 0...2000, using: &random)) }
            pasteboard.setString("made-up \(number)", forType: .string)
            pass(Int.random(in: 251...600, using: &random))
        }
        #expect(captured == (0..<1000).map { .text("made-up \($0)") })
    }

    @Test func pausedContentIsNeverRead() {
        _ = monitor
        isRecording = false
        let probe = ContentProbe()
        let item = NSPasteboardItem()
        item.setDataProvider(probe, forTypes: [.string])
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        monitor.poll()
        isRecording = true
        monitor.poll()
        #expect(probe.reads == 0 && captured.isEmpty)
        copy("after")
        monitor.poll()
        #expect(captured == [.text("after")])
    }

    @Test func excludedAppIsNeverRead() {
        var active = "com.example.secrets"
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            isRecording: { true },
            isExcluded: { $0 == "com.example.secrets" },
            activeApp: { .init(bundleID: active, name: "Made-up app") },
            now: { self.time }
        ) { self.captured.append($0.payload) }
        let probe = ContentProbe()
        func copyProbe() {
            let item = NSPasteboardItem()
            item.setDataProvider(probe, forTypes: [.string])
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
        }
        copyProbe()
        monitor.poll()
        // Copied in the excluded app, then switched before the next check.
        copyProbe()
        active = "com.example.editor"
        monitor.poll()
        #expect(probe.reads == 0 && captured.isEmpty)
        // Checks are frequent, but the excluded app counts for half a second.
        time += .milliseconds(400)
        copyProbe()
        monitor.poll()
        #expect(probe.reads == 0 && captured.isEmpty)
        time += .milliseconds(200)
        copy("from the editor")
        monitor.poll()
        #expect(captured == [.text("from the editor")])
    }

    @Test func withoutPermissionContentIsNotRead() {
        var access = NSPasteboard.AccessBehavior.default
        var denials: [Bool] = []
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            isRecording: { self.isRecording },
            access: { access },
            onAccessChange: { denials.append($0) }
        ) { self.captured.append($0.payload) }
        // The first read is allowed: macOS asks its question then.
        copy("first")
        monitor.poll()
        #expect(captured == [.text("first")] && denials.isEmpty)
        let probe = ContentProbe()
        for state in [NSPasteboard.AccessBehavior.ask, .alwaysDeny] {
            access = state
            let item = NSPasteboardItem()
            item.setDataProvider(probe, forTypes: [.string])
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
            monitor.poll()
        }
        #expect(probe.reads == 0 && denials == [true])
        // Allowed in System Settings: recording continues, the earlier copy stays unread.
        access = .alwaysAllow
        monitor.poll()
        #expect(probe.reads == 0 && denials == [true, false] && captured.count == 1)
        copy("second")
        monitor.poll()
        #expect(captured.last == .text("second"))
        // A pause hides the explanation, because nothing is read anyway.
        access = .alwaysDeny
        monitor.poll()
        isRecording = false
        monitor.poll()
        #expect(denials == [true, false, true, false])
    }

    @Test func copyJustBeforeResumingIsSkipped() {
        _ = monitor
        isRecording = false
        copy("during the pause")
        isRecording = true
        monitor.skipCurrent()
        monitor.poll()
        #expect(captured.isEmpty)
    }

    @Test func confidentialMarkIsSavedLikeAnyText() {
        _ = monitor
        copy("made-up password")
        pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        monitor.poll()
        #expect(captured == [.text("made-up password")])
    }

    @Test func confidentialMarkIsRemembered() {
        var marks: [Bool] = []
        let monitor = ClipboardMonitor(pasteboard: pasteboard, isRecording: { true }) { marks.append($0.isConcealed) }
        copy("made up 1")
        monitor.poll()
        copy("made up 2")
        pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        monitor.poll()
        #expect(marks == [false, true])
    }

    @Test func imageAndTextPriorities() {
        let png = DebugData.sampleImage()
        func read(_ text: String?, image: Bool) -> ClipCapture.Payload? {
            pasteboard.clearContents()
            if let text { pasteboard.setString(text, forType: .string) }
            if image { pasteboard.setData(png, forType: .png) }
            return PasteboardReader.read(pasteboard)
        }
        #expect(read(nil, image: true) == .image(png))
        #expect(read("https://example.org/a.png", image: true) == .image(png))
        #expect(read("1\t2", image: true) == .text("1\t2"))
        #expect(read("https://example.org/a.png", image: false) == .text("https://example.org/a.png"))
        #expect(read(nil, image: false) == nil)
    }

    @Test func allImagesOfOneCopyAreSaved() {
        let images = (1...3).map { DebugData.sampleImage(hue: 0.2 * Double($0)) }
        func put(_ parts: [(Data?, String?)]) {
            pasteboard.clearContents()
            pasteboard.writeObjects(
                parts.map { image, text in
                    let item = NSPasteboardItem()
                    if let image { item.setData(image, forType: .png) }
                    if let text { item.setString(text, forType: .string) }
                    return item
                }
            )
        }
        var copies: [ClipCapture] = []
        let monitor = ClipboardMonitor(pasteboard: pasteboard, isRecording: { true }, now: { self.time }) { copies.append($0) }
        put([(images[0], nil), (images[1], nil), (images[0], nil), (images[2], nil)])
        monitor.poll()
        monitor.poll()
        #expect(copies.map(\.payload) == images.map { .image($0) })
        // The list puts the newest first, so the first image comes first.
        #expect(copies.map(\.date) == copies.map(\.date).sorted(by: >) && Set(copies.map(\.date)).count == 3)
        put([(images[0], "https://example.org/a.png"), (images[1], "https://example.org/b.png")])
        #expect(PasteboardReader.readAll(pasteboard) == [.image(images[0]), .image(images[1])])
        // A text with images stays one text.
        put([(nil, "made-up words"), (images[0], nil), (images[1], nil)])
        #expect(PasteboardReader.readAll(pasteboard) == [.text("made-up words")])
        put([(images[1], nil)])
        #expect(PasteboardReader.readAll(pasteboard) == [.image(images[1])])
        pasteboard.clearContents()
        #expect(PasteboardReader.readAll(pasteboard).isEmpty)
    }

    @Test func filesWinOverTheirNames() {
        let urls = [URL(filePath: "/tmp/report.pdf"), URL(filePath: "/tmp/Звіт.txt")]
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
        #expect(PasteboardReader.read(pasteboard) == .files(urls))
    }

    /// The block that Chromium writes: the size, the number of pairs, then names and values.
    private func webData(_ pairs: [(String, String)]) -> Data {
        var body = Data()
        func add(_ number: Int) { withUnsafeBytes(of: UInt32(number).littleEndian) { body.append(contentsOf: $0) } }
        add(pairs.count)
        for text in pairs.flatMap({ [$0.0, $0.1] }) {
            add(text.utf16.count)
            for unit in text.utf16 { withUnsafeBytes(of: unit.littleEndian) { body.append(contentsOf: $0) } }
            if text.utf16.count % 2 == 1 { body.append(contentsOf: [0, 0]) }
        }
        return withUnsafeBytes(of: UInt32(body.count).littleEndian) { Data($0) } + body
    }

    @Test func editorTellsLanguage() {
        let type = NSPasteboard.PasteboardType("org.chromium.web-custom-data")
        let data = webData([("abc", "x"), ("vscode-editor-data", #"{"version":1,"mode":"dockercompose"}"#)])
        copy("web:")
        #expect(PasteboardReader.editorLanguage(pasteboard) == nil)
        pasteboard.addTypes([type], owner: nil)
        pasteboard.setData(data, forType: type)
        #expect(PasteboardReader.editorLanguage(pasteboard) == "dockercompose")
        // Damaged data is never a crash.
        for count in 0..<data.count { #expect(PasteboardReader.webValue("vscode-editor-data", in: data.prefix(count)) == nil) }
        #expect(PasteboardReader.webValue("a", in: Data(repeating: 0xFF, count: 64)) == nil)
    }

    @Test func windowTitleGivesOnlyType() {
        var active = ClipboardMonitor.SourceApp(bundleID: "com.example.editor", name: "Editor", pid: 1)
        var titles = 0
        var hints: [ClipSourceHint?] = []
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            isRecording: { self.isRecording },
            isExcluded: { $0 == "com.example.secrets" },
            activeApp: { active },
            windowTitle: { _ in
                titles += 1
                return "shop – main.go"
            }
        ) { hints.append($0.hint) }
        copy("a")
        monitor.poll()
        #expect(hints == [ClipSourceHint(windowTitle: "main.go")] && titles == 1)
        // Right after a switch the window may be a wrong one.
        active = .init(bundleID: "com.example.other", name: "Other", pid: 2)
        copy("b")
        monitor.poll()
        #expect(hints.count == 2 && hints[1] == nil && titles == 1)
        // Neither a paused copy nor an excluded app asks for the title.
        isRecording = false
        copy("c")
        monitor.poll()
        isRecording = true
        active = .init(bundleID: "com.example.secrets", name: "Secrets", pid: 3)
        monitor.poll()
        copy("d")
        monitor.poll()
        #expect(hints.count == 2 && titles == 1)
    }

    /// The path of a copy through the real parts: pasteboard, pause, database, restart.
    @Test func pauseSurvivesRestartAndHidesCopies() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)")
        let suite = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let keys = MemoryKeyStore()
        func launch() async -> AppController {
            let app = AppController(folder: folder, defaults: defaults, keys: keys, pasteboard: pasteboard)
            await app.start(showsMenuBar: false)
            return app
        }
        func saved(_ app: AppController) async -> [String] {
            app.monitor.poll()
            try? await Task.sleep(for: .milliseconds(200))
            await app.model.prepareForOpening(targetIsTerminal: false)
            return app.model.list.items.map(\.snippet)
        }

        var app = await launch()
        #expect(app.model.content == .firstRun)
        copy("before consent")
        #expect(await saved(app).isEmpty)
        app.model.setRecording(.on)
        copy("first")
        #expect(await saved(app) == ["first"])

        app.model.setRecording(.paused(until: Date() + 900))
        copy("secret one")
        app = await launch()
        #expect(app.model.recording.isPaused)
        copy("secret two")
        #expect(await saved(app) == ["first"])

        RecordingStore(defaults).save(.paused(until: Date() - 1))
        // On a busy machine the system may give the old value for a moment. The app reads it only once, at launch.
        for _ in 0..<100 where RecordingStore(defaults).load() != .on { try await Task.sleep(for: .milliseconds(50)) }
        app = await launch()
        #expect(app.model.recording == .on)
        #expect(await saved(app) == ["first"])
        copy("second")
        #expect(await saved(app) == ["second", "first"])

        // A chosen item returns exactly and is not recorded again.
        let old = try #require(app.model.list.items.last?.id)
        await app.model.choose(old, .copy)
        #expect(pasteboard.string(forType: .string) == "first" && !PasteboardReader.isConcealed(pasteboard))
        #expect(await saved(app) == ["second", "first"])

        // What a password manager copied goes back with its mark, and that is not recorded either.
        copy("confidential")
        PasteboardWriter.markAsConcealed(pasteboard)
        #expect(await saved(app) == ["confidential", "second", "first"])
        let hidden = try #require(app.model.list.items.first?.id)
        copy("something else")
        #expect(await saved(app).count == 4)
        await app.model.choose(hidden, .copy)
        #expect(pasteboard.string(forType: .string) == "confidential" && PasteboardReader.isConcealed(pasteboard))
        #expect(await saved(app).count == 4)
        for text in ["confidential", "something else"] {
            try await app.model.repository?.delete(#require(app.model.list.items.first { $0.snippet == text }?.id))
        }
        #expect(await saved(app) == ["second", "first"])

        // A manual pause has no end: only the user resumes recording.
        app.model.setRecording(.paused(until: nil))
        for text in ["secret three", "secret four"] {
            app = await launch()
            #expect(app.model.recording == .paused(until: nil))
            copy(text)
            #expect(await saved(app) == ["second", "first"])
        }
        app.model.resume()
        #expect(await saved(app) == ["second", "first"])
        copy("third")
        #expect(await saved(app) == ["third", "second", "first"])
        // After sleep: a pause that is not over continues, one that ended during sleep stops at once.
        app.model.setRecording(.paused(until: Date() + 900))
        copy("secret five")
        app.didWake()
        #expect(app.model.recording.isPaused)
        app.model.showRecording(.paused(until: Date() - 1))
        app.didWake()
        #expect(app.model.recording == .on)
        #expect(await saved(app) == ["third", "second", "first"])
        copy("fourth")
        app.didWake()
        #expect(await saved(app).first == "fourth")

        // After clearing and a restart the current pasteboard is not imported again.
        let pinned = try #require(app.model.list.items.last?.id)
        try await app.model.repository?.setPinned(true, id: pinned, at: Date())
        await app.model.clearHistory(includingKept: false)
        app = await launch()
        #expect(await saved(app) == ["first"])

        // The off switch is kept as well.
        app.model.setRecording(.off)
        app = await launch()
        #expect(app.model.recording == .off)

        // Without the key the history says so and opens after the keychain is unlocked.
        app.model.setRecording(.on)
        keys.isLocked = true
        app = await launch()
        #expect(app.model.content == .openFailed && app.model.isKeyUnavailable)
        keys.isLocked = false
        await app.model.retry()
        await app.model.prepareForOpening(targetIsTerminal: false)
        #expect(app.model.content == .list && !app.model.isKeyUnavailable)
    }
}

/// Tests never touch the real key of the app.
final class MemoryKeyStore: HistoryKeyStore, @unchecked Sendable {
    private var key: HistoryKey?
    var isLocked = false

    func load() throws -> HistoryKey? {
        if isLocked { throw ClipRepositoryError.keyUnavailable }
        return key
    }
    func save(_ key: HistoryKey) { self.key = key }
}
