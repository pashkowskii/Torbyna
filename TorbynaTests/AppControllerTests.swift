import AppKit
import Testing
import TorbynaCore

@testable import Torbyna

/// What the app connects: the pasteboard, the rules of the recording, the history and the panel. Every test has its own folder and named pasteboard.
@MainActor
struct AppControllerTests {
    /// Asks no site for anything.
    private actor Downloads {
        private(set) var addresses: [String] = []
        func add(_ url: URL) { addresses.append(url.absoluteString) }
    }

    @MainActor private final class TestApp {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)"), suite = temporarySuite(),
            keys = MemoryKeyStore()
        nonisolated(unsafe) let pasteboard = NSPasteboard.withUniqueName()
        let downloads = Downloads(), window = AXUIElementCreateApplication(900_001)
        private(set) var pastes = 0
        private(set) var app: AppController!
        var model: PanelModel { app.model }

        init() async throws {
            try await launch()
            model.setRecording(.on)
        }

        deinit {
            pasteboard.releaseGlobally()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        /// The second time it is a restart with the same history.
        func launch() async throws {
            let system = PasteController.System(
                isAllowed: { true },
                activeApp: { 900_001 },
                focusedWindow: { [window] _ in window },
                ownsKeyboard: { false },
                holdsOtherModifiers: { false },
                pressPaste: { [weak self] in
                    self?.pastes += 1
                    return true
                }
            )
            app = AppController(
                folder: folder,
                defaults: try #require(UserDefaults(suiteName: suite)),
                keys: keys,
                pasteboard: pasteboard,
                download: { [downloads] in
                    await downloads.add($0)
                    return nil
                },
                system: system
            )
            await app.start(showsMenuBar: false)
        }

        func copy(_ text: String, html: String? = nil, isConcealed: Bool = false) {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            if let html { pasteboard.setString(html, forType: .html) }
            if isConcealed { pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
        }

        var texts: [String] { model.list.items.map(\.snippet) }
        func wait(_ condition: () async -> Bool) async throws {
            for _ in 0..<250 {
                if await condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    // MARK: Opening

    /// Both waits would take ten minutes.
    @Test(.timeLimit(.minutes(1))) func openingDoesNotWaitForASilentDisk() async {
        let silent = Task<Void, Never> { try? await Task.sleep(for: .seconds(600)) }
        defer { silent.cancel() }
        await AppController.wait(for: silent, atMost: .milliseconds(50))
        await AppController.wait(for: Task {}, atMost: .seconds(600))
    }

    // MARK: What is recorded

    @Test func copyInAnExcludedAppIsNotRecorded() async throws {
        let test = try await TestApp()
        // Any app may be in front while the tests run.
        try #require(NSWorkspace.shared.frontmostApplication?.bundleIdentifier != nil)
        for id in NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier) { test.model.settings.excludedApps.add(id) }
        test.copy("made-up secret")
        test.app.monitor.poll()
        test.model.settings.excludedApps = ExcludedApps()
        test.copy("made-up")
        test.app.monitor.poll()
        try await test.wait { !test.texts.isEmpty }
        #expect(test.texts == ["made-up"])
    }

    @Test func copyDuringAPauseIsNotRecordedAfterIt() async throws {
        let test = try await TestApp()
        test.model.setRecording(.paused(until: nil))
        // The pause ends before the next check of the pasteboard.
        test.copy("made-up secret")
        test.model.resume()
        test.app.monitor.poll()
        test.copy("made-up")
        test.app.monitor.poll()
        try await test.wait { !test.texts.isEmpty }
        #expect(test.texts == ["made-up"])
    }

    @Test func confidentialCopyDownloadsNothing() async throws {
        let test = try await TestApp()
        test.model.settings.loadsPictures = true
        func copy(_ name: String, isConcealed: Bool) async throws {
            test.copy(name, html: "<p>\(name) <img src=\"https://example.org/\(name).png\"></p>", isConcealed: isConcealed)
            test.app.monitor.poll()
            try await test.wait { test.model.list.items.first { $0.snippet.hasPrefix(name) }?.hasFormats == true }
            await test.model.prepareForOpening(targetIsTerminal: false)
            await test.model.waitForPreview()
        }
        try await copy("secret", isConcealed: true)
        try await copy("flower", isConcealed: false)
        try await test.wait { await !test.downloads.addresses.isEmpty }
        #expect(test.texts.count == 2 && test.model.list.items.allSatisfy(\.hasFormats))
        #expect(await Set(test.downloads.addresses) == ["https://example.org/flower.png"])
    }

    /// The disk is full or does not take files for a while.
    @Test func copyThatWasNotSavedIsNotLost() async throws {
        let test = try await TestApp()
        let storage = test.folder.appending(path: "Storage")
        let files = FileManager.default
        try? files.removeItem(at: storage)
        try files.createDirectory(at: storage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
        test.pasteboard.clearContents()
        test.pasteboard.setData(DebugData.sampleImage(), forType: .png)
        test.app.monitor.poll()
        try await test.wait { test.model.hasUnsavedCopies }
        #expect(test.model.hasUnsavedCopies && test.model.list.items.isEmpty)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: storage.path)
        await test.model.retry()
        #expect(test.model.list.items.map(\.type.kind) == [.image] && !test.model.hasUnsavedCopies)
    }

    // MARK: Opening, choosing and quitting

    @Test func chosenItemIsPasted() async throws {
        let test = try await TestApp()
        test.copy("made-up")
        await test.model.prepareForOpening(targetIsTerminal: false)
        await test.model.perform(.primary)
        #expect(await test.app.paster.paste(into: PasteTarget(pid: 900_001, window: test.window)) && test.pastes == 1)
        // Something else was copied before ⌘V.
        await test.model.perform(.primary)
        test.copy("another one")
        #expect(await !test.app.paster.paste(into: PasteTarget(pid: 900_001, window: test.window)) && test.pastes == 1)
    }

    @Test func quittingSavesTheLastChanges() async throws {
        let test = try await TestApp()
        test.copy("made-up")
        await test.model.prepareForOpening(targetIsTerminal: false)
        let item = try #require(test.model.shown?.item)
        test.model.edit("made-up, edited", of: item)
        test.app.prepareToQuit()
        try await test.launch()
        #expect(test.model.drafts == [item.id: "made-up, edited"])
    }

    @Test func copyRightBeforeTheOpeningIsSelected() async throws {
        let test = try await TestApp()
        for text in ["first", "second"] {
            test.copy(text)
            await test.model.prepareForOpening(targetIsTerminal: false)
            #expect(test.texts.first == text && test.model.selection == test.model.list.items.first?.id)
        }
    }

    @Test func choiceThatWasNotWrittenSkipsNoCopy() async throws {
        let test = try await TestApp()
        test.copy("made-up")
        #expect(await test.model.onWrite(.files([URL(filePath: "/made-up/missing.txt")])) == .fileUnavailable)
        test.app.monitor.poll()
        try await test.wait { !test.texts.isEmpty }
        #expect(test.texts == ["made-up"])
    }
}
