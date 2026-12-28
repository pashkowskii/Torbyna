import Foundation
import GRDB
import Testing

@testable import TorbynaCore

struct FormatsTests {
    private func entry(_ type: String, _ text: String) -> ClipFormats.Entry { .init(type: type, data: Data(text.utf8)) }

    private func formats(_ text: String, html: String) throws -> ClipFormats {
        try #require(ClipFormats([[entry("public.utf8-plain-text", text), entry("public.html", html)]]))
    }

    private func originals(_ folder: URL) -> [String] { files(in: folder.appending(path: "Storage")) }

    @Test func onlyRealFormattingCounts() {
        let text = entry("public.utf8-plain-text", "made-up")
        #expect(ClipFormats([]) == nil && ClipFormats([[text]]) == nil)
        #expect(
            ClipFormats([
                [
                    text, entry("org.nspasteboard.ConcealedType", ""), entry("org.chromium.source-url", "https://example.org"),
                    entry("public.utf16-external-plain-text", "x")
                ]
            ]) == nil
        )
        for type in [
            "public.html", "public.rtf", "com.apple.flat-rtfd", "org.chromium.web-custom-data", "public.url", "com.example.private",
            "dyn.ah62d4rv4gk8zkvnxnu"
        ] {
            #expect(ClipFormats([[text, entry(type, "x")]])?.items == [[text, entry(type, "x")]], "\(type)")
        }
    }

    @Test func derivedTextIsLeftToTheSystem() {
        let text = entry("public.utf8-plain-text", "a")
        let html = entry("public.html", "<b>a</b>")
        let wide = entry("public.utf16-plain-text", "w")
        #expect(ClipFormats([[text, html, wide]])?.items == [[text, html]])
        // Without the main text it is the only one, so it stays.
        #expect(ClipFormats([[wide, html], []])?.items == [[wide, html]])
    }

    @Test func returnsEveryByteAfterRestart() async throws {
        try await withFolder { folder in
            let all = Data((0...255).map { UInt8($0) })
            let saved = try #require(
                ClipFormats([
                    [
                        entry("public.utf8-plain-text", "\tодин\r\n"), .init(type: "com.example.private", data: all),
                        .init(type: "com.example.empty", data: Data())
                    ],
                    [entry("public.utf8-plain-text", "two"), entry("public.html", "<i>two</i>")]
                ])
            )
            var repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("\tодин\r\n\ntwo"), limits: .unlimited))
            #expect(try await repository.item(id).hasFormats == false)
            try await repository.setFormats(saved, id: id)
            try await repository.close()

            repository = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await repository.formats(id) == saved)
            #expect(try await repository.item(id).hasFormats)
            #expect(try await repository.list(ClipQuery()).items.map(\.hasFormats) == [true])
            #expect(try await repository.payload(id) == .text("\tодин\r\n\ntwo"))
        }
    }

    @Test func filesAreEncryptedAndTellNothing() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("made-up words"), limits: .unlimited))
            let formats = try formats("made-up words", html: "<b>made-up words</b>")
            try await repository.setFormats(formats, id: id)
            let name = try #require(originals(folder).first)
            let file = AttachmentStorage(folder: folder.appending(path: "Storage"), key: HistoryKey.random().imageKey).url(name)
            let data = try Data(contentsOf: file)
            #expect(
                data.starts(with: Data("SCI1".utf8)) && data.range(of: Data("made-up".utf8)) == nil
                    && data.range(of: Data("html".utf8)) == nil
            )
            #expect(name != AttachmentStorage.hash(try formats.encoded()))
            #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        }
    }

    @Test func sameTextTakesTheLatestFormatting() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("title", minutesAgo: 3), limits: .unlimited))
            let (bold, red) = (try formats("title", html: "<b>title</b>"), try formats("title", html: "<font color=red>title</font>"))
            try await repository.setFormats(bold, id: id)
            let first = originals(folder)
            // Nothing is written again for the same copy.
            try await repository.setFormats(bold, id: id)
            #expect(originals(folder) == first && first.count == 1)
            #expect(try await repository.add(capture("title", minutesAgo: 2), limits: .unlimited) == id)
            try await repository.setFormats(red, id: id)
            #expect(try await repository.formats(id) == red)
            #expect(originals(folder).count == 1 && originals(folder) != first)
            // A plain copy of the same text keeps the formatting.
            #expect(try await repository.add(capture("title"), limits: .unlimited) == id)
            #expect(try await repository.formats(id) == red)
        }
    }

    @Test func deletedWithTheItem() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            var ids: [UUID] = []
            for number in 0..<6 {
                let id = try #require(await repository.add(capture("text \(number)", minutesAgo: Double(60 - number)), limits: .unlimited))
                try await repository.setFormats(formats("text \(number)", html: "<b>\(number)</b>"), id: id)
                ids.append(id)
            }
            try await repository.setPinned(true, id: ids[0], at: noon)
            try await repository.delete(ids[1])
            #expect(originals(folder).count == 5)
            try await repository.deleteLater(ids[2])
            await repository.undoDeletion()
            #expect(try await repository.formats(ids[2]) != nil)
            try await repository.deleteLater(ids[2])
            try await repository.finishDeletion()
            #expect(originals(folder).count == 4)
            // The limit leaves the pinned item and one more.
            try await repository.enforce(RetentionLimits(count: 1, days: nil), at: noon)
            #expect(originals(folder).count == 2)
            try await repository.clear(includingKept: false)
            #expect(originals(folder).count == 1)
            #expect(try await repository.formats(ids[0]) != nil)
            try await repository.clear(includingKept: true)
            #expect(originals(folder).isEmpty)
        }
    }

    @Test func lateFormatsOfADeletedItemLeaveNothing() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("gone"), limits: .unlimited))
            try await repository.delete(id)
            try await repository.setFormats(formats("gone", html: "<b>gone</b>"), id: id)
            #expect(try await repository.formats(id) == nil)
            // An image has no formats either.
            let image = try #require(await repository.add(ClipCapture(.image(pngData())), limits: .unlimited))
            try await repository.setFormats(formats("x", html: "<b>x</b>"), id: image)
            #expect(try await repository.item(image).hasFormats == false && originals(folder).count == 1)
        }
    }

    @Test func openingRemovesOnlyUnusedFiles() async throws {
        try await withFolder { folder in
            var repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("kept"), limits: .unlimited))
            try await repository.setFormats(formats("kept", html: "<b>kept</b>"), id: id)
            let used = originals(folder)
            try await repository.close()
            let lost = AttachmentStorage.randomName()
            try AttachmentStorage(folder: folder.appending(path: "Storage"), key: keys.load()!.imageKey).write(
                Data("lost".utf8),
                hash: lost
            )
            #expect(originals(folder).count == 2)
            repository = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(originals(folder) == used)
            #expect(try await repository.formats(id) != nil)
        }
    }

    @Test func lostFileLeavesTheText() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("text"), limits: .unlimited))
            let bold = try formats("text", html: "<b>text</b>")
            try await repository.setFormats(bold, id: id)
            try FileManager.default.removeItem(at: folder.appending(path: "Storage/Originals"))
            await #expect(throws: (any Error).self) { try await repository.formats(id) }
            #expect(try await repository.payload(id) == .text("text"))
            // The next copy repairs it.
            try await repository.setFormats(bold, id: id)
            #expect(try await repository.formats(id) == bold)
        }
    }

    @Test func largeFormatsReturn() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("table"), limits: .unlimited))
            let big = try #require(
                ClipFormats([
                    [entry("public.utf8-plain-text", "table"), .init(type: "public.tiff", data: Data(repeating: 7, count: 20_000_000))]
                ])
            )
            try await repository.setFormats(big, id: id)
            #expect(try await repository.formats(id) == big)
        }
    }

    @Test func migrationKeepsItems() throws {
        let queue = try DatabaseQueue()
        try Migrations.migrator.migrate(queue, upTo: "10-titles")
        try queue.write {
            try $0.execute(
                sql: """
                    INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                    VALUES ('a', ' x ', 'x', 'x', 'h', 'text', '2026-12-01', '2026-12-01', '2026-12-01')
                    """
            )
        }
        for _ in 0..<2 { try Migrations.migrator.migrate(queue) }
        #expect(try queue.read { try String.fetchAll($0, sql: "SELECT content FROM clipboard_items") } == [" x "])
        #expect(try queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM item_formats") } == 0)
    }
}
