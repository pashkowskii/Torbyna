import AppKit
import Foundation
import GRDB
import Testing
@testable import TorbynaCore

/// A made-up screenshot.
private func screenshot(_ lines: [String], dark: Bool = false) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 90 * lines.count + 60, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    (dark ? NSColor(white: 0.12, alpha: 1) : .white).setFill()
    NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh).fill()
    for (index, line) in lines.reversed().enumerated() {
        (line as NSString).draw(at: NSPoint(x: 40, y: 40 + 90 * index), withAttributes: [
            .font: NSFont.systemFont(ofSize: 28), .foregroundColor: dark ? NSColor.white : .black,
        ])
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

struct ImageTextTests {
    private func add(_ data: Data, to repository: DatabaseClipRepository, source: String? = nil) async throws -> UUID {
        try #require(await repository.add(ClipCapture(.image(data), sourceName: source, date: noon), limits: .unlimited))
    }

    private func found(_ text: String, _ repository: DatabaseClipRepository) async throws -> [ClipSummary] {
        try await repository.list(ClipQuery(text: text)).items
    }

    @Test(arguments: [false, true]) func recognizesUkrainianAndEnglish(dark: Bool) throws {
        let text = try TextRecognizer.recognize(screenshot(["Failed to update deal", "Не вдалося оновити угоду: їжак, ґанок"], dark: dark))
        #expect(text == "Failed to update deal\nНе вдалося оновити угоду: їжак, ґанок")
        #expect(try TextRecognizer.recognize(pngData(width: 300, height: 300)).isEmpty)
        #expect(throws: (any Error).self) { try TextRecognizer.recognize(Data("not an image".utf8)) }
    }

    @Test func screenshotIsFoundByItsText() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try await add(screenshot(["Failed to update deal", "Не вдалося оновити УГОДУ"]), to: repository, source: "Browser")
        #expect(try await found("update deal", repository).isEmpty)
        let image = try #require(await repository.nextUnreadImage())
        try await repository.saveImageText(TextRecognizer.recognize(image.data), for: image)
        #expect(try await repository.nextUnreadImage() == nil)

        let match = try #require(await found("UPDATE deal", repository).first)
        #expect(match.id == id && match.match == "Failed to update deal" && match.snippet.hasPrefix("1200 ×"))
        #expect(try await found("угоду", repository).first?.match == "Не вдалося оновити УГОДУ")
        #expect(try await found("browser", repository).first?.match == nil)
        #expect(try await repository.item(id).imageText?.contains("Failed") == true)
        #expect(try await repository.list(ClipQuery()).items.first?.match == nil)

        // The same screenshot from another app keeps its text and is not read again.
        #expect(try await add(screenshot(["Failed to update deal", "Не вдалося оновити УГОДУ"]), to: repository, source: "Slack") == id)
        #expect(try await repository.nextUnreadImage() == nil)
        #expect(try await found("update deal", repository).count == 1)
        #expect(try await found("slack", repository).count == 1)

        try await repository.removeImageTexts()
        #expect(try await found("update deal", repository).isEmpty)
        #expect(try await repository.item(id).imageText == nil)
        #expect(try await found("slack", repository).count == 1)
        #expect(try await repository.nextUnreadImage() != nil)
    }

    @Test func deletedImageLeavesNoText() async throws {
        let database = try DatabaseManager.temporary()
        let repository = try DatabaseClipRepository(database)
        let first = try await add(pngData(), to: repository), second = try await add(pngData(gray: 0.9), to: repository)
        let image = try #require(await repository.nextUnreadImage())
        // Deleted while it was being read.
        try await repository.delete(first)
        try await repository.delete(second)
        try await repository.saveImageText("late text", for: image)
        #expect(try await found("late", repository).isEmpty)

        let third = try await add(pngData(gray: 0.2), to: repository)
        try await repository.saveImageText("third text", for: #require(await repository.nextUnreadImage()))
        #expect(try await found("third", repository).count == 1)
        try await repository.delete(third)
        #expect(try await database.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM content_analysis") } == 0)
        #expect(try await found("third", repository).isEmpty)
    }

    @Test func lostOriginalIsSkippedAndReadAfterNextCopy() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try await add(pngData(), to: repository)
            try FileManager.default.removeItem(at: folder.appending(path: "Storage"))
            #expect(try await repository.nextUnreadImage() == nil)
            #expect(try await add(pngData(), to: repository) == id)
            #expect(try await repository.nextUnreadImage()?.data == pngData())
        }
    }

    @Test func newVersionReadsImagesAgain() async throws {
        let database = try DatabaseManager.temporary()
        let repository = try DatabaseClipRepository(database)
        _ = try await add(pngData(), to: repository)
        try await repository.saveImageText("old text", for: #require(await repository.nextUnreadImage()))
        try await database.writer.write { try $0.execute(sql: "UPDATE content_analysis SET version = 0") }
        let image = try #require(await repository.nextUnreadImage())
        // The old text works until the new one is ready.
        #expect(try await found("old text", repository).count == 1)
        try await repository.saveImageText("new text", for: image)
        #expect(try await found("old text", repository).isEmpty)
        #expect(try await found("new text", repository).count == 1)
    }
}
