import Foundation
import GRDB

/// Turns a plain database into an encrypted one.
/// The plain file is replaced only after the copy has been compared with it row by row.
struct DatabaseEncryption {
    enum FileState { case missing, plain, encrypted }
    enum Failure: Error { case copyDiffers, databaseInUse }

    let file: URL
    let key: HistoryKey

    private var folder: URL { file.deletingLastPathComponent() }
    /// An unfinished copy. It is made anew on every attempt.
    private var copy: URL { folder.appending(path: "clipboard.encrypting.sqlite") }
    /// The plain file under another name until the encrypted one has opened.
    private var original: URL { folder.appending(path: "clipboard.unencrypted.sqlite") }

    static func state(of file: URL) throws -> FileState {
        guard FileManager.default.fileExists(atPath: file.path) else { return .missing }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 16) ?? Data()
        // An empty file is left by a launch that was interrupted before the first write.
        if header.isEmpty { return .missing }
        return header == Data("SQLite format 3\0".utf8) ? .plain : .encrypted
    }

    static func configuration(_ key: HistoryKey?) -> Configuration {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.busyMode = .timeout(5)
        if let key { configuration.prepareDatabase { try $0.usePassphrase(key.databasePassphrase) } }
        return configuration
    }

    /// An error or a crash at any point leaves either the whole plain database or the whole encrypted one.
    func encrypt() throws {
        for url in [copy, original] { try remove(url) }
        guard FileManager.default.createFile(atPath: copy.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let plain = try DatabaseQueue(path: file.path, configuration: Self.configuration(nil))
        try plain.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS encrypted KEY ?", arguments: [copy.path, key.databasePassphrase])
            try db.execute(sql: "PRAGMA encrypted.synchronous = FULL; PRAGMA fullfsync = ON")
            _ = try Row.fetchAll(db, sql: "SELECT sqlcipher_export('encrypted')")
            try db.execute(sql: "DETACH DATABASE encrypted")
        }
        try plain.close()
        try compare()
        // Changes that are still in the log mean that another process has the database open.
        guard !FileManager.default.fileExists(atPath: file.path + "-wal") else { throw Failure.databaseInUse }
        try FileManager.default.linkItem(at: file, to: original)
        guard rename(copy.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Call only after the encrypted database has opened.
    func removeOriginal() throws { try remove(original) }

    private func compare() throws {
        let encrypted = try DatabaseQueue(path: copy.path, configuration: Self.configuration(key))
        try encrypted.writeWithoutTransaction { db in
            guard try String.fetchAll(db, sql: "PRAGMA cipher_integrity_check").isEmpty,
                  try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"],
                  try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty
            else { throw Failure.copyDiffers }
            try db.execute(sql: "ATTACH DATABASE ? AS plain KEY ''", arguments: [file.path])
            let schema = "SELECT type, name, sql FROM %.sqlite_master"
            let tables = try String.fetchAll(db, sql: """
                SELECT name FROM plain.sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' AND name NOT LIKE 'clipboard\\_search%' ESCAPE '\\'
                """)
            guard try Self.isSame(schema.replacingOccurrences(of: "%", with: "main"), schema.replacingOccurrences(of: "%", with: "plain"), db),
                  !tables.isEmpty else { throw Failure.copyDiffers }
            for table in tables {
                guard try Self.isSame("SELECT * FROM main.\"\(table)\"", "SELECT * FROM plain.\"\(table)\"", db),
                      try Bool.fetchOne(db, sql: "SELECT (SELECT COUNT(*) FROM main.\"\(table)\") = (SELECT COUNT(*) FROM plain.\"\(table)\")") == true
                else { throw Failure.copyDiffers }
            }
            try db.execute(sql: "DETACH DATABASE plain")
            if try db.tableExists("clipboard_search") {
                try Migrations.rebuildSearchIndex(db)
                try db.execute(sql: "INSERT INTO clipboard_search(clipboard_search, rank) VALUES ('integrity-check', 1)")
            }
        }
        try encrypted.close()
    }

    private static func isSame(_ first: String, _ second: String, _ db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT NOT EXISTS (\(first) EXCEPT \(second)) AND NOT EXISTS (\(second) EXCEPT \(first))")!
    }

    private func remove(_ url: URL) throws {
        for path in [url.path, url.path + "-journal", url.path + "-wal", url.path + "-shm"] where FileManager.default.fileExists(atPath: path) {
            try FileManager.default.removeItem(atPath: path)
        }
    }
}
