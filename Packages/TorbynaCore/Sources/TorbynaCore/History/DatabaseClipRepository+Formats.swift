import CoreGraphics
import Foundation
import GRDB

extension DatabaseClipRepository {
    // MARK: Formats

    static let hasFormats = "EXISTS (SELECT 1 FROM item_formats WHERE itemID = clipboard_items.id)"

    static func formatsFile(_ id: UUID, _ db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT file FROM item_formats WHERE itemID = ?", arguments: [id.uuidString])
    }

    /// Large formats are read and written outside the actor, so they do not delay the search.
    nonisolated public func formats(_ id: UUID) async throws -> ClipFormats? {
        guard let file = try await writer.read({ try Self.formatsFile(id, $0) }) else { return nil }
        return try .decoded(storage.read(file))
    }

    /// Saves the formats of a text in place of its earlier ones. Does nothing if the item has been deleted meanwhile.
    nonisolated public func setFormats(_ formats: ClipFormats, id: UUID) async throws {
        // The same copy again.
        if let old = try? await self.formats(id), old == formats { return }
        let data = try formats.encoded()
        let file = AttachmentStorage.randomName()
        // The file goes first: the database never points to one that was not written.
        try storage.write(data, hash: file)
        do {
            let unused = try await setFormats(file, byteCount: data.count, id: id)
            storage.remove([unused].compactMap(\.self))
        } catch {
            storage.remove([file])
            throw error
        }
    }

    /// Returns the file that is not needed any more: the earlier one, or the new one if there is no such text.
    private func setFormats(_ file: String, byteCount: Int, id: UUID) throws -> String? {
        try writeSync { db in
            let old = try Self.formatsFile(id, db)
            try db.execute(
                sql: """
                    INSERT INTO item_formats (itemID, file, byteCount) SELECT id, ?, ? FROM clipboard_items WHERE id = ? AND content IS NOT NULL
                    ON CONFLICT (itemID) DO UPDATE SET file = excluded.file, byteCount = excluded.byteCount
                    """,
                arguments: [file, byteCount, id.uuidString]
            )
            return db.changesCount > 0 ? old : file
        }
    }

    // MARK: Pictures of formatted texts

    public func pictures(_ id: UUID) throws -> [String: PictureFacts] {
        let rows = try readSync {
            try Row.fetchAll(
                $0,
                sql: "SELECT key, width, height, secretAreas FROM item_pictures WHERE itemID = ?",
                arguments: [id.uuidString]
            )
        }
        return Dictionary(
            uniqueKeysWithValues: rows.map {
                ($0["key"], PictureFacts(width: $0["width"], height: $0["height"], secretAreas: Self.areas($0["secretAreas"])))
            }
        )
    }

    nonisolated public func picture(_ key: String, of id: UUID) async throws -> Data {
        let file = try await writer.read {
            try String.fetchOne($0, sql: "SELECT file FROM item_pictures WHERE itemID = ? AND key = ?", arguments: [id.uuidString, key])
        }
        guard let file, let data = try? storage.read(file) else { throw ClipRepositoryError.imageUnavailable }
        return data
    }

    /// Notes the pictures that came with the copy and returns the ones that have to be downloaded. The pictures of earlier formats are forgotten.
    nonisolated public func findPictures(_ id: UUID) async throws -> [PictureLink] {
        guard let formats = try await formats(id), let text = try await item(id).text else { return [] }
        let formatted: FormattedText? = await Task.detached(priority: .utility) {
            if case .formatted(let text) = FormattedText.read(formats, text: text) { text } else { nil }
        }.value
        return try await notePictures(formatted?.pictures ?? [], formatted?.embedded ?? [:], of: id)
    }

    private func notePictures(_ pictures: [FormattedText.Picture], _ embedded: [String: EmbeddedPicture], of id: UUID) throws
        -> [PictureLink]
    {
        let keys = pictures.compactMap(\.key)
        let arguments: StatementArguments = [id.uuidString, String(decoding: try JSONEncoder().encode(keys), as: UTF8.self)]
        let (unused, known) = try writeSync { db in
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM clipboard_items WHERE id = ?)", arguments: [id.uuidString])!
            else { return ([String](), Set(keys)) }
            let old = "itemID = ? AND key NOT IN (SELECT value FROM json_each(?))"
            let unused = try String.fetchAll(
                db,
                sql: "SELECT file FROM item_pictures WHERE file IS NOT NULL AND \(old)",
                arguments: arguments
            )
            try db.execute(sql: "DELETE FROM item_pictures WHERE \(old)", arguments: arguments)
            for (key, picture) in embedded {
                try db.execute(
                    sql: "INSERT OR IGNORE INTO item_pictures (itemID, key, width, height, version) VALUES (?, ?, ?, ?, ?)",
                    arguments: [
                        id.uuidString, key, picture.size.width, picture.size.height, Self.pictureVersion(picture.data, picture.size)
                    ]
                )
            }
            return (unused, Set(try String.fetchAll(db, sql: "SELECT key FROM item_pictures WHERE itemID = ?", arguments: [id.uuidString])))
        }
        storage.remove(unused)
        return pictures.compactMap { picture in
            picture.key.flatMap { key in picture.link.flatMap { known.contains(key) ? nil : PictureLink(key: key, url: $0) } }
        }
    }

    /// Icons and drawings have no passwords to look for.
    private static func pictureVersion(_ data: Data, _ size: CGSize) -> Int {
        min(size.width, size.height) < 12 || max(size.width, size.height) < 60 || PictureDecoder.isVector(data) ? TextRecognizer.version : 0
    }

    /// Returns `false` if it is not a picture or there is no such text any more.
    @discardableResult
    nonisolated public func savePicture(_ data: Data, key: String, of id: UUID) async throws -> Bool {
        guard let size = PictureDecoder.size(of: data) else { return false }
        let file = AttachmentStorage.randomName()
        try storage.write(data, hash: file)
        do {
            let unused = try await savePicture(file, size, version: Self.pictureVersion(data, size), key: key, of: id)
            storage.remove([unused].compactMap(\.self))
            return unused != file
        } catch {
            storage.remove([file])
            throw error
        }
    }

    /// Returns the file that is not needed any more.
    private func savePicture(_ file: String, _ size: CGSize, version: Int, key: String, of id: UUID) throws -> String? {
        try writeSync { db in
            let old = try String.fetchOne(
                db,
                sql: "SELECT file FROM item_pictures WHERE itemID = ? AND key = ?",
                arguments: [id.uuidString, key]
            )
            try db.execute(
                sql: """
                    INSERT INTO item_pictures (itemID, key, file, width, height, version) SELECT itemID, ?, ?, ?, ?, ? FROM item_formats WHERE itemID = ?
                    ON CONFLICT (itemID, key) DO UPDATE SET file = excluded.file, width = excluded.width, height = excluded.height, version = excluded.version, secretAreas = NULL
                    """,
                arguments: [key, file, size.width, size.height, version, id.uuidString]
            )
            return db.changesCount > 0 ? old : file
        }
    }

    /// The next picture to look for passwords in, from the newest texts to the oldest.
    nonisolated public func nextUnreadPicture() async throws -> UnreadPicture? {
        while true {
            let row = try await writer.read { db in
                try Row.fetchOne(
                    db,
                    sql: """
                        SELECT itemID, key, file FROM item_pictures JOIN clipboard_items ON id = itemID
                        WHERE version < ? ORDER BY lastCopiedAt DESC, item_pictures.rowid LIMIT 1
                        """,
                    arguments: [TextRecognizer.version]
                ).map { (id: $0["itemID"] as String, key: $0["key"] as String, file: $0["file"] as String?) }
            }
            guard let row, let id = UUID(uuidString: row.id) else {
                await keepPictures(nil)
                return nil
            }
            let data = if let file = row.file { try? storage.read(file) } else { try await embeddedPicture(row.key, of: id) }
            if let data { return UnreadPicture(itemID: id, key: row.key, data: data) }
            // A lost one must not hold up the others.
            try await savePictureSecrets([], for: UnreadPicture(itemID: id, key: row.key, data: Data()))
        }
    }

    nonisolated private func embeddedPicture(_ key: String, of id: UUID) async throws -> Data? {
        if let open = await openPictures, open.id == id, let picture = open.pictures[key] { return picture.data }
        guard let formats = try await formats(id), let text = try await item(id).text,
            case .formatted(let formatted) = FormattedText.read(formats, text: text)
        else { return nil }
        await keepPictures((id, formatted.embedded))
        return formatted.embedded[key]?.data
    }

    /// A result for an already deleted picture is dropped.
    public func savePictureSecrets(_ areas: [ImageArea], for picture: UnreadPicture) throws {
        let json = try Self.json(areas)
        try writeSync { db in
            try db.execute(
                sql: "UPDATE item_pictures SET version = ?, secretAreas = ? WHERE itemID = ? AND key = ?",
                arguments: [TextRecognizer.version, json, picture.itemID.uuidString, picture.key]
            )
        }
    }
}
