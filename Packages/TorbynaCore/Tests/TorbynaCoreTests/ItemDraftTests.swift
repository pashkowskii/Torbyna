import Foundation
import GRDB
import Testing

@testable import TorbynaCore

/// Unfinished changes in the database. All texts are made up.
@Suite struct ItemDraftTests {
    private func styled(_ html: String) throws -> ItemDraft {
        let original = FormattedText(try HTMLReader.paragraphs(html))
        var text = EditedText(original)
        let edit = try #require(
            text.applying(.list(.numbers), to: TextSelection(TextPlace(0, 0), TextPlace(1, 1)), NumberedLists(original))
        )
        text.paragraphs.replaceSubrange(edit.range, with: edit.new)
        text.countAgain(NumberedLists(original))
        return ItemDraft(.styled(text, original: original), cursor: NSRange(location: 3, length: 2))
    }

    @Test func survivesAReopening() async throws {
        try await withFolder { folder in
            let keys = MemoryKeyStore()
            var repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let first = try #require(await repository.add(capture("tulips"), limits: .unlimited))
            let second = try #require(await repository.add(capture("roses\nlilies\nferns"), limits: .unlimited))
            let drafts: [UUID: ItemDraft?] = [
                first: ItemDraft(.plain("{\"a\": 1}", type: .code(.go)), inserted: .init([second], isConcealed: true)),
                second: try styled("<p>roses</p><p><b>lilies</b> <a href='https://example.org'>bed</a></p><ul><li>ferns</li></ul>")
            ]
            try await repository.saveDrafts(drafts, at: noon)
            try await repository.close()
            repository = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await repository.drafts() == drafts.compactMapValues(\.self))
            // The items are as they were.
            #expect(try await repository.item(first).text == "tulips")

            try await repository.saveDrafts([first: ItemDraft(.plain("new", type: nil)), second: nil as ItemDraft?], at: noon)
            #expect(try await repository.drafts() == [first: ItemDraft(.plain("new", type: nil))])
            try await repository.delete(first)
            #expect(try await repository.drafts().isEmpty)
            // The item was deleted meanwhile.
            try await repository.saveDrafts([first: ItemDraft(.plain("late", type: nil))], at: noon)
            #expect(try await repository.drafts().isEmpty)
            try await repository.close()
        }
    }

    @Test func fileIsEncrypted() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: MemoryKeyStore())
            let id = try #require(await repository.add(capture("tulips"), limits: .unlimited))
            try await repository.saveDrafts([id: ItemDraft(.plain("greenhouse", type: nil))], at: noon)
            try await repository.close()
            for name in files(in: folder) where name.hasPrefix("clipboard.sqlite") {
                #expect(try Data(contentsOf: folder.appending(path: "Database/\(name)")).range(of: Data("greenhouse".utf8)) == nil)
            }
        }
    }

    /// Also right after the start, when the app has not read the changes yet
    @Test func limitsLeaveItemsWithChanges() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(capture("oldest", minutesAgo: 90), limits: .unlimited))
        for index in 0..<4 { try await repository.add(capture("item \(index)", minutesAgo: Double(50 - index)), limits: .unlimited) }
        try await repository.saveDrafts([id: ItemDraft(.plain("changed", type: nil))], at: noon)
        try await repository.enforce(RetentionLimits(count: 2, days: nil), at: noon)
        #expect(try await repository.list(ClipQuery()).items.map(\.snippet) == ["item 3", "item 2", "oldest"])
        try await repository.saveDrafts([id: nil as ItemDraft?], at: noon)
        try await repository.enforce(RetentionLimits(count: 2, days: nil), at: noon)
        #expect(try await repository.list(ClipQuery()).items.count == 2)
    }

    @Test func migrationKeepsTheHistory() async throws {
        try await withFolder { folder in
            let file = folder.appending(path: "Database/clipboard.sqlite")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let queue = try DatabaseQueue(path: file.path, configuration: DatabaseManager.configuration(#require(try keys.load())))
            try Migrations.migrator.migrate(queue, upTo: "14-apostrophes")
            let id = UUID()
            try await queue.write { db in
                try db.execute(
                    sql: """
                        INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                        VALUES (?, 'Garden', 'Garden', 'garden', 'h', 'text', '2026-12-22 10:00:00.000', '2026-12-22 10:00:00.000', '2026-12-22 10:00:00.000')
                        """,
                    arguments: [id.uuidString]
                )
            }
            try queue.close()
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await repository.item(id).text == "Garden")
            #expect(try await repository.drafts().isEmpty)
            try await repository.saveDrafts([id: ItemDraft(.plain("Garden 2", type: nil))], at: noon)
            #expect(try await repository.drafts().count == 1)
            try await repository.close()
        }
    }

    /// Spaces, tabs, empty lines and line breaks stay what they were.
    @Test(arguments: ["one\n\n  two  words\n\tthree\n", "a\r\nb\r\n", "\nstart", "  ", "single"]) func plainTextWithAStyle(_ text: String)
        throws
    {
        let original = FormattedText.plain(text)
        let copy = EditedCopy(plain: text)
        var edited = EditedText(original)
        #expect(copy.write(edited).text.utf16.elementsEqual(text.utf16) && !edited.isStyled)
        let place = try #require(edited.paragraphs.firstIndex { !$0.content.runs.isEmpty })
        let edit = try #require(
            edited.applying(.mark(.bold), to: TextSelection(TextPlace(place, 0), TextPlace(place, 2)), NumberedLists(original))
        )
        edited.paragraphs.replaceSubrange(edit.range, with: edit.new)
        #expect(edited.isStyled)
        let result = copy.write(edited)
        #expect(result.text.utf16.elementsEqual(text.utf16) && !result.isWrittenAnew)
        guard case .formatted(let read) = FormattedText.read(result.formats, text: result.text) else { return #expect(text == "  ") }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n").map(String.init)
        #expect(read.paragraphs.map { $0.runs.map(\.text).joined() }.filter { !$0.isEmpty } == lines)
    }
}
