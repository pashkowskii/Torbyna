import AppKit
import TorbynaCore
import Testing
@testable import Torbyna

@MainActor
final class PasteboardWriterTests {
    nonisolated(unsafe) private let pasteboard = NSPasteboard.withUniqueName()

    deinit { pasteboard.releaseGlobally() }

    @Test(arguments: ["\n\t  if x {\r\n\t\treturn  \n}\n", " \t ", "e\u{301}", "👩‍💻", "a\u{0}b", "МІЙ ЇЖАК"])
    func textReturnsExactly(_ text: String) {
        #expect(PasteboardWriter.write(.text(text), to: pasteboard) == .written)
        guard case .text(let result) = PasteboardReader.read(pasteboard) else { Issue.record("Not a text"); return }
        #expect(Array(result.utf8) == Array(text.utf8))
    }

    @Test func imageReturnsWithSameBytes() throws {
        let png = DebugData.sampleImage()
        #expect(PasteboardWriter.write(.image(png), to: pasteboard) == .written)
        #expect(PasteboardReader.read(pasteboard) == .image(png))
        #expect(NSImage(pasteboard: pasteboard) != nil)
        // JPEG keeps its original and gets a PNG for apps that do not accept JPEG.
        let jpeg = try #require(NSBitmapImageRep(data: png)?.representation(using: .jpeg, properties: [:]))
        #expect(PasteboardWriter.write(.image(jpeg), to: pasteboard) == .written)
        #expect(pasteboard.data(forType: .init("public.jpeg")) == jpeg)
        #expect(pasteboard.data(forType: .png) != nil)
    }

    @Test func severalImagesKeepTheirOrder() throws {
        let images = (1...3).map { DebugData.sampleImage(hue: 0.2 * Double($0)) }, jpeg = try #require(NSBitmapImageRep(data: images[0])?.representation(using: .jpeg, properties: [:]))
        #expect(PasteboardWriter.write([images[2], jpeg, images[1]], to: pasteboard) == .written)
        let parts = try #require(pasteboard.pasteboardItems)
        #expect(parts.count == 3 && parts[0].data(forType: .png) == images[2] && parts[1].data(forType: .init("public.jpeg")) == jpeg && parts[2].data(forType: .png) == images[1])
        #expect(parts[1].data(forType: .png) != nil && PasteboardReader.readAll(pasteboard).count == 3)
        #expect(pasteboard.readObjects(forClasses: [NSImage.self])?.count == 3)
        // One broken image must not take away what is on the pasteboard.
        let count = pasteboard.changeCount
        #expect(PasteboardWriter.write([images[0], Data("broken".utf8)], to: pasteboard) == .fileUnavailable && PasteboardWriter.write([], to: pasteboard) == .failed)
        #expect(pasteboard.changeCount == count)
    }

    @Test func filesReturnAndMissingOnesLeavePasteboardAlone() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "TorbynaTests-\(UUID().uuidString).txt")
        try Data("made-up".utf8).write(to: file)
        #expect(PasteboardWriter.write(.files([file]), to: pasteboard) == .written)
        guard case .files(let urls) = PasteboardReader.read(pasteboard) else { Issue.record("Not files"); return }
        #expect(urls.map(\.standardizedFileURL.path) == [file.standardizedFileURL.path])
        try FileManager.default.removeItem(at: file)
        let count = pasteboard.changeCount
        #expect(PasteboardWriter.write(.files([file]), to: pasteboard) == .fileUnavailable)
        #expect(PasteboardWriter.write(.image(Data("broken".utf8)), to: pasteboard) == .fileUnavailable)
        #expect(pasteboard.changeCount == count)
    }
}
