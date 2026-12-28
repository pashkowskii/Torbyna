import CoreGraphics
import Foundation
import GRDB

extension DatabaseClipRepository {
    // MARK: Text in images

    /// The newest image that has not been read by the current version of the recognizer.
    public func nextUnreadImage() throws -> UnreadImage? {
        while true {
            let row = try readSync { db in
                try Row.fetchOne(
                    db,
                    sql: """
                        SELECT attachments.id, hash FROM attachments
                        JOIN item_attachments ON attachmentID = attachments.id
                        JOIN clipboard_items ON clipboard_items.id = itemID
                        WHERE NOT EXISTS (
                            SELECT 1 FROM content_analysis AS done
                            WHERE done.attachmentID = attachments.id AND done.kind = 'text' AND done.version >= ?
                        )
                        ORDER BY lastCopiedAt DESC LIMIT 1
                        """,
                    arguments: [TextRecognizer.version]
                )
            }
            guard let row else { return nil }
            if let data = try? storage.read(row["hash"]) { return UnreadImage(attachmentID: row["id"], data: data) }
            // A lost original must not hold up the others.
            try saveImageText(nil, for: UnreadImage(attachmentID: row["id"], data: Data()))
        }
    }

    /// `nil` means that the image could not be read. A result for an already deleted image is dropped.
    public func saveImageText(_ text: String?, secretAreas: [ImageArea] = [], for image: UnreadImage) throws {
        let areas = try Self.json(secretAreas)
        try writeSync { db in
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM attachments WHERE id = ?)", arguments: [image.attachmentID])!
            else { return }
            try db.execute(
                sql: "INSERT OR REPLACE INTO content_analysis (attachmentID, kind, version, text, secretAreas) VALUES (?, 'text', ?, ?, ?)",
                arguments: [image.attachmentID, TextRecognizer.version, text, areas]
            )
            try Self.updateImageSearch("id IN (SELECT itemID FROM item_attachments WHERE attachmentID = ?)", [image.attachmentID], text, db)
        }
    }

    /// Forgets the recognized text but keeps the places of passwords: turning the search off must not show them.
    public func removeImageTexts() throws {
        try writeSync { db in
            try db.execute(sql: "DELETE FROM content_analysis WHERE kind = 'text' AND secretAreas IS NULL")
            // Version 0 is read again after the search is turned on.
            try db.execute(sql: "UPDATE content_analysis SET text = NULL, version = 0 WHERE kind = 'text'")
            try Self.updateImageSearch("kind = 'image'", [], nil, db)
        }
    }

    /// After an update that finds more passwords only the images that may have one are read again: their places are not known from the text.
    /// Call it before the reading begins.
    nonisolated public func keepImageTexts() async throws {
        for table in ["content_analysis", "file_texts"] {
            var last: Int64 = 0
            // Copies and searches go in between.
            while let page = try await imageTexts(in: table, after: last), let end = page.last {
                last = end.rowID
                try await keep(page.filter { SecretFinder.ranges(in: $0.text, isRecognized: true).isEmpty }.map(\.rowID), in: table)
            }
        }
    }

    private func imageTexts(in table: String, after last: Int64) throws -> [(rowID: Int64, text: String)]? {
        try readSync { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT rowID, text FROM \(table) WHERE rowID > ? AND version >= ? AND version < ? AND text IS NOT NULL AND secretAreas IS NULL
                        \(table == "file_texts" ? "AND " + Self.isImageFile : "") ORDER BY rowID LIMIT 20
                    """,
                arguments: [last, TextRecognizer.textVersion, TextRecognizer.version]
            ).map { ($0["rowID"], $0["text"]) }
        }
    }

    private func keep(_ rows: [Int64], in table: String) throws {
        guard !rows.isEmpty else { return }
        try writeSync {
            try $0.execute(
                sql: "UPDATE \(table) SET version = ? WHERE rowID IN (\(rows.map(String.init).joined(separator: ",")))",
                arguments: [TextRecognizer.version]
            )
        }
    }

    private static func updateImageSearch(_ condition: String, _ arguments: StatementArguments, _ text: String?, _ db: Database) throws {
        for row in try Row.fetchAll(
            db,
            sql: "SELECT rowID, id, sourceName, isConcealed FROM clipboard_items WHERE \(condition)",
            arguments: arguments
        ) {
            let search = searchForm([text, row["sourceName"]].compactMap(\.self).joined(separator: "\n"))
            try db.execute(sql: "UPDATE clipboard_items SET searchText = ? WHERE rowID = ?", arguments: [search, row["rowID"] as Int64])
            guard let id = UUID(uuidString: row["id"]), let info = try? imageInfo(id, db) else { continue }
            let title = RowTitle.make(info, type: ClipType(.image), imageText: text, isConcealed: row["isConcealed"])
            try setTitle(title, "rowID = ?", [row["rowID"] as Int64], db)
        }
    }

    // MARK: Text in files

    /// The file of the newest item that has not been read by the current version of the reader. Pictures are read by `nextUnreadImageFile`.
    nonisolated public func nextUnreadFile() async throws -> UnreadFile? {
        try await nextUnreadFile(isImage: false, version: FileTextReader.version)
    }

    /// The same for the pictures among the files. Their text is recognized.
    nonisolated public func nextUnreadImageFile() async throws -> UnreadFile? {
        try await nextUnreadFile(isImage: true, version: TextRecognizer.version)
    }

    nonisolated private func nextUnreadFile(isImage: Bool, version: Int) async throws -> UnreadFile? {
        guard let (id, position, file) = try await unreadFile(isImage: isImage, version: version) else { return nil }
        return await onDisk {
            let url = file.url
            // Taken before the reading: a later change has to be noticed.
            return UnreadFile(itemID: id, position: position, date: isImage ? ImageFile.date(url) : nil, url: url)
        }
    }

    private func unreadFile(isImage: Bool, version: Int) throws -> (id: String, position: Int, file: CopiedFile)? {
        try readSync { db in
            let row = try Row.fetchOne(
                db,
                sql: """
                    SELECT itemID, position FROM item_files JOIN clipboard_items ON clipboard_items.id = itemID
                    WHERE isImage = ? AND NOT EXISTS (
                        SELECT 1 FROM file_texts AS done
                        WHERE done.itemID = item_files.itemID AND done.position = item_files.position AND done.version >= ?
                    )
                    ORDER BY lastCopiedAt DESC, position LIMIT 1
                    """,
                arguments: [isImage, version]
            )
            guard let row, let id = UUID(uuidString: row["itemID"]) else { return nil }
            let position: Int = row["position"]
            return try Self.file(id, position, db).map { (id.uuidString, position, $0) }
        }
    }

    /// `nil` means that the file has no text or could not be read. A result for an already deleted item is dropped.
    public func saveFileText(_ text: String?, for file: UnreadFile) throws {
        try saveFile(text, areas: [], for: file, version: FileTextReader.version)
    }

    /// Without a text the file is tried again later, see `checkFiles`.
    public func saveImageFileText(_ text: String?, secretAreas: [ImageArea], for file: UnreadFile) throws {
        try saveFile(text, areas: secretAreas, for: file, version: TextRecognizer.version)
    }

    private func saveFile(_ text: String?, areas: [ImageArea], for file: UnreadFile, version: Int) throws {
        let json = try Self.json(areas)
        try writeSync { db in
            let exists = try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS (SELECT 1 FROM item_files WHERE itemID = ? AND position = ?)",
                arguments: [file.itemID, file.position]
            )!
            guard exists else { return }
            try db.execute(
                sql: "INSERT OR REPLACE INTO file_texts (itemID, position, version, text, secretAreas, fileDate) VALUES (?, ?, ?, ?, ?, ?)",
                arguments: [file.itemID, file.position, version, text, json, text == nil ? nil : file.date]
            )
            try Self.updateFileSearch("id = ?", [file.itemID], db)
        }
    }

    /// Forgets the text of all files, so it can no longer be found. The items stay, and so does the text of pictures: it has its own setting.
    public func removeFileTexts() throws {
        try writeSync { db in
            try db.execute(sql: "DELETE FROM file_texts WHERE NOT \(Self.isImageFile)")
            try Self.updateFileSearch("kind = 'file'", [], db)
        }
    }

    /// The same for the pictures. The places of passwords stay, see `removeImageTexts`.
    public func removeImageFileTexts() throws {
        try writeSync { db in
            try db.execute(sql: "DELETE FROM file_texts WHERE secretAreas IS NULL AND \(Self.isImageFile)")
            try db.execute(sql: "UPDATE file_texts SET text = NULL, version = 0 WHERE \(Self.isImageFile)")
            try Self.updateFileSearch("kind = 'file'", [], db)
        }
    }

    nonisolated public func checkFiles(_ id: UUID) async throws -> Bool {
        let read = try await readFiles(id)
        guard !read.isEmpty else { return false }
        let changed = await onDisk { read.filter { row in ImageFile.date(row.file.url).map { $0 != row.date } ?? false } }
        return changed.isEmpty ? false : try await readAgain(changed, of: id)
    }

    /// The pictures among the files that have been read, with the date they had then
    private typealias ReadFile = (position: Int, date: Double?, file: CopiedFile)

    private func readFiles(_ id: UUID) throws -> [ReadFile] {
        try readSync { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT position, fileDate, path, name, bookmark FROM item_files JOIN file_texts USING (itemID, position) WHERE itemID = ? AND isImage AND version > 0
                    """,
                arguments: [id.uuidString]
            ).map { ($0["position"], $0["fileDate"], CopiedFile($0)) }
        }
    }

    private func readAgain(_ files: [ReadFile], of id: UUID) throws -> Bool {
        try writeSync { db in
            var hasChanges = false
            for file in files {
                // A file that was read meanwhile has another date.
                try db.execute(
                    sql: "UPDATE file_texts SET version = 0 WHERE itemID = ? AND position = ? AND fileDate IS ?",
                    arguments: [id.uuidString, file.position, file.date]
                )
                hasChanges = hasChanges || db.changesCount > 0
            }
            return hasChanges
        }
    }

    private static let isImageFile =
        "EXISTS (SELECT 1 FROM item_files WHERE item_files.itemID = file_texts.itemID AND item_files.position = file_texts.position AND isImage)"

    private static func updateFileSearch(_ condition: String, _ arguments: StatementArguments, _ db: Database) throws {
        for row in try Row.fetchAll(db, sql: "SELECT rowID, id, sourceName FROM clipboard_items WHERE \(condition)", arguments: arguments) {
            let id: String = row["id"]
            let names = try String.fetchAll(db, sql: "SELECT name FROM item_files WHERE itemID = ? ORDER BY position", arguments: [id])
            let text = fileSearch(names, try String.fetchOne(db, sql: fileTextQuery + " = ?", arguments: [id]))
            let source: String? = row["sourceName"]
            let search = searchForm([text, source].compactMap(\.self).joined(separator: "\n"))
            try db.execute(sql: "UPDATE clipboard_items SET searchText = ? WHERE rowID = ?", arguments: [search, row["rowID"] as Int64])
        }
    }
}
