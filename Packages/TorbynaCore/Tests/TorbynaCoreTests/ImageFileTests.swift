import AppKit
import GRDB
import Testing

@testable import TorbynaCore

/// Pictures among copied files. All of them are made up and lie in a temporary folder.
struct ImageFileTests {
    private func picture(_ name: String, in folder: URL, width: Int = 40, height: Int = 20) throws -> URL {
        let url = folder.appending(path: name)
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    private func note(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        try Data("made up".utf8).write(to: url)
        return url
    }

    private func add(_ urls: [URL], to repository: DatabaseClipRepository, isConcealed: Bool = false) async throws -> UUID {
        try #require(
            await repository.add(ClipCapture(.files(urls), sourceName: "Finder", isConcealed: isConcealed, date: noon), limits: .unlimited)
        )
    }

    private func row(_ id: UUID, _ repository: DatabaseClipRepository) async throws -> ClipSummary {
        try #require(await repository.list(ClipQuery()).items.first { $0.id == id })
    }

    private let area = ImageArea(x: 0.1, y: 0.2, width: 0.3, height: 0.1)

    @Test func rowTellsWhatWasCopied() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            let a = try picture("a, b.png", in: folder)
            let b = try picture("b.PNG", in: folder)
            let text = try note("c.txt", in: folder)
            let other = try note("d.txt", in: folder)
            let sets: [([URL], FileSet, Bool)] = [
                ([a], .single(isImage: true), true), ([text], .single(isImage: false), false), ([a, b], .images, true),
                ([text, other], .files, false), ([text, a, b], .mixed, true)
            ]
            for (urls, set, hasPicture) in sets {
                let id = try await add(urls, to: repository)
                let row = try await row(id, repository)
                let item = try await repository.item(id)
                #expect(row.fileSet == set && row.hasPicture == hasPicture && item.fileSet == set)
                #expect(ClipSummary(item).fileSet == set)
            }
            // A comma in a name does not make two files of one.
            let single = try await row(add([a], to: repository), repository)
            #expect(single.fileNames == ["a, b.png"])
        }
    }

    @Test func picturesOfFilesAreShown() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            let text = try note("c.txt", in: folder)
            let wide = try picture("wide.png", in: folder, width: 400, height: 100)
            let tall = try picture("tall.png", in: folder, width: 50, height: 100)
            let fake = try note("fake.png", in: folder)
            let id = try await add([text, wide, tall, fake], to: repository)
            #expect(try await repository.item(id).filePictures == [1: [], 2: [], 3: []])
            // The row shows the first picture and not the first file.
            #expect(try await repository.thumbnail(id, maxPixelSize: 80).width == 80)
            #expect(try await repository.fileImage(id, at: 2, maxPixelSize: 50).height == 50)
            for place in [0, 3, 9] {
                await #expect(throws: ClipRepositoryError.self) { try await repository.fileImage(id, at: place, maxPixelSize: 50) }
            }
            // A moved file is found, a deleted one is not, and the user's files stay as they are.
            try FileManager.default.moveItem(at: tall, to: folder.appending(path: "moved.png"))
            #expect(try await repository.fileImage(id, at: 2, maxPixelSize: 50).height == 50)
            try FileManager.default.removeItem(at: wide)
            await #expect(throws: ClipRepositoryError.self) { try await repository.fileImage(id, at: 1, maxPixelSize: 50) }
        }
    }

    @Test func manyPicturesAtOnceAreAllShown() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            let urls = try (0..<30).map { try picture("\($0).png", in: folder, width: 100 + $0, height: 10) }
            let id = try await add(urls, to: repository)
            let count = try await withThrowingTaskGroup(of: Int.self) { group in
                for place in urls.indices { group.addTask { try await repository.fileImage(id, at: place, maxPixelSize: 60).width } }
                return try await group.reduce(0) { $0 + ($1 == 60 ? 1 : 0) }
            }
            #expect(count == 30)
        }
    }

    @Test func textOfPictureFilesIsFoundAndForgotten() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            let id = try await add([note("c.txt", in: folder), picture("a.png", in: folder)], to: repository)
            // The readers do not take each other's files.
            let text = try #require(await repository.nextUnreadFile())
            let image = try #require(await repository.nextUnreadImageFile())
            #expect(text.url.lastPathComponent == "c.txt" && image.url.lastPathComponent == "a.png" && image.imageData() != nil)
            try await repository.saveFileText("contract", for: text)
            try await repository.saveImageFileText("first line\npassword: made-up-1", secretAreas: [area], for: image)
            #expect(try await repository.nextUnreadFile() == nil)
            #expect(try await repository.nextUnreadImageFile() == nil)

            func found(_ text: String) async throws -> ClipSummary? { try await repository.list(ClipQuery(text: text)).items.first }
            let match = try #require(await found("password"))
            #expect(match.match == "password: made-up-1" && !match.secrets.isEmpty && match.hiddenAreas == [area] && match.hasSecrets)
            #expect(try await repository.item(id).filePictures == [1: [area]])

            try await repository.removeFileTexts()
            #expect(try await found("contract") == nil)
            #expect(try await found("first") != nil)
            // Without the text the password on the picture stays hidden.
            try await repository.removeImageFileTexts()
            #expect(try await found("first") == nil)
            #expect(try await row(id, repository).hiddenAreas == [area])
            #expect(try await repository.nextUnreadImageFile() != nil)
        }
    }

    @Test func singlePictureHasItsText() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            let id = try await add([picture("a.png", in: folder)], to: repository)
            try await repository.saveImageFileText("made-up words", secretAreas: [], for: #require(await repository.nextUnreadImageFile()))
            #expect(try await repository.item(id).imageText == "made-up words")
            let concealed = try await add([picture("b.png", in: folder)], to: repository, isConcealed: true)
            #expect(try await repository.item(concealed).filePictures == [0: [.whole]])
            #expect(try await row(concealed, repository).hiddenAreas == [.whole])
        }
    }

    @Test func onlyPicturesThatMayHaveAPasswordAreReadAgain() async throws {
        try await withFolder { folder in
            let database = try DatabaseManager.temporary()
            let repository = try DatabaseClipRepository(database)
            _ = try await add([picture("a.png", in: folder), picture("b.png", in: folder), note("c.txt", in: folder)], to: repository)
            for text in ["usual words", "DB_PASSWORD=Qw7(x9!kLm"] {
                try await repository.saveImageFileText(text, secretAreas: [], for: #require(await repository.nextUnreadImageFile()))
            }
            try await repository.saveFileText("contract", for: #require(await repository.nextUnreadFile()))
            let old = try await database.writer.write { db in
                try db.execute(sql: "UPDATE file_texts SET version = ? WHERE position < 2", arguments: [TextRecognizer.textVersion])
                return try Int.fetchOne(db, sql: "SELECT version FROM file_texts WHERE position = 2")
            }
            try await repository.keepImageTexts()
            #expect(try await repository.nextUnreadImageFile()?.url.lastPathComponent == "b.png")
            #expect(
                try await database.writer.read {
                    try [Int].init(Int.fetchCursor($0, sql: "SELECT version FROM file_texts ORDER BY position"))
                } == [TextRecognizer.version, TextRecognizer.textVersion, old]
            )
        }
    }

    @Test func changedPictureIsReadAgain() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository.temporary()
            let url = try picture("a.png", in: folder)
            let id = try await add([url], to: repository)
            #expect(try await repository.checkFiles(id) == false)
            try await repository.saveImageFileText("old", secretAreas: [area], for: #require(await repository.nextUnreadImageFile()))
            #expect(try await repository.checkFiles(id) == false)
            #expect(try await repository.nextUnreadImageFile() == nil)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -5_000)], ofItemAtPath: url.path)
            #expect(try await repository.checkFiles(id))
            // Until it is read the old places stay hidden.
            #expect(try await repository.item(id).filePictures == [0: [area]])
            try await repository.saveImageFileText(nil, secretAreas: [], for: #require(await repository.nextUnreadImageFile()))
            // It could not be opened, so it is tried again. A deleted one is not.
            #expect(try await repository.checkFiles(id))
            try FileManager.default.removeItem(at: url)
            try await repository.saveImageFileText(nil, secretAreas: [], for: #require(await repository.nextUnreadImageFile()))
            #expect(try await repository.checkFiles(id) == false)
        }
    }

    @Test func migrationFindsPictures() throws {
        let queue = try DatabaseQueue()
        try Migrations.migrator.migrate(queue, upTo: "12-pictures")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                    VALUES ('A', NULL, 'a.png, b.txt', 'a.png / b.txt', 'x', 'file', '2026-01-01', '2026-01-01', '2026-01-01')
                    """
            )
            for (place, name) in ["a.png", "b.txt", "C.HEIC"].enumerated() {
                try db.execute(
                    sql: "INSERT INTO item_files (itemID, position, path, name) VALUES ('A', ?, ?, ?)",
                    arguments: [place, "/made-up/" + name, name]
                )
            }
            try db.execute(sql: "INSERT INTO file_texts (itemID, position, version, text) VALUES ('A', 0, 1, NULL), ('A', 1, 1, 'made up')")
        }
        for _ in 0..<2 { try Migrations.migrator.migrate(queue) }
        let isImage = try queue.read { try Bool.fetchAll($0, sql: "SELECT isImage FROM item_files ORDER BY position") }
        let text = try queue.read { try String.fetchOne($0, sql: "SELECT text FROM file_texts WHERE position = 1") }
        #expect(isImage == [true, false, true] && text == "made up")
    }
}
