import AppKit
import Testing
import TorbynaCore

@testable import Torbyna

@MainActor
final class PasteboardWriterTests {
    nonisolated(unsafe) private let pasteboard = NSPasteboard.withUniqueName()

    deinit { pasteboard.releaseGlobally() }

    @Test(arguments: ["\n\t  if x {\r\n\t\treturn  \n}\n", " \t ", "e\u{301}", "👩‍💻", "a\u{0}b", "МІЙ ЇЖАК"])
    func textReturnsExactly(_ text: String) async {
        #expect(await PasteboardWriter.write(.text(text), to: pasteboard) == .written)
        guard case .text(let result) = PasteboardReader.read(pasteboard) else {
            Issue.record("Not a text")
            return
        }
        #expect(Array(result.utf8) == Array(text.utf8))
    }

    @Test func imageReturnsWithSameBytes() async throws {
        let png = DebugData.sampleImage()
        #expect(await PasteboardWriter.write(.image(png), to: pasteboard) == .written)
        #expect(PasteboardReader.read(pasteboard) == .image(png))
        #expect(NSImage(pasteboard: pasteboard) != nil)
        // JPEG keeps its original and gets a PNG for apps that do not accept JPEG.
        let jpeg = try #require(NSBitmapImageRep(data: png)?.representation(using: .jpeg, properties: [:]))
        #expect(await PasteboardWriter.write(.image(jpeg), to: pasteboard) == .written)
        #expect(pasteboard.data(forType: .init("public.jpeg")) == jpeg)
        #expect(pasteboard.data(forType: .png) != nil)
    }

    @Test func severalImagesKeepTheirOrder() async throws {
        let images = (1...3).map { DebugData.sampleImage(hue: 0.2 * Double($0)) }
        let jpeg = try #require(NSBitmapImageRep(data: images[0])?.representation(using: .jpeg, properties: [:]))
        #expect(await PasteboardWriter.write([images[2], jpeg, images[1]], to: pasteboard) == .written)
        let parts = try #require(pasteboard.pasteboardItems)
        #expect(
            parts.count == 3 && parts[0].data(forType: .png) == images[2] && parts[1].data(forType: .init("public.jpeg")) == jpeg
                && parts[2].data(forType: .png) == images[1]
        )
        #expect(parts[1].data(forType: .png) != nil && PasteboardReader.readAll(pasteboard).count == 3)
        #expect(pasteboard.readObjects(forClasses: [NSImage.self])?.count == 3)
        // One broken image must not take away what is on the pasteboard.
        let count = pasteboard.changeCount
        #expect(await PasteboardWriter.write([images[0], Data("broken".utf8)], to: pasteboard) == .fileUnavailable)
        #expect(await PasteboardWriter.write([], to: pasteboard) == .failed)
        #expect(pasteboard.changeCount == count)
    }

    /// A photo of 48 megapixels takes seconds.
    @Test func panelAnswersWhileAnImageIsPrepared() async throws {
        let jpeg = try #require(NSBitmapImageRep(data: DebugData.sampleImage())?.representation(using: .jpeg, properties: [:]))
        var hasAnswered = false
        Task { hasAnswered = true }
        #expect(await PasteboardWriter.write(.image(jpeg), to: pasteboard) == .written)
        #expect(hasAnswered)
        // The panel was closed before the image was ready.
        let count = pasteboard.changeCount
        let writing = Task { await PasteboardWriter.write([jpeg, jpeg], to: pasteboard) }
        writing.cancel()
        #expect(await writing.value == .cancelled && pasteboard.changeCount == count)
    }

    /// The mark is added to everything that the app can write, and the content stays the same.
    @Test func confidentialContentIsMarked() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString).txt")
        try Data("made-up".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let html = ClipFormats.Entry(type: "public.html", data: Data("<b>made-up</b>".utf8))
        let text = ClipFormats.Entry(type: "public.utf8-plain-text", data: Data("made-up".utf8))
        let formats = try #require(ClipFormats([[html, text]]))
        let images = (1...2).map { DebugData.sampleImage(hue: 0.3 * Double($0)) }
        let writes: [() async -> PasteboardWriter.Outcome] = [
            { await PasteboardWriter.write(.text("made-up"), to: self.pasteboard) },
            { PasteboardWriter.write(formats, to: self.pasteboard) },
            { await PasteboardWriter.write(.image(images[0]), to: self.pasteboard) },
            { await PasteboardWriter.write(images, to: self.pasteboard) },
            { await PasteboardWriter.write(.files([file]), to: self.pasteboard) }
        ]
        for write in writes {
            #expect(await write() == .written && !PasteboardReader.isConcealed(pasteboard))
            let content = PasteboardReader.readAll(pasteboard)
            let rich = pasteboard.string(forType: .html)
            PasteboardWriter.markAsConcealed(pasteboard)
            #expect(
                PasteboardReader.isConcealed(pasteboard) && PasteboardReader.readAll(pasteboard) == content && !content.isEmpty
                    && pasteboard.string(forType: .html) == rich
            )
        }
    }

    @Test func filesReturnAndMissingOnesLeavePasteboardAlone() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString).txt")
        try Data("made-up".utf8).write(to: file)
        #expect(await PasteboardWriter.write(.files([file]), to: pasteboard) == .written)
        guard case .files(let urls) = PasteboardReader.read(pasteboard) else {
            Issue.record("Not files")
            return
        }
        #expect(urls.map(\.standardizedFileURL.path) == [file.standardizedFileURL.path])
        try FileManager.default.removeItem(at: file)
        let count = pasteboard.changeCount
        #expect(await PasteboardWriter.write(.files([file]), to: pasteboard) == .fileUnavailable)
        #expect(await PasteboardWriter.write(.image(Data("broken".utf8)), to: pasteboard) == .fileUnavailable)
        #expect(pasteboard.changeCount == count)
    }
}
