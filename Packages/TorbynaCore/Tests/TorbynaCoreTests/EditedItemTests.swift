import Foundation
import Testing

@testable import TorbynaCore

/// The results of the editor in the history
struct EditedItemTests {
    private func formats(_ html: String) throws -> ClipFormats {
        try #require(ClipFormats([[.init(type: "public.html", data: Data(html.utf8))]]))
    }

    private func edited(_ text: String, _ html: String, from sources: [UUID] = [], minutesAgo: Double = 0, isConcealed: Bool = false) throws
        -> ClipCapture
    {
        ClipCapture(
            .text(text),
            sourceName: "Torbyna",
            isConcealed: isConcealed,
            date: noon.addingTimeInterval(-minutesAgo * 60),
            edit: .init(try formats(html), sources: sources)
        )
    }

    private func originals(_ folder: URL) -> [String] { files(in: folder.appending(path: "Storage")) }

    @Test func otherStylesAreAnotherItem() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let original = try #require(await repository.add(capture("A red bed", minutesAgo: 9), limits: .unlimited))
            let plain = try formats("<p>A red <b>bed</b></p>")
            try await repository.setFormats(plain, id: original)
            let bold = try #require(
                await repository.add(edited("A red bed", "<p>A <b>red bed</b></p>", from: [original], minutesAgo: 5), limits: .unlimited)
            )
            let red = try #require(
                await repository.add(edited("A red bed", "<p>A <i>red bed</i></p>", from: [original], minutesAgo: 4), limits: .unlimited)
            )
            #expect(Set([original, bold, red]).count == 3)
            #expect(try await repository.formats(original) == plain)
            #expect(try await repository.item(original).lastCopiedAt == noon.addingTimeInterval(-9 * 60))
            #expect(try await repository.item(bold).hasFormats)
            // The same result once more rises to the top, and its spare file does not stay.
            #expect(try await repository.add(edited("A red bed", "<p>A <b>red bed</b></p>", minutesAgo: 1), limits: .unlimited) == bold)
            #expect(try await repository.list(ClipQuery()).items.map(\.id) == [bold, red, original])
            #expect(originals(folder).count == 3)
            // The same words copied somewhere belong to the original.
            #expect(try await repository.add(capture("A red bed"), limits: .unlimited) == original)
        }
    }

    /// In a cancelled task the item is still written, but nothing can be read after it.
    @Test func failureAfterSavingKeepsTheStyles() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let result = try edited("A red bed", "<p>A <b>red bed</b></p>")
        let id = try await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await repository.add(result, limits: .unlimited)
        }.value
        #expect(try await repository.formats(#require(id)) == result.edit?.formats)
    }

    @Test func resultIsAlwaysAText() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let json = "{\"name\": \"made-up\", \"rows\": [1, 2]}"
        #expect(ClipClassifier.classify(json).kind != .text)
        let id = try #require(await repository.add(edited(json, "<p>\(json)</p>"), limits: .unlimited))
        let usual = try #require(await repository.add(capture(json), limits: .unlimited))
        #expect(try await repository.item(id).type == ClipType(.text))
        #expect(try await repository.item(usual).type.kind != .text)
        _ = try await repository.detectTypesAgain()
        #expect(try await repository.item(id).type == ClipType(.text))
        #expect(try await repository.item(usual).type.kind != .text)
    }

    @Test func confidentialMarkStays() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(edited("made-up", "<b>made-up</b>", isConcealed: true), limits: .unlimited))
        #expect(try await repository.item(id).isConcealed)
    }

    /// No site is asked for them again.
    @Test func downloadedPicturesComeAlong() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let page = "<p>A <b>red</b> bed <img src=\"https://example.com/a.png\"> <img src=\"https://example.com/b.png\"></p>"
            let original = try #require(await repository.add(capture("A red bed"), limits: .unlimited))
            try await repository.setFormats(try formats(page), id: original)
            let links = try await repository.findPictures(original)
            #expect(links.count == 2)
            let picture = pngData(width: 90)
            try await repository.savePicture(picture, key: links[0].key, of: original)
            let result = try #require(
                await repository.add(
                    edited("A blue bed", page.replacingOccurrences(of: "red", with: "blue"), from: [original]),
                    limits: .unlimited
                )
            )
            #expect(try await repository.picture(links[0].key, of: result) == picture)
            // Only the one that is still not there
            #expect(try await repository.findPictures(result).map(\.key) == [links[1].key])
            try await repository.delete(original)
            #expect(try await repository.picture(links[0].key, of: result) == picture)
            try await repository.delete(result)
            #expect(originals(folder).isEmpty)
        }
    }

    @Test func limitsWaitForTheChanges() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let old = try #require(await repository.add(capture("old", minutesAgo: 60 * 24 * 40), limits: .unlimited))
        for number in 1...4 { _ = try await repository.add(capture("text \(number)", minutesAgo: Double(10 - number)), limits: .unlimited) }
        await repository.keep([old])
        let limits = RetentionLimits(count: 2, days: 30)
        try await repository.enforce(limits, at: noon)
        #expect(try await repository.list(ClipQuery()).items.map(\.snippet) == ["text 4", "text 3", "old"])
        _ = try await repository.add(capture("text 5"), limits: limits)
        #expect(try await repository.list(ClipQuery()).items.map(\.snippet) == ["text 5", "text 4", "old"])
        await repository.keep([])
        try await repository.enforce(limits, at: noon)
        #expect(try await repository.list(ClipQuery()).items.map(\.snippet) == ["text 5", "text 4"])
    }
}
