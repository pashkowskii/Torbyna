import Foundation
import GRDB
import Synchronization

/// The history in SQLite. The actor keeps database changes and image files in step.
public actor DatabaseClipRepository: ClipRepository {
    let writer: any DatabaseWriter
    let storage: AttachmentStorage
    let usesIndex: Bool
    /// Here the app looks for the files of the user. A network disk may not answer for a while, and nothing else has to wait for it.
    let disk: DispatchQueue
    /// The deleted items that can still be brought back. They are only in memory: if the app is killed, the items stay in the history.
    let deleted = Mutex<Set<UUID>>([])
    /// The items with unfinished changes, see `keep`
    let changing = Mutex<Set<UUID>>([])
    /// The pictures of the text that is being read. Opening the text again for every one of them would take long.
    var openPictures: (id: UUID, pictures: [String: EmbeddedPicture])?
    func keepPictures(_ pictures: (id: UUID, pictures: [String: EmbeddedPicture])?) { openPictures = pictures }

    init(_ database: DatabaseManager, disk: DispatchQueue = .global(qos: .userInitiated)) throws {
        self.disk = disk
        writer = database.writer
        storage = database.storage
        usesIndex = try writer.read { try $0.tableExists("clipboard_search") }
    }

    /// Opens or creates the history in the folder. On an error the files stay as they are.
    public init(folder: URL, keys: any HistoryKeyStore) throws {
        try self.init(DatabaseManager.open(in: folder, keys: keys))
    }

    /// Made-up data in memory for tests and the debug menu.
    public static func temporary(_ items: [ClipItem] = []) throws -> DatabaseClipRepository {
        let database = try DatabaseManager.temporary()
        try database.writer.write { db in
            for item in items { try insert(item, into: db) }
        }
        return try DatabaseClipRepository(database)
    }

    // periphery:ignore - the tests of the package open the same history again
    func close() throws { try writer.close() }

    // MARK: Changing

    public func markUsed(_ ids: [UUID], at date: Date) throws {
        try update(ids, "usageCount = usageCount + 1, lastUsedAt = ?", [date])
    }

    public func setPinned(_ pinned: Bool, ids: [UUID], at date: Date) throws {
        // Unpinning an old item does not remove it at once: the limits apply at the next cleanup.
        try update(ids, "pinnedAt = \(pinned ? "COALESCE(pinnedAt, ?)" : "NULL"), updatedAt = ?", pinned ? [date, date] : [date])
    }

    private func update(_ ids: [UUID], _ assignments: String, _ arguments: StatementArguments) throws {
        try writeSync { db in
            try db.execute(
                sql: "UPDATE clipboard_items SET \(assignments) WHERE id \(Self.isOneOf)",
                arguments: arguments + [Self.list(ids)]
            )
            guard db.changesCount > 0 else { throw ClipRepositoryError.itemNotFound }
        }
    }

    // MARK: Deleting

    /// Conditions with one argument for any number of identifiers, see `list`.
    static let isOneOf = "IN (SELECT value FROM json_each(?))", isNotOneOf = "NOT \(isOneOf)"
    static func list(_ ids: some Sequence<UUID>) -> String { "[" + ids.map { "\"\($0.uuidString)\"" }.joined(separator: ",") + "]" }
    var deletedIDs: String { Self.list(deleted.withLock(\.self)) }
    /// The items that no limit may remove now
    private var untouchedIDs: String { Self.list(deleted.withLock(\.self).union(changing.withLock(\.self))) }

    public func deleteLater(_ ids: [UUID]) throws {
        try finishDeletion()
        let found = try readSync {
            try String.fetchAll($0, sql: "SELECT id FROM clipboard_items WHERE id \(Self.isOneOf)", arguments: [Self.list(ids)])
        }.compactMap(UUID.init)
        guard !found.isEmpty else { throw ClipRepositoryError.itemNotFound }
        deleted.withLock { $0 = Set(found) }
    }

    public func waitingDeletion() -> Set<UUID> { deleted.withLock(\.self) }

    public func undoDeletion() { deleted.withLock { $0 = [] } }

    public func finishDeletion() throws {
        // After an error the items are in the history again.
        let ids = deleted.withLock { ids in
            defer { ids = [] }
            return ids
        }
        guard !ids.isEmpty else { return }
        storage.remove(try writeSync { try Self.deleteItems(where: "id \(Self.isOneOf)", [Self.list(ids)], $0).hashes })
    }

    public func delete(_ id: UUID) throws {
        let removed = try writeSync { db in
            let removed = try Self.deleteItems(where: "id = ?", [id.uuidString], db)
            guard removed.count > 0 else { throw ClipRepositoryError.itemNotFound }
            return removed.hashes
        }
        storage.remove(removed)
    }

    public func clear(includingKept: Bool) throws {
        try finishDeletion()
        let condition = includingKept ? "TRUE" : Self.isRegular
        storage.remove(try writeSync { try Self.deleteItems(where: condition, [], $0).hashes })
    }

    public func enforce(_ limits: RetentionLimits, at date: Date) throws {
        storage.remove(try writeSync { try Self.enforce(limits, at: date, except: untouchedIDs, $0) })
    }

    public func count(over limits: RetentionLimits, at date: Date) throws -> Int {
        let waiting = untouchedIDs
        return try writer.read { db in
            let all =
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM clipboard_items WHERE \(Self.isUnderLimits)", arguments: [waiting]) ?? 0
            var recent = all
            if let days = limits.days {
                recent =
                    try Int.fetchOne(
                        db,
                        sql: "SELECT COUNT(*) FROM clipboard_items WHERE \(Self.isUnderLimits) AND lastCopiedAt >= ?",
                        arguments: [waiting, Self.oldest(days, date)]
                    ) ?? 0
            }
            return all - min(recent, limits.count ?? recent)
        }
    }

    public func keep(_ ids: Set<UUID>) { changing.withLock { $0 = ids } }

    /// Neither pinned nor tagged. Only such items are subject to the limits and the usual clearing. For the plus see `list`.
    private static let isRegular = "+pinnedAt IS NULL AND id NOT IN (SELECT itemID FROM clipboard_item_tags)"

    /// Neither kept nor being changed. Its argument is the list of items that wait.
    private static let isUnderLimits = "\(isRegular) AND id \(isNotOneOf) AND id NOT IN (SELECT itemID FROM item_drafts)"
    private static func oldest(_ days: Int, _ date: Date) -> Date { date.addingTimeInterval(-Double(days) * 86_400) }

    /// - Parameter deleted: the items that wait for their deletion or are changed now. They neither count nor disappear, so they can be brought back.
    static func enforce(_ limits: RetentionLimits, at date: Date, except deleted: String, _ db: Database) throws -> [String] {
        var hashes: [String] = []
        if let days = limits.days {
            hashes += try deleteItems(where: "\(isUnderLimits) AND lastCopiedAt < ?", [deleted, oldest(days, date)], db).hashes
        }
        if let count = limits.count {
            hashes += try deleteItems(
                where: """
                    rowID IN (SELECT rowID FROM clipboard_items WHERE \(isUnderLimits) ORDER BY lastCopiedAt DESC, rowID DESC LIMIT -1 OFFSET ?)
                    """,
                [deleted, count],
                db
            ).hashes
        }
        return hashes
    }

    /// Returns the originals, the formats and the pictures that no item refers to any more. Their files are removed after the transaction.
    private static func deleteItems(where condition: String, _ arguments: StatementArguments, _ db: Database) throws -> (
        count: Int, hashes: [String]
    ) {
        let ids = try String.fetchAll(db, sql: "SELECT id FROM clipboard_items WHERE \(condition)", arguments: arguments)
        // Almost every copy ends here.
        guard !ids.isEmpty else { return (0, []) }
        let items: StatementArguments = [String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)]
        let formats = try String.fetchAll(db, sql: "SELECT file FROM item_formats WHERE itemID \(isOneOf)", arguments: items)
        let pictures = try String.fetchAll(
            db,
            sql: "SELECT file FROM item_pictures WHERE file IS NOT NULL AND itemID \(isOneOf)",
            arguments: items
        )
        try db.execute(sql: "DELETE FROM clipboard_items WHERE id \(isOneOf)", arguments: items)
        let unused = "id NOT IN (SELECT attachmentID FROM item_attachments)"
        let hashes = try String.fetchAll(db, sql: "SELECT hash FROM attachments WHERE \(unused)")
        try db.execute(sql: "DELETE FROM attachments WHERE \(unused)")
        return (ids.count, hashes + formats + pictures)
    }

    // MARK: Unfinished changes

    nonisolated public func drafts() async throws -> [UUID: ItemDraft] {
        let rows = try await writer.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT itemID, content, (SELECT content FROM clipboard_items WHERE id = itemID) AS text FROM item_drafts"
            )
            .map { (id: $0["itemID"] as String, content: $0["content"] as Data, text: $0["text"] as String?) }
        }
        var result: [UUID: ItemDraft] = [:]
        for row in rows {
            // What cannot be read stays, a newer version may understand it.
            guard let id = UUID(uuidString: row.id), let saved = try? JSONDecoder().decode(SavedDraft.self, from: row.content) else {
                continue
            }
            var embedded: [String: EmbeddedPicture] = [:]
            if saved.hasPictures, let text = row.text, let formats = try? await formats(id),
                case .formatted(let formatted) = FormattedText.read(formats, text: text)
            {
                embedded = formatted.embedded
            }
            result[id] = saved.draft(embedded)
        }
        return result
    }

    nonisolated public func saveDrafts(_ drafts: [UUID: ItemDraft?], at date: Date) async throws {
        let data = try drafts.mapValues { try $0.map { try JSONEncoder().encode(SavedDraft($0)) } }
        try await writer.write { db in
            for (id, content) in data {
                guard let content else {
                    try db.execute(sql: "DELETE FROM item_drafts WHERE itemID = ?", arguments: [id.uuidString])
                    continue
                }
                try db.execute(
                    sql: """
                        INSERT INTO item_drafts (itemID, content, changedAt) SELECT id, ?, ? FROM clipboard_items WHERE id = ?
                        ON CONFLICT (itemID) DO UPDATE SET content = excluded.content, changedAt = excluded.changedAt
                        """,
                    arguments: [content, date, id.uuidString]
                )
            }
        }
    }

    // MARK: Access

    /// Synchronous access keeps every operation of the actor whole: nothing else runs in between.
    func readSync<T>(_ body: (Database) throws -> T) throws -> T { try writer.read(body) }
    func writeSync<T>(_ body: (Database) throws -> T) throws -> T { try writer.write(body) }

    func isReferenced(_ hash: String) throws -> Bool {
        try readSync { try Bool.fetchOne($0, sql: "SELECT EXISTS (SELECT 1 FROM attachments WHERE hash = ?)", arguments: [hash])! }
    }
}
