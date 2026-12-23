import Foundation
import GRDB

/// Opens the encrypted SQLite database, applies migrations and keeps the files private. Never deletes or recreates a database.
struct DatabaseManager {
    let writer: any DatabaseWriter
    let storage: AttachmentStorage

    /// Errors leave the existing files as they are.
    static func open(in folder: URL, keys: any HistoryKeyStore) throws -> DatabaseManager {
        let databaseFolder = folder.appending(path: "Database", directoryHint: .isDirectory)
        try AttachmentStorage.createPrivateFolder(folder)
        try AttachmentStorage.createPrivateFolder(databaseFolder)
        let file = databaseFolder.appending(path: "clipboard.sqlite")
        let state = try DatabaseEncryption.state(of: file)
        let key = try key(for: state, keys)
        let encryption = DatabaseEncryption(file: file, key: key)
        switch state {
        // SQLite gives the -wal and -shm files the same permissions as the database.
        case .missing: FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        case .plain: try encryption.encrypt()
        case .encrypted: break
        }

        let pool = try DatabasePool(path: file.path, configuration: DatabaseEncryption.configuration(key))
        try migrate(pool)
        let hashes = Set(try pool.read { try String.fetchAll($0, sql: "SELECT hash FROM attachments UNION ALL SELECT file FROM item_formats UNION ALL SELECT file FROM item_pictures WHERE file IS NOT NULL") })
        try encryption.removeOriginal()

        let storage = AttachmentStorage(folder: folder.appending(path: "Storage", directoryHint: .isDirectory), key: key.imageKey)
        // With a new database every original would look unused, for example after the database file was moved away.
        if state != .missing { storage.cleanUp(keeping: hashes) }
        // The history works with a file that could not be encrypted now, for example on a full disk. The next opening tries again.
        try? storage.encryptRemaining()
        return DatabaseManager(writer: pool, storage: storage)
    }

    /// A new key is made only when nothing is encrypted with an older one.
    private static func key(for state: DatabaseEncryption.FileState, _ keys: any HistoryKeyStore) throws -> HistoryKey {
        if let key = try keys.load() { return key }
        guard state != .encrypted else { throw ClipRepositoryError.keyUnavailable }
        let key = HistoryKey.random()
        try keys.save(key)
        // The history must not depend on a key that was not really saved.
        guard try keys.load() == key else { throw ClipRepositoryError.keyUnavailable }
        return key
    }

    /// A database in memory for tests and made-up data. Images go to a temporary folder.
    static func temporary() throws -> DatabaseManager {
        let queue = try DatabaseQueue()
        try migrate(queue)
        let folder = FileManager.default.temporaryDirectory.appending(path: "Torbyna-\(UUID().uuidString)", directoryHint: .isDirectory)
        return DatabaseManager(writer: queue, storage: AttachmentStorage(folder: folder, key: HistoryKey.random().imageKey))
    }

    private static func migrate(_ writer: any DatabaseWriter) throws {
        let migrator = Migrations.migrator
        guard try !writer.read(migrator.hasBeenSuperseded) else { throw ClipRepositoryError.newerDatabase }
        try migrator.migrate(writer)
    }
}
