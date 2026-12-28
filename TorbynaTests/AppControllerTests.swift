import AppKit
import TorbynaCore
import Testing
@testable import Torbyna

/// What the app connects: the pasteboard, the rules of the recording, the history and the panel. Every test has its own folder and named pasteboard.
@MainActor
struct AppControllerTests {
    @MainActor private final class TestApp {
        let app: AppController, folder: URL, suite = temporarySuite()
        nonisolated(unsafe) let pasteboard = NSPasteboard.withUniqueName()
        var model: PanelModel { app.model }

        init() async throws {
            folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)")
            app = AppController(folder: folder, defaults: try #require(UserDefaults(suiteName: suite)), keys: MemoryKeyStore(), pasteboard: pasteboard)
            await app.start(showsMenuBar: false)
            app.model.setRecording(.on)
        }

        deinit {
            pasteboard.releaseGlobally()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        func copy(_ text: String) {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }

        var texts: [String] { model.list.items.map(\.snippet) }
        func wait(_ condition: () -> Bool) async throws { for _ in 0..<250 where !condition() { try await Task.sleep(for: .milliseconds(20)) } }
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
