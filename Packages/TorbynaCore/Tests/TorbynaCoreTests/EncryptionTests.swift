import CryptoKit
import Foundation
import GRDB
import Testing
@testable import TorbynaCore

struct EncryptionTests {
    private let secret = "made-up secret їжак 12345"

    /// Everything on disk under the folder, including the log of the database.
    private func bytes(in folder: URL) throws -> Data {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return all.reduce(into: Data()) { $0 += (try? Data(contentsOf: $1)) ?? Data() }
    }

    private func database(_ folder: URL) -> URL { folder.appending(path: "Database/clipboard.sqlite") }

    /// A history without encryption: a plain database in WAL mode and plain originals.
    private func makePlainHistory(in folder: URL) async throws -> [ClipItem] {
        try FileManager.default.createDirectory(at: database(folder).deletingLastPathComponent(), withIntermediateDirectories: true)
        let pool = try DatabasePool(path: database(folder).path)
        try Migrations.migrator.migrate(pool)
        let temporary = AttachmentStorage(folder: folder.appending(path: "Temporary"), key: SymmetricKey(size: .bits256))
        let repository = try DatabaseClipRepository(DatabaseManager(writer: pool, storage: temporary))
        let id = try #require(await repository.add(capture("\t\(secret)\r\n", minutesAgo: 3, source: "GoLand"), limits: .unlimited))
        try await repository.setPinned(true, id: id, at: noon)
        let code = try #require(await repository.add(capture("const x = 42;", minutesAgo: 2), limits: .unlimited))
        try await repository.setManualType(.code(.typescript), id: code)
        try await repository.markUsed(code, at: noon)
        try await repository.add(ClipCapture(.files([folder.appending(path: "report.pdf")]), date: noon), limits: .unlimited)
        try await repository.add(ClipCapture(.image(pngData()), date: noon), limits: .unlimited)
        for index in 0..<200 { try await repository.add(capture("item \(index)", minutesAgo: Double(index + 10)), limits: .unlimited) }
        try await repository.close()
        try FileManager.default.removeItem(at: folder.appending(path: "Temporary"))
        let original = folder.appending(path: "Storage/" + AttachmentStorage.relativePath(AttachmentStorage.hash(pngData())))
        try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pngData().write(to: original)
        return try await items(in: DatabaseClipRepository(DatabaseManager(writer: DatabaseQueue(path: database(folder).path), storage: temporary)))
    }

    private func items(in repository: DatabaseClipRepository) async throws -> [ClipItem] {
        var result: [ClipItem] = []
        for summary in try await repository.list(ClipQuery()).items { result.append(try await repository.item(summary.id)) }
        return result
    }

    @Test func nothingReadableIsOnDisk() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: MemoryKeyStore())
            try await repository.add(capture(secret), limits: .unlimited)
            let id = try #require(await repository.add(ClipCapture(.image(pngData()), date: noon), limits: .unlimited))
            let written = try bytes(in: folder)
            #expect(written.count > 4096)
            for text in [secret, "made-up", "SQLite format 3", "clipboard_items"] { #expect(written.range(of: Data(text.utf8)) == nil, "\(text)") }
            #expect(written.range(of: pngData().prefix(16)) == nil)
            #expect(try await repository.payload(id) == .image(pngData()))
        }
    }

    @Test func plainHistoryIsEncryptedWithoutLosses() async throws {
        try await withFolder { folder in
            let before = try await makePlainHistory(in: folder)
            #expect(before.count == 204)
            #expect(try bytes(in: folder).range(of: Data(secret.utf8)) != nil)
            let keys = MemoryKeyStore()
            for _ in 0..<2 {
                let repository = try DatabaseClipRepository(folder: folder, keys: keys)
                #expect(try await items(in: repository) == before)
                #expect(try await repository.list(ClipQuery(text: "ЇЖАК")).items.count == 1)
                #expect(try await repository.list(ClipQuery(text: "\"item 19\"")).items.count == 11)
                let image = try #require(before.first { $0.type.kind == .image })
                #expect(try await repository.payload(image.id) == .image(pngData()))
                try await repository.close()
                let written = try bytes(in: folder)
                #expect(written.range(of: Data(secret.utf8)) == nil && written.range(of: pngData().prefix(16)) == nil)
                // Only the database and its own log are left.
                #expect(files(in: folder.appending(path: "Database")).allSatisfy { $0.hasPrefix("clipboard.sqlite") })
            }
        }
    }

    /// An update stops the running app, so the latest copies are still only in the log.
    @Test func copiesInTheLogAreNotLost() async throws {
        try await withFolder { folder in
            let running = folder.appending(path: "Running"), stopped = folder.appending(path: "Stopped")
            let before = try await makePlainHistory(in: running)
            let pool = try DatabasePool(path: database(running).path)
            let temporary = AttachmentStorage(folder: folder.appending(path: "Temporary"), key: SymmetricKey(size: .bits256))
            let repository = try DatabaseClipRepository(DatabaseManager(writer: pool, storage: temporary))
            try await repository.add(capture("copied last", minutesAgo: -1), limits: .unlimited)
            try FileManager.default.copyItem(at: running, to: stopped)
            #expect(try Data(contentsOf: URL(filePath: database(stopped).path + "-wal")).count > 0)
            let encrypted = try DatabaseClipRepository(folder: stopped, keys: MemoryKeyStore())
            let after = try await items(in: encrypted)
            #expect(after.count == before.count + 1 && after.contains { $0.text == "copied last" })
            withExtendedLifetime(pool) {}
        }
    }

    @Test func interruptedEncryptionStartsAgain() async throws {
        try await withFolder { folder in
            let before = try await makePlainHistory(in: folder)
            let file = database(folder), other = file.deletingLastPathComponent()
            // The app stopped while copying and right before the replacement.
            try Data("unfinished".utf8).write(to: other.appending(path: "clipboard.encrypting.sqlite"))
            try FileManager.default.linkItem(at: file, to: other.appending(path: "clipboard.unencrypted.sqlite"))
            let keys = MemoryKeyStore()
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await items(in: repository) == before)
            try await repository.close()
            // The app stopped right after the replacement.
            try Data("plain".utf8).write(to: other.appending(path: "clipboard.unencrypted.sqlite"))
            #expect(try await items(in: DatabaseClipRepository(folder: folder, keys: keys)) == before)
            #expect(!files(in: other).contains("clipboard.unencrypted.sqlite"))
        }
    }

    @Test func damagedPlainDatabaseIsNotReplaced() async throws {
        try await withFolder { folder in
            _ = try await makePlainHistory(in: folder)
            var data = try Data(contentsOf: database(folder))
            for index in 8192..<(data.count - 4096) { data[index] = 0x41 }
            try data.write(to: database(folder))
            #expect(throws: (any Error).self) { try DatabaseClipRepository(folder: folder, keys: MemoryKeyStore()) }
            #expect(try Data(contentsOf: database(folder)) == data)
        }
    }

    @Test func databaseOpenElsewhereIsNotReplaced() async throws {
        try await withFolder { folder in
            _ = try await makePlainHistory(in: folder)
            let other = try DatabasePool(path: database(folder).path)
            try await other.write { try $0.execute(sql: "UPDATE clipboard_items SET usageCount = 7") }
            #expect(throws: (any Error).self) { try DatabaseClipRepository(folder: folder, keys: MemoryKeyStore()) }
            #expect(try DatabaseEncryption.state(of: database(folder)) == .plain)
            #expect(try await other.read { try Int.fetchOne($0, sql: "SELECT MIN(usageCount) FROM clipboard_items") } == 7)
        }
    }

    @Test func withoutTheKeyNothingChanges() async throws {
        try await withFolder { folder in
            let keys = MemoryKeyStore()
            let repository = try DatabaseClipRepository(folder: folder, keys: keys)
            try await repository.add(capture(secret), limits: .unlimited)
            try await repository.add(ClipCapture(.image(pngData()), date: noon), limits: .unlimited)
            try await repository.close()
            let before = try bytes(in: folder)
            let empty = MemoryKeyStore()
            #expect(throws: ClipRepositoryError.keyUnavailable) { try DatabaseClipRepository(folder: folder, keys: empty) }
            // No new key: it would hide that the old one is lost.
            #expect(try empty.load() == nil)
            keys.lockKeychain(true)
            #expect(throws: ClipRepositoryError.keyUnavailable) { try DatabaseClipRepository(folder: folder, keys: keys) }
            #expect(try bytes(in: folder) == before)
            // Even a wrong key leaves everything readable with the right one.
            #expect(throws: (any Error).self) { try DatabaseClipRepository(folder: folder, keys: MemoryKeyStore(.random())) }
            keys.lockKeychain(false)
            let reopened = try DatabaseClipRepository(folder: folder, keys: keys)
            #expect(try await reopened.list(ClipQuery(text: "secret")).items.count == 1)
            let image = try #require(await reopened.list(ClipQuery(filter: .kind(.image))).items.first)
            #expect(try await reopened.payload(image.id) == .image(pngData()))
        }
    }

    @Test func plainHistoryIsNotEncryptedWithoutSavedKey() async throws {
        try await withFolder { folder in
            _ = try await makePlainHistory(in: folder)
            let before = try Data(contentsOf: database(folder))
            let keys = MemoryKeyStore()
            keys.lockKeychain(true)
            #expect(throws: ClipRepositoryError.keyUnavailable) { try DatabaseClipRepository(folder: folder, keys: keys) }
            #expect(try Data(contentsOf: database(folder)) == before)
        }
    }

    @Test func swappedOrChangedOriginalIsNotShown() async throws {
        try await withFolder { folder in
            let storage = AttachmentStorage(folder: folder, key: HistoryKey.random().imageKey)
            try storage.write(pngData(), hash: "aa11")
            try storage.write(pngData(gray: 0.9), hash: "bb22")
            #expect(try storage.read("aa11") == pngData())
            try FileManager.default.removeItem(at: storage.url("aa11"))
            try FileManager.default.copyItem(at: storage.url("bb22"), to: storage.url("aa11"))
            #expect(throws: (any Error).self) { try storage.read("aa11") }
        }
    }

    /// Uses its own entry in the keychain and removes it.
    @Test func keychainKeepsTheKey() throws {
        let store = KeychainKeyStore(service: "io.github.pashkowskii.Torbyna.tests.\(UUID().uuidString)")
        defer { store.remove() }
        #expect(try store.load() == nil)
        let key = HistoryKey.random()
        try store.save(key)
        #expect(try store.load() == key)
        // An existing key is never replaced.
        #expect(throws: ClipRepositoryError.keyUnavailable) { try store.save(.random()) }
        #expect(try store.load() == key)
        #expect(key.databasePassphrase.count == 67 && HistoryKey.random() != key)
    }
}
