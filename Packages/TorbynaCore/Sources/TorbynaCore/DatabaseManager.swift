import Foundation
import GRDB

/// Opens SQLite, applies migrations and keeps the files private. Never deletes or recreates a database.
struct DatabaseManager {
    let writer: any DatabaseWriter
    let storage: AttachmentStorage

    /// Errors leave the existing files as they are.
    static func open(in folder: URL) throws -> DatabaseManager {
        let databaseFolder = folder.appending(path: "Database", directoryHint: .isDirectory)
        try AttachmentStorage.createPrivateFolder(folder)
        try AttachmentStorage.createPrivateFolder(databaseFolder)
        let file = databaseFolder.appending(path: "clipboard.sqlite")
        let isNew = !FileManager.default.fileExists(atPath: file.path)
        // SQLite gives the -wal and -shm files the same permissions as the database.
        if isNew { FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }

        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.busyMode = .timeout(5)
        let pool = try DatabasePool(path: file.path, configuration: configuration)
        try migrate(pool)

        let storage = AttachmentStorage(folder: folder.appending(path: "Storage", directoryHint: .isDirectory))
        // With a new database every original would look unused, for example after the database file was moved away.
        if !isNew {
            storage.cleanUp(keeping: Set(try pool.read { try String.fetchAll($0, sql: "SELECT hash FROM attachments") }))
        }
        return DatabaseManager(writer: pool, storage: storage)
    }

    /// A database in memory for tests and made-up data. Images go to a temporary folder.
    static func temporary() throws -> DatabaseManager {
        let queue = try DatabaseQueue()
        try migrate(queue)
        let folder = FileManager.default.temporaryDirectory.appending(path: "Torbyna-\(UUID().uuidString)", directoryHint: .isDirectory)
        return DatabaseManager(writer: queue, storage: AttachmentStorage(folder: folder))
    }

    private static func migrate(_ writer: any DatabaseWriter) throws {
        let migrator = Migrations.migrator
        guard try !writer.read(migrator.hasBeenSuperseded) else { throw ClipRepositoryError.newerDatabase }
        try migrator.migrate(writer)
    }
}
