import AppKit
import Testing
import TorbynaCore

@testable import Torbyna

/// An app that makes its formats only when somebody asks, and slowly.
private final class SlowSource: NSObject, NSPasteboardItemDataProvider, Sendable {
    let delay: TimeInterval
    init(delay: TimeInterval) { self.delay = delay }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if type != .string { Thread.sleep(forTimeInterval: delay) }
        item.setData(Data("made-up".utf8), forType: type)
    }
}

/// Made-up data on named pasteboards only.
@MainActor
final class FormatsTests {
    nonisolated(unsafe) private let pasteboard = NSPasteboard.withUniqueName()
    private let html = Data("<b>made-up</b>".utf8), rtf = Data(#"{\rtf1 made-up}"#.utf8)
    private let own = NSPasteboard.PasteboardType("com.example.private")

    deinit { pasteboard.releaseGlobally() }

    private func copy(_ text: String, _ others: [(NSPasteboard.PasteboardType, Data)] = []) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for (type, data) in others { item.setData(data, forType: type) }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }

    /// The app calls `check` with every look at the pasteboard.
    private func read(_ reader: FormatReader) async -> [ClipFormats] {
        let checks = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                reader.check()
            }
        }
        defer { checks.cancel() }
        var all: [ClipFormats] = []
        for await formats in reader.formats { all.append(formats) }
        return all
    }

    @Test func formatsReturnToThePasteboardUnchanged() async throws {
        copy("\tмейд-ап\r\n", [(.html, html), (.rtf, rtf), (own, Data(0...255)), (.init("org.chromium.web-custom-data"), Data([0, 255]))])
        let formats = try #require(await read(FormatReader(pasteboard, count: pasteboard.changeCount, limit: 60)).first)
        let types = pasteboard.types
        let other = NSPasteboard.withUniqueName()
        defer { other.releaseGlobally() }
        #expect(PasteboardWriter.write(formats, to: other) == .written)
        #expect(Set(other.types ?? []) == Set(types ?? []))
        for type in types ?? [] { #expect(other.data(forType: type) == pasteboard.data(forType: type), "\(type.rawValue)") }
        #expect(PasteboardReader.read(other) == .text("\tмейд-ап\r\n"))
        // Several cursors or cells are several parts.
        let parts = ["one", "two"].map { text in
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            item.setData(rtf, forType: .rtf)
            return item
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(parts)
        let both = try #require(await read(FormatReader(pasteboard, count: pasteboard.changeCount, limit: 60)).first)
        #expect(PasteboardWriter.write(both, to: other) == .written)
        #expect(other.pasteboardItems?.count == 2 && other.string(forType: .string) == "one\ntwo")
    }

    @Test func plainTextHasNoFormats() async {
        copy("made-up")
        #expect(await read(FormatReader(pasteboard, count: pasteboard.changeCount)).isEmpty)
    }

    @Test func formatsWrittenAfterTheTextAreFound() async {
        pasteboard.clearContents()
        pasteboard.setString("made-up", forType: .string)
        let count = pasteboard.changeCount
        // The other tests keep the main thread busy, so there is no hurry here.
        let reader = FormatReader(pasteboard, count: count, limit: 60, lateTime: .seconds(60))
        pasteboard.addTypes([.html], owner: nil)
        pasteboard.setData(html, forType: .html)
        #expect(pasteboard.changeCount == count)
        reader.check()
        for await formats in reader.formats {
            #expect(formats.items.first?.contains(.init(type: "public.html", data: html)) == true)
            reader.stop()
        }
    }

    @Test func slowFormatsStopWithTheRules() async throws {
        func slow() -> SlowSource {
            let source = SlowSource(delay: 0.4)
            let item = NSPasteboardItem()
            item.setDataProvider(source, forTypes: [.string, .html, .rtf, own])
            pasteboard.clearContents()
            pasteboard.writeObjects([item])
            return source
        }
        // Too slow: nothing is better than a half.
        let first = slow()
        #expect(await read(FormatReader(pasteboard, count: pasteboard.changeCount, limit: 1)).isEmpty)
        withExtendedLifetime(first) {}
        // Stopped at once.
        let second = slow()
        let reader = FormatReader(pasteboard, count: pasteboard.changeCount)
        reader.stop()
        #expect(await read(reader).isEmpty)
        withExtendedLifetime(second) {}
        // A new copy: its content is not taken for the old one.
        copy("new", [(.html, html)])
        #expect(FormatReader.read(pasteboard, count: pasteboard.changeCount - 1) == nil)
        #expect(await read(FormatReader(pasteboard, count: pasteboard.changeCount - 1)).isEmpty)
    }

    @Test func pauseExclusionAndNewCopyStopReading() async throws {
        var isRecording = true
        var active = "com.example.editor"
        var captured: [ClipCapture] = []
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            isRecording: { isRecording },
            isExcluded: { $0 == "com.example.secrets" },
            activeApp: { .init(bundleID: active, name: "Made-up app") },
            // The other tests keep the processor busy.
            formatLimit: 60
        ) { captured.append($0) }
        func result(_ change: () -> Void) async throws -> [ClipFormats] {
            copy("made-up", [(.html, html), (.rtf, rtf)])
            monitor.poll()
            // At once, before the short process can answer.
            change()
            monitor.poll()
            let checks = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    monitor.poll()
                }
            }
            defer { checks.cancel() }
            var all: [ClipFormats] = []
            for await formats in try #require(captured.last?.formats) { all.append(formats) }
            return all
        }
        #expect(try await result {}.count == 1)
        #expect(try await result { isRecording = false }.isEmpty)
        isRecording = true
        monitor.skipCurrent()
        #expect(try await result { active = "com.example.secrets" }.isEmpty)
        active = "com.example.editor"
        try await Task.sleep(for: .milliseconds(600))
        monitor.poll()
        #expect(try await result { monitor.skipCurrent() }.isEmpty)
        let count = captured.count
        #expect(count == 4)
    }

    /// The path of a formatted copy through the real parts: pasteboard, database, Enter and ⇧Enter.
    @Test func enterReturnsFormattingAndShiftEnterDoesNot() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString)")
        let suite = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let app = AppController(folder: folder, defaults: defaults, keys: MemoryKeyStore(), pasteboard: pasteboard)
        await app.start(showsMenuBar: false)
        let model = app.model
        model.setRecording(.on)
        copy("made-up", [(.html, html), (.rtf, rtf)])
        app.monitor.poll()
        for _ in 0..<500 where model.list.items.first?.hasFormats != true { try await Task.sleep(for: .milliseconds(20)) }
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.list.items.map(\.hasFormats) == [true])

        await model.perform(.primaryPlain)
        #expect(
            pasteboard.string(forType: .string) == "made-up" && pasteboard.data(forType: .html) == nil
                && pasteboard.data(forType: .rtf) == nil
        )
        await model.perform(.primary)
        #expect(
            pasteboard.string(forType: .string) == "made-up" && pasteboard.data(forType: .html) == html
                && pasteboard.data(forType: .rtf) == rtf
        )
        // Our own copy is not a new one.
        app.monitor.poll()
        try await Task.sleep(for: .milliseconds(100))
        await model.prepareForOpening(targetIsTerminal: false)
        #expect(model.list.items.count == 1)

        // An edited text is plain.
        let item = try #require(try await model.repository?.item(model.list.items[0].id))
        model.edit("made-up 2", of: item)
        await model.perform(.primary)
        #expect(pasteboard.string(forType: .string) == "made-up 2" && pasteboard.data(forType: .html) == nil)

        // Without the file the text is still there.
        try FileManager.default.removeItem(at: folder.appending(path: "Storage/Originals"))
        await model.choose(item.id, .copy)
        #expect(pasteboard.string(forType: .string) == "made-up" && pasteboard.data(forType: .html) == nil && model.copyProblem == nil)
    }

    @Test func shiftEnterBelongsToTheTextWhileEditing() {
        func command(_ focus: PanelFocus) -> PanelCommand? {
            PanelKeyMap.command(keyCode: 36, character: "\r", modifiers: .shift, place: .history(focus, hasQuery: true))
        }
        for focus in [PanelFocus.search, .list, .sections, .preview] { #expect(command(focus) == .primaryPlain) }
        #expect(command(.text) == nil && command(.calendar) == nil)
        #expect(PanelKeyMap.command(keyCode: 36, character: "\r", modifiers: .shift, place: .question) == .nothing)
        #expect(PanelKeyMap.command(keyCode: 36, character: "\r", modifiers: .shift, place: .picker) == nil)
    }
}
