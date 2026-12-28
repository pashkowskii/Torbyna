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

    @Test func nothingReadableIsOnDisk() async throws {
        try await withFolder { folder in
            let repository = try DatabaseClipRepository(folder: folder, keys: MemoryKeyStore())
            try await repository.add(capture(secret), limits: .unlimited)
            let id = try #require(await repository.add(ClipCapture(.image(pngData()), date: noon), limits: .unlimited))
            let written = try bytes(in: folder)
            #expect(written.count > 4096)
            for text in [secret, "made-up", "SQLite format 3", "clipboard_items"] {
                #expect(written.range(of: Data(text.utf8)) == nil, "\(text)")
            }
            #expect(written.range(of: pngData().prefix(16)) == nil)
            #expect(try await repository.payload(id) == .image(pngData()))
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

    /// It is not a history of this app, or somebody has decrypted it.
    @Test func databaseWithoutEncryptionStaysUntouched() async throws {
        try await withFolder { folder in
            try FileManager.default.createDirectory(at: database(folder).deletingLastPathComponent(), withIntermediateDirectories: true)
            let pool = try DatabasePool(path: database(folder).path)
            try Migrations.migrator.migrate(pool)
            func contents() throws -> [Data] { try ["", "-wal"].map { try Data(contentsOf: URL(filePath: database(folder).path + $0)) } }
            let before = try contents()
            let empty = MemoryKeyStore()
            #expect(before[1].count > 0)
            #expect(throws: DatabaseError.self) { try DatabaseClipRepository(folder: folder, keys: MemoryKeyStore(.random())) }
            #expect(throws: ClipRepositoryError.keyUnavailable) { try DatabaseClipRepository(folder: folder, keys: empty) }
            #expect(try contents() == before)
            #expect(try empty.load() == nil)
            withExtendedLifetime(pool) {}
        }
    }

    @Test func swappedOrChangedOriginalIsNotShown() async throws {
        try await withFolder { folder in
            let storage = AttachmentStorage(folder: folder, key: HistoryKey.random().imageKey)
            try storage.write(pngData(), hash: "aa11")
            try storage.write(pngData(gray: 0.9), hash: "bb22")
            #expect(try storage.read("aa11") == pngData())
            try pngData().write(to: storage.url("aa11"))
            #expect(throws: (any Error).self) { try storage.read("aa11") }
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
