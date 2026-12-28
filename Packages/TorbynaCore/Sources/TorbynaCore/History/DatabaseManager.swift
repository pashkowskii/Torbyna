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
        let isNew = try isMissing(file)
        let key = try key(keys, isNew: isNew)
        let storage = AttachmentStorage(folder: folder.appending(path: "Storage", directoryHint: .isDirectory), key: key.imageKey)
        if isNew {
            try setAside(storage.leftovers + leftLog(of: file), in: folder)
            // SQLite gives the -wal and -shm files the same permissions as the database.
            FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }

        let pool = try DatabasePool(path: file.path, configuration: configuration(key))
        try migrate(pool)
        let hashes = Set(
            try pool.read {
                try String.fetchAll(
                    $0,
                    sql:
                        "SELECT hash FROM attachments UNION ALL SELECT file FROM item_formats UNION ALL SELECT file FROM item_pictures WHERE file IS NOT NULL"
                )
            }
        )
        storage.cleanUp(keeping: hashes)
        return DatabaseManager(writer: pool, storage: storage)
    }

    static func configuration(_ key: HistoryKey) -> Configuration {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { try $0.usePassphrase(key.databasePassphrase) }
        return configuration
    }

    /// An empty file is left by a launch that was interrupted before the first write.
    private static func isMissing(_ file: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return true }
        return try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == 0
    }

    /// Somebody moved the database file away, for example a damaged one, and left what belongs to it. In a new database all of it would look unused.
    /// It waits in a folder of its own and is never deleted, so the old history can be put together again.
    private static func setAside(_ files: [URL], in folder: URL) throws {
        guard !files.isEmpty else { return }
        let place = (1...).lazy.map { folder.appending(path: "Set Aside \($0)", directoryHint: .isDirectory) }.first {
            !FileManager.default.fileExists(atPath: $0.path)
        }!
        try AttachmentStorage.createPrivateFolder(place)
        for file in files { try FileManager.default.moveItem(at: file, to: place.appending(path: file.lastPathComponent)) }
    }

    /// The latest changes of the missing database. SQLite would delete them.
    private static func leftLog(of file: URL) -> [URL] {
        let log = URL(filePath: file.path + "-wal")
        return (try? log.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 > 0 ? [log] : []
    }

    /// A new key is made only when there is no database. Without the old key nobody can read what is left of one that was moved away.
    private static func key(_ keys: any HistoryKeyStore, isNew: Bool) throws -> HistoryKey {
        if let key = try keys.load() { return key }
        guard isNew else { throw ClipRepositoryError.keyUnavailable }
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
