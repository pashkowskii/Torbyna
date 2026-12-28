import Foundation
import GRDB
import Synchronization
import Testing

@testable import TorbynaCore

private let standard = RetentionLimits(count: 500, days: 30)

extension DatabaseClipRepository {
    fileprivate func snippets(_ text: String = "", _ filter: ClipFilter = .all) async throws -> [String] {
        try await list(ClipQuery(text: text, filter: filter)).items.map(\.snippet)
    }
}

struct TextHistoryTests {
    @Test func repeatMovesUpWithoutDuplicate() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let first = try await repository.add(capture("A", minutesAgo: 3, source: "Mail"), limits: standard)
        try await repository.add(capture("B", minutesAgo: 2), limits: standard)
        let again = try #require(await repository.add(capture("A", minutesAgo: 1, source: "Slack"), limits: standard))
        #expect(first == again)
        #expect(try await repository.snippets() == ["A", "B"])
        #expect(try await repository.item(again).sourceName == "Slack")
        // The list knows the app too, to show its icon.
        try await repository.add(
            ClipCapture(.text("with an app"), sourceBundleID: "dev.example.app", sourceName: "App", date: noon + 60),
            limits: .unlimited
        )
        #expect(try await repository.list(ClipQuery()).items.first?.sourceBundleID == "dev.example.app")
        #expect(try await repository.snippets("slack") == ["A"])
        #expect(try await repository.snippets("mail").isEmpty)
    }

    /// A copy may be written later than the ones after it.
    @Test func olderRepeatDoesNotMoveItemBack() async throws {
        let repository = try DatabaseClipRepository.temporary()
        try await repository.add(capture("A", minutesAgo: 1, source: "Slack"), limits: standard)
        try await repository.add(capture("B", minutesAgo: 2), limits: standard)
        let id = try #require(await repository.add(capture("A", minutesAgo: 3, source: "Mail"), limits: standard))
        let item = try await repository.item(id)
        #expect(item.lastCopiedAt == noon - 60 && item.sourceName == "Slack")
        #expect(try await repository.snippets() == ["A", "B"])
        #expect(try await repository.snippets("slack") == ["A"])
        #expect(try await repository.firstCopyDate() == noon - 180)
    }

    @Test func onlyExactTextIsDuplicate() async throws {
        let repository = try DatabaseClipRepository.temporary()
        // The last two look the same, but their bytes differ.
        let texts = ["a", "A", " a", "a\n", "a\r\n", "\ta", "\u{439}", "\u{438}\u{306}"]
        for text in texts { try await repository.add(capture(text), limits: standard) }
        #expect(try await repository.list(ClipQuery()).items.count == texts.count)
    }

    @Test(arguments: ["\n\t  if x {\r\n\t\treturn  \n}\n", " \t\n", "a\u{0}b", "e\u{301}", "👩‍💻", "ghp_madeUpTokenThatIsAlsoSaved"])
    func everythingIsSavedExactly(_ text: String) async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(capture(text), limits: standard))
        #expect(try await Array(repository.item(id).text!.utf8) == Array(text.utf8))
    }

    @Test func largeTextIsSavedAndEmptyIsSkipped() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let text = String(repeating: "ab ", count: 1 << 20)
        let id = try #require(await repository.add(capture(text), limits: standard))
        #expect(try await repository.item(id).text == text)
        #expect(try await repository.add(capture(""), limits: standard) == nil)
        #expect(try await repository.list(ClipQuery()).items.count == 1)
    }

    @Test func manualTypeSurvivesRepeatAndResets() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let id = try #require(await repository.add(capture("const x = 42;"), limits: standard))
        #expect(try await repository.item(id).type == .code(nil))
        try await repository.setManualType(.code(.typescript), id: id)
        try await repository.add(capture("const x = 42;"), limits: standard)
        #expect(try await repository.item(id).type == .code(.typescript))
        #expect(try await repository.snippets("", .language(.typescript)).count == 1)
        try await repository.setManualType(nil, id: id)
        let item = try await repository.item(id)
        #expect(item.type == .code(nil) && !item.isManual)
    }

    @Test func searchFindsPartsLiterally() async throws {
        let repository = try DatabaseClipRepository.temporary()
        for text in ["func ListDealHistory()", "std::vector", "say \"hi\" 100%_*", "МІЙ ЇЖАК"] {
            try await repository.add(capture(text), limits: standard)
        }
        // A file name on disk often keeps "ї" as two characters.
        try await repository.add(ClipCapture(.files([URL(filePath: "/tmp/Зві\u{438}\u{306}.pdf")]), date: noon), limits: standard)
        #expect(try await repository.snippets("DealHist") == ["func ListDealHistory()"])
        #expect(try await repository.snippets("::") == ["std::vector"])
        // Quotation marks around a phrase are not searched. Doubled ones are.
        #expect(try await repository.snippets("\"\"hi\"\"") == ["say \"hi\" 100%_*"])
        #expect(try await repository.snippets("%_*") == ["say \"hi\" 100%_*"])
        #expect(try await repository.snippets("їжак") == ["МІЙ ЇЖАК"])
        #expect(try await repository.snippets("звій", .kind(.file)).count == 1)
        #expect(try await repository.snippets("'; DROP TABLE clipboard_items; --").isEmpty)
    }

    @Test func missingItemsAreReported() async throws {
        let repository = try DatabaseClipRepository.temporary()
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.item(UUID()) }
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.delete(UUID()) }
        await #expect(throws: ClipRepositoryError.itemNotFound) { try await repository.setPinned(true, id: UUID(), at: noon) }
    }
}

struct RetentionTests {
    @Test func countLimitKeepsPinnedAndNewest() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let pinned = try #require(await repository.add(capture("A", minutesAgo: 1000), limits: standard))
        try await repository.setPinned(true, id: pinned, at: noon)
        for index in 1...501 { try await repository.add(capture("item \(index)", minutesAgo: Double(600 - index)), limits: standard) }
        let items = try await repository.snippets()
        #expect(items.count == 501)
        #expect(items.first == "A" && items[1] == "item 501" && items.last == "item 2")
    }

    @Test func unlimitedKeepsEverything() async throws {
        let repository = try DatabaseClipRepository.temporary()
        for index in 1...501 { try await repository.add(capture("item \(index)", minutesAgo: Double(index) * 1440), limits: .unlimited) }
        #expect(try await repository.snippets().count == 501)
    }

    @Test func oldUnpinnedItemWaitsForNextCleanup() async throws {
        let repository = try DatabaseClipRepository.temporary()
        let old = try #require(await repository.add(capture("old", minutesAgo: 31 * 1440), limits: .unlimited))
        try await repository.setPinned(true, id: old, at: noon)
        try await repository.enforce(standard, at: noon)
        try await repository.setPinned(false, id: old, at: noon)
        #expect(try await repository.snippets() == ["old"])
        try await repository.add(capture("new"), limits: standard)
        #expect(try await repository.snippets() == ["new"])
    }

    @Test func clearKeepsPinnedUnlessAsked() async throws {
        let repository = try DatabaseClipRepository.temporary([makeItem("a", pinnedMinutesAgo: 1), makeItem("b")])
        try await repository.clear(includingKept: false)
        #expect(try await repository.snippets() == ["a"])
        try await repository.clear(includingKept: true)
        #expect(try await repository.list(ClipQuery()).historyIsEmpty)
    }
}

struct AttachmentTests {
    @Test func sameImageIsStoredOnceAndRemovedWithItem() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let storage = folder.appending(path: "Storage")
            let data = pngData()
            let id = try #require(await repository.add(ClipCapture(.image(data), sourceName: "Browser", date: noon), limits: standard))
            for _ in 0..<9 { #expect(try await repository.add(ClipCapture(.image(data), date: noon), limits: standard) == id) }
            try await repository.add(ClipCapture(.image(pngData(gray: 0.9)), date: noon), limits: standard)
            #expect(try await repository.snippets("", .kind(.image)) == ["40 × 20", "40 × 20"])
            #expect(try await repository.payload(id) == .image(data))
            #expect(try await repository.item(id).content == .image(ImageInfo(width: 40, height: 20, byteCount: data.count)))
            #expect(try await repository.thumbnail(id, maxPixelSize: 10).width == 10)
            #expect(files(in: storage).count == 2)
            try await repository.delete(id)
            #expect(files(in: storage).count == 1)
            try await repository.clear(includingKept: true)
            #expect(files(in: storage).isEmpty)
        }
    }

    @Test func limitsRemoveOriginalsToo() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            try await repository.add(ClipCapture(.image(pngData()), date: noon), limits: standard)
            try await repository.add(capture("newer", minutesAgo: -1), limits: RetentionLimits(count: 1, days: nil))
            #expect(try await repository.snippets() == ["newer"])
            #expect(files(in: folder.appending(path: "Storage")).isEmpty)
        }
    }

    @Test func lostOriginalIsReportedAndRestoredByNextCopy() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(ClipCapture(.image(pngData()), date: noon), limits: standard))
            try FileManager.default.removeItem(at: folder.appending(path: "Storage"))
            await #expect(throws: ClipRepositoryError.imageUnavailable) { try await repository.payload(id) }
            await #expect(throws: ClipRepositoryError.imageUnavailable) { try await repository.thumbnail(id, maxPixelSize: 10) }
            #expect(try await repository.snippets() == ["40 × 20"])
            try await repository.add(ClipCapture(.image(pngData()), date: noon), limits: standard)
            #expect(try await repository.payload(id) == .image(pngData()))
        }
    }

    @Test func leftoversAreRemovedAtNextOpening() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(ClipCapture(.image(pngData()), date: noon), limits: standard))
            try await repository.close()
            let storage = folder.appending(path: "Storage")
            try FileManager.default.createDirectory(at: storage.appending(path: "Staging"), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: storage.appending(path: "Staging/unfinished"))
            try Data("x".utf8).write(to: storage.appending(path: "Originals/unused"))
            let reopened = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(files(in: storage).count == 1)
            #expect(try await reopened.payload(id) == .image(pngData()))
        }
    }

    @Test func damagedImageIsSkipped() async throws {
        let repository = try DatabaseClipRepository.temporary()
        #expect(try await repository.add(ClipCapture(.image(Data("not an image".utf8)), date: noon), limits: standard) == nil)
        #expect(try await repository.list(ClipQuery()).historyIsEmpty)
    }

    @Test func renamedFileIsFoundAndNeverTouched() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder.appending(path: "History"), keys: keys)
            let file = folder.appending(path: "report.pdf")
            let other = folder.appending(path: "notes.txt")
            try Data("made-up".utf8).write(to: file)
            try Data("made-up".utf8).write(to: other)
            let id = try #require(await repository.add(ClipCapture(.files([file, other]), date: noon), limits: standard))
            #expect(try await repository.add(ClipCapture(.files([file, other]), date: noon), limits: standard) == id)
            #expect(try await repository.snippets("REPORT") == ["report.pdf, notes.txt"])
            let renamed = folder.appending(path: "final.pdf")
            try FileManager.default.moveItem(at: file, to: renamed)
            guard case .files(let urls) = try await repository.item(id).content else {
                Issue.record("Not files")
                return
            }
            #expect(urls.map(\.lastPathComponent) == ["final.pdf", "notes.txt"])
            try await repository.setManualType(ClipType(.text), id: id)
            #expect(try await repository.item(id).type == ClipType(.file))
            try await repository.delete(id)
            #expect(FileManager.default.fileExists(atPath: renamed.path) && FileManager.default.fileExists(atPath: other.path))
        }
    }

    /// The files are on a network disk that does not answer.
    @Test func silentDiskDoesNotHoldUpTheHistory() async throws {
        let disk = DispatchQueue(label: "Silent disk")
        let repository = try DatabaseClipRepository(DatabaseManager.temporary(), disk: disk)
        let copy = ClipCapture(.files([URL(filePath: "/Volumes/Made up/1.png")]), date: noon)
        let id = try #require(await repository.add(copy, limits: standard))
        try await repository.saveImageFileText("made up", secretAreas: [], for: #require(await repository.nextUnreadImageFile()))
        let calls: [@Sendable () async throws -> Void] = [
            { _ = try await repository.item(id) }, { _ = try await repository.payload(id) }, { _ = try await repository.checkFiles(id) },
            // After another copy the picture has to be read again.
            { try await repository.add(copy, limits: standard) }, { _ = try await repository.nextUnreadImageFile() }
        ]
        for (number, call) in calls.enumerated() {
            let isDone = Mutex(false)
            disk.suspend()
            let task = Task {
                try await call()
                isDone.withLock { $0 = true }
            }
            try await Task.sleep(for: .milliseconds(50))
            #expect(try await repository.list(ClipQuery()).items.count == 1)
            #expect(isDone.withLock { !$0 }, "\(number)")
            disk.resume()
            try await task.value
        }
    }
}

struct DatabaseFileTests {
    @Test func reopeningKeepsEverything() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            let id = try #require(await repository.add(capture("\tconst x = 42;\n", source: "GoLand"), limits: standard))
            try await repository.setPinned(true, id: id, at: noon)
            try await repository.setManualType(.code(.typescript), id: id)
            let before = try await repository.item(id)
            try await repository.close()
            let reopened = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await reopened.item(id) == before)
            #expect(before.isManual && before.pinnedAt == noon && before.lastCopiedAt == noon && before.text == "\tconst x = 42;\n")
        }
    }

    @Test func databaseUsesWALAndIsPrivate() async throws {
        try await withFolder { folder in
            let root = folder.appending(path: "History")
            let repository = try DatabaseClipRepository(folder: root, keys: keys)
            try await repository.add(ClipCapture(.image(pngData()), date: noon), limits: standard)
            func mode(_ url: URL) throws -> Int {
                try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
            }
            let database = root.appending(path: "Database")
            #expect(files(in: database).contains("clipboard.sqlite-wal"))
            for name in files(in: database) { #expect(try mode(database.appending(path: name)) == 0o600, "\(name)") }
            for url in [root, database, root.appending(path: "Storage")] { #expect(try mode(url) == 0o700) }
            let original = try #require(
                FileManager.default.enumerator(at: root.appending(path: "Storage"), includingPropertiesForKeys: nil)?.allObjects.last
                    as? URL
            )
            #expect(try mode(original) == 0o600)
        }
    }

    @Test func damagedDatabaseStaysUntouched() async throws {
        try await withFolder { folder in
            let file = folder.appending(path: "Database/clipboard.sqlite")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let garbage = Data(repeating: 0x41, count: 8192)
            try garbage.write(to: file)
            #expect(throws: (any Error).self) { try DatabaseClipRepository(folder: folder, keys: keys) }
            #expect(try Data(contentsOf: file) == garbage)
        }
    }

    /// The app was stopped, so its latest copy is only in the log. Then somebody moved the database file away.
    private func makeHistoryWithoutDatabase(in folder: URL, _ keys: MemoryKeyStore) async throws -> (database: URL, image: UUID) {
        let running = folder.appending(path: "Running")
        let stopped = folder.appending(path: "Stopped")
        let moved = folder.appending(path: "moved.sqlite")
        let repository = try DatabaseClipRepository(folder: running, keys: keys)
        let image = try #require(await repository.add(ClipCapture(.image(pngData()), date: noon), limits: .unlimited))
        try await repository.add(capture("copied last", minutesAgo: -1), limits: .unlimited)
        try FileManager.default.copyItem(at: running, to: stopped)
        try FileManager.default.moveItem(at: stopped.appending(path: "Database/clipboard.sqlite"), to: moved)
        return (moved, image)
    }

    @Test func restOfAMovedDatabaseIsSetAside() async throws {
        try await withFolder { root in
            let keys = MemoryKeyStore()
            let (moved, image) = try await makeHistoryWithoutDatabase(in: root, keys)
            let folder = root.appending(path: "Stopped")
            let aside = folder.appending(path: "Set Aside 1")
            let left = files(in: folder.appending(path: "Storage"))
            for launch in 1...3 {
                let repository = try DatabaseClipRepository(folder: folder, keys: keys)
                #expect(try await repository.list(ClipQuery()).items.count == launch - 1)
                try await repository.add(ClipCapture(.image(pngData(width: 40 + launch)), date: noon), limits: .unlimited)
                try await repository.close()
                #expect(files(in: aside) == (left + ["clipboard.sqlite-wal"]).sorted())
            }
            #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "Set Aside 2").path))
            // The old history is whole when its parts are together again.
            for name in ["Database", "Storage"] {
                try FileManager.default.removeItem(at: folder.appending(path: name))
                try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
            }
            try FileManager.default.moveItem(at: moved, to: folder.appending(path: "Database/clipboard.sqlite"))
            try FileManager.default.moveItem(
                at: aside.appending(path: "clipboard.sqlite-wal"),
                to: folder.appending(path: "Database/clipboard.sqlite-wal")
            )
            try FileManager.default.moveItem(at: aside.appending(path: "Originals"), to: folder.appending(path: "Storage/Originals"))
            let old = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await old.snippets() == ["copied last", "40 × 20"])
            #expect(try await old.payload(image) == .image(pngData()))
        }
    }

    @Test func restOfAMovedDatabaseStaysInPlaceWithoutTheKey() async throws {
        try await withFolder { root in
            let keys = MemoryKeyStore()
            let folder = root.appending(path: "Stopped")
            _ = try await makeHistoryWithoutDatabase(in: root, keys)
            let before = files(in: folder)
            keys.lockKeychain(true)
            #expect(throws: ClipRepositoryError.keyUnavailable) { try DatabaseClipRepository(folder: folder, keys: keys) }
            #expect(files(in: folder) == before)
        }
    }

    @Test func newerDatabaseIsNotOpened() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            try await repository.add(capture("a"), limits: standard)
            try await repository.close()
            let path = folder.appending(path: "Database/clipboard.sqlite").path
            let queue = try DatabaseQueue(path: path, configuration: DatabaseManager.configuration(#require(try keys.load())))
            try await queue.write { try $0.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('99-future')") }
            #expect(throws: ClipRepositoryError.newerDatabase) { try DatabaseClipRepository(folder: folder, keys: keys) }
            #expect(try await queue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM clipboard_items") } == 1)
        }
    }

    /// The first migration with data, then the second one. Released migrations must keep working like this.
    @Test func secondMigrationKeepsData() throws {
        let queue = try DatabaseQueue()
        try Migrations.migrator.migrate(queue, upTo: "1-history")
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, createdAt, lastCopiedAt, updatedAt)
                    VALUES ('\(UUID().uuidString)', 'a', 'a', 'a', 'h', 'text', '2026-12-22', '2026-12-22', '2026-12-22')
                    """
            )
        }
        for _ in 0..<2 { try Migrations.migrator.migrate(queue) }
        #expect(try queue.read { try String.fetchAll($0, sql: "SELECT content FROM clipboard_items") } == ["a"])
    }
}

struct RecordingStoreTests {
    @Test func stateSurvivesRestart() throws {
        let suite = temporarySuite()
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RecordingStore(defaults)
        #expect(store.load(at: noon) == .neverEnabled)
        for state in [RecordingState.on, .off, .paused(until: nil)] {
            store.save(state)
            #expect(store.load(at: noon.addingTimeInterval(9_999_999)) == state)
        }
        let end = noon.addingTimeInterval(900)
        store.save(.paused(until: end))
        #expect(store.load(at: end.addingTimeInterval(-1)) == .paused(until: end))
        #expect(store.load(at: end) == .on)
    }
}
