import Foundation
import GRDB

extension DatabaseClipRepository {
    /// A long text is analyzed outside the actor, so it does not delay the search. The same goes for looking at copied files.
    @discardableResult
    nonisolated public func add(_ capture: ClipCapture, limits: RetentionLimits) async throws -> UUID? {
        let text: String
        switch capture.payload {
        case .image: return try await add(capture, prepared: nil, limits: limits)
        case .files(let urls):
            guard !urls.isEmpty else { return nil }
            return try await add(capture, prepared: await onDisk { Self.prepare(urls) }, limits: limits)
        case .text(let copied): text = copied
        }
        guard !text.isEmpty else { return nil }
        if let edit = capture.edit { return try await add(capture, text, edit, limits) }
        let type = ClipClassifier.classify(text, hint: capture.hint)
        let prepared = Prepared(
            content: .text(text),
            type: type,
            title: .make(.text(text), type: type, isConcealed: capture.isConcealed),
            hash: AttachmentStorage.hash(Data(text.utf8))
        )
        return try await add(capture, prepared: prepared, limits: limits)
    }

    private static func prepare(_ urls: [URL]) -> Prepared {
        let files = urls.map { CopiedFile($0) }
        let hash = AttachmentStorage.hash(Data(files.map(\.path).joined(separator: "\0").utf8))
        return Prepared(
            content: .files(urls),
            type: ClipType(.file),
            title: .make(.files(urls), type: ClipType(.file)),
            hash: hash,
            files: files
        )
    }

    /// The text, its formats and its pictures get into the history together.
    nonisolated private func add(_ capture: ClipCapture, _ text: String, _ edit: ClipCapture.Edit, _ limits: RetentionLimits) async throws
        -> UUID?
    {
        let type = ClipType(.text)
        let data = try edit.formats.encoded()
        let file = AttachmentStorage.randomName()
        let prepared = Prepared(
            content: .text(text),
            type: type,
            title: .make(.text(text), type: type, isConcealed: capture.isConcealed),
            hash: Self.hash(text, edit.formats),
            formats: (file, data.count)
        )
        var known: Set<String> = []
        if case .formatted(let shown) = FormattedText.read(edit.formats, text: text) {
            known = Set(shown.pictures.filter { $0.link != nil }.compactMap(\.key))
        }
        try storage.write(data, hash: file)
        let saved: UUID?
        do { saved = try await add(capture, prepared: prepared, limits: limits) } catch {
            storage.remove([file])
            throw error
        }
        guard let id = saved else { return nil }
        // The same result may have been saved before. In doubt the file stays: the next opening removes it if it is not needed.
        if (try? await writer.read { try Self.formatsFile(id, $0) == file }) == false { storage.remove([file]) }
        for source in edit.sources where source != id {
            for key in known {
                // The pictures are not a reason to lose the text.
                guard let picture = try? await picture(key, of: source), (try? await self.picture(key, of: id)) == nil else { continue }
                _ = try? await savePicture(picture, key: key, of: id)
            }
        }
        return id
    }

    /// The styles count too. The sign between them cannot be in a text that is copied, so it never looks like a text without styles.
    private static func hash(_ text: String, _ formats: ClipFormats) -> String {
        AttachmentStorage.hash(Data(text.utf8) + [0] + (formats.items.first.flatMap(FormattedText.htmlData) ?? Data()))
    }

    private func add(_ capture: ClipCapture, prepared ready: Prepared?, limits: RetentionLimits) throws -> UUID? {
        let prepared: Prepared
        switch capture.payload {
        case .text, .files:
            guard let ready else { return nil }
            prepared = ready
        case .image(let data):
            guard let facts = AttachmentStorage.facts(of: data) else { return nil }
            let hash = AttachmentStorage.hash(data)
            // The file goes first: the database never points to an original that was not written.
            try storage.write(data, hash: hash)
            let title = RowTitle.make(.image(facts.info), type: ClipType(.image), isConcealed: capture.isConcealed)
            prepared = Prepared(content: .image(facts.info), type: ClipType(.image), title: title, hash: hash, imageType: facts.contentType)
        }
        do {
            let (id, removed) = try writeSync { db in
                let id = try Self.save(prepared, capture, db)
                return (
                    id,
                    try Self.enforce(
                        limits,
                        at: capture.date,
                        except: Self.list(deleted.withLock(\.self).subtracting([id]).union(changing.withLock(\.self))),
                        db
                    )
                )
            }
            // The user needs the content again, so the item stays.
            _ = deleted.withLock { $0.remove(id) }
            storage.remove(removed)
            return id
        } catch {
            if case .image = capture.payload, (try? isReferenced(prepared.hash)) == false { storage.remove([prepared.hash]) }
            throw error
        }
    }

    private struct Prepared {
        let content: ClipContent
        let type: ClipType
        let title: RowTitle
        let hash: String
        var imageType: String?
        /// The file with the formats of an edited text
        var formats: (file: String, byteCount: Int)?
        var files: [CopiedFile] = []
    }

    /// A row of a copied file. Making it from an address and asking for the address belong into `onDisk`.
    struct CopiedFile {
        let path: String, name: String, bookmark: Data?

        init(_ url: URL) { (path, name, bookmark) = (url.standardizedFileURL.path, url.lastPathComponent, try? url.bookmarkData()) }
        init(_ row: Row) { (path, name, bookmark) = (row["path"], row["name"], row["bookmark"]) }

        /// The bookmark finds a moved or renamed file. Without it the saved path is used.
        var url: URL {
            if !FileManager.default.fileExists(atPath: path), let bookmark {
                var isStale = false
                if let url = try? URL(
                    resolvingBookmarkData: bookmark,
                    options: [.withoutUI, .withoutMounting],
                    bookmarkDataIsStale: &isStale
                ) {
                    return url
                }
            }
            return URL(filePath: path)
        }
    }

    nonisolated func onDisk<Result: Sendable>(_ body: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in disk.async { continuation.resume(returning: body()) } }
    }

    private static func save(_ prepared: Prepared, _ capture: ClipCapture, _ db: Database) throws -> UUID {
        if let id = try duplicate(of: prepared, db) {
            func look() throws -> (type: ClipType, isConcealed: Bool) {
                let row = try Row.fetchOne(
                    db,
                    sql: "SELECT kind, language, isConcealed FROM clipboard_items WHERE id = ?",
                    arguments: [id.uuidString]
                )!
                return (type(row), row["isConcealed"])
            }
            let old = try look()
            // The pin, the statistics and a manual correction stay. The type changes only if the source tells it.
            if capture.hint != nil {
                try db.execute(
                    sql: "UPDATE clipboard_items SET kind = ?, language = ? WHERE id = ? AND isManual = 0 AND content IS NOT NULL",
                    arguments: [prepared.type.kind.rawValue, prepared.type.language?.rawValue, id.uuidString]
                )
            }
            // The same password may also be copied from a note. The mark stays then.
            if capture.isConcealed {
                try db.execute(sql: "UPDATE clipboard_items SET isConcealed = 1 WHERE id = ?", arguments: [id.uuidString])
            }
            var foundText: String?
            if case .files = prepared.content {
                // The files may have changed since then. The old text works until the new one is ready.
                try db.execute(sql: "UPDATE file_texts SET version = 0 WHERE itemID = ?", arguments: [id.uuidString])
                foundText = try String.fetchOne(db, sql: fileTextQuery + " = ?", arguments: [id.uuidString])
            }
            if case .image = prepared.content {
                // The copy may have brought back a lost original, so a failed analysis gets another try.
                try db.execute(
                    sql:
                        "DELETE FROM content_analysis WHERE text IS NULL AND secretAreas IS NULL AND attachmentID IN (SELECT id FROM attachments WHERE hash = ?)",
                    arguments: [prepared.hash]
                )
                foundText = try String.fetchOne(db, sql: imageTextQuery + " = ?", arguments: [id.uuidString])
            }
            let new = try look()
            if new != old {
                let isPrepared = foundText == nil && new == (prepared.type, capture.isConcealed)
                let title =
                    isPrepared
                    ? prepared.title : RowTitle.make(prepared.content, type: new.type, imageText: foundText, isConcealed: new.isConcealed)
                try setTitle(title, "id = ?", [id.uuidString], db)
            }
            let search = searchText(prepared.content, foundText: foundText, source: capture.sourceName)
            // A copy that waited for its writing may be older than the last one.
            try db.execute(
                sql: """
                    UPDATE clipboard_items SET lastCopiedAt = ?, updatedAt = ?, sourceBundleID = ?, sourceName = ?, searchText = ?
                    WHERE id = ? AND lastCopiedAt <= ?
                    """,
                arguments: [capture.date, capture.date, capture.sourceBundleID, capture.sourceName, search, id.uuidString, capture.date]
            )
            try addCopy(of: id, at: capture.date, db)
            return id
        }
        let item = ClipItem(
            content: prepared.content,
            type: prepared.type,
            sourceBundleID: capture.sourceBundleID,
            sourceName: capture.sourceName,
            lastCopiedAt: capture.date,
            isConcealed: capture.isConcealed
        )
        try insert(item, title: prepared.title, hash: prepared.hash, into: db)
        switch prepared.content {
        case .text:
            guard let formats = prepared.formats else { break }
            try db.execute(
                sql: "INSERT INTO item_formats (itemID, file, byteCount) VALUES (?, ?, ?)",
                arguments: [item.id.uuidString, formats.file, formats.byteCount]
            )
        case .image(let info): try attach(info, prepared, to: item.id, at: capture.date, db)
        case .files:
            for (position, file) in prepared.files.enumerated() {
                try db.execute(
                    sql: "INSERT INTO item_files (itemID, position, path, name, bookmark, isImage) VALUES (?, ?, ?, ?, ?, ?)",
                    arguments: [item.id.uuidString, position, file.path, file.name, file.bookmark, ImageFile.isImage(file.name)]
                )
            }
        }
        return item.id
    }

    /// The hash finds candidates, the original content decides.
    private static func duplicate(of prepared: Prepared, _ db: Database) throws -> UUID? {
        let rows = try Row.fetchAll(
            db,
            sql: "SELECT id, kind, content FROM clipboard_items WHERE contentHash = ?",
            arguments: [prepared.hash]
        )
        let match = rows.first { row in
            let kind: String = row["kind"]
            switch prepared.content {
            case .text(let text):
                // String equality ignores Unicode composition, so compare the bytes.
                guard let saved: String = row["content"] else { return false }
                return saved.utf8.elementsEqual(text.utf8)
            case .image: return kind == ClipKind.image.rawValue
            case .files: return kind == ClipKind.file.rawValue
            }
        }
        return match.flatMap { UUID(uuidString: $0["id"]) }
    }

    private static func attach(_ info: ImageInfo, _ prepared: Prepared, to itemID: UUID, at date: Date, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO attachments (id, hash, relativePath, contentType, byteCount, width, height, createdAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (hash) DO NOTHING
                """,
            arguments: [
                UUID().uuidString, prepared.hash, AttachmentStorage.relativePath(prepared.hash), prepared.imageType,
                info.byteCount, info.width, info.height, date
            ]
        )
        try db.execute(
            sql: "INSERT INTO item_attachments (itemID, attachmentID, position) SELECT ?, id, 0 FROM attachments WHERE hash = ?",
            arguments: [itemID.uuidString, prepared.hash]
        )
    }

    static func insert(_ item: ClipItem, title: RowTitle? = nil, hash: String? = nil, into db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, language, isManual, isConcealed,
                    sourceBundleID, sourceName, createdAt, lastCopiedAt, updatedAt, pinnedAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                item.id.uuidString, item.text, "",
                searchText(item.content, source: item.sourceName),
                hash ?? AttachmentStorage.hash(Data((item.text ?? "").utf8)),
                item.type.kind.rawValue, item.type.language?.rawValue, item.isManual, item.isConcealed,
                item.sourceBundleID, item.sourceName, item.lastCopiedAt, item.lastCopiedAt, item.lastCopiedAt, item.pinnedAt
            ]
        )
        try setTitle(
            title ?? .make(item.content, type: item.type, imageText: item.imageText, isConcealed: item.isConcealed),
            "id = ?",
            [item.id.uuidString],
            db
        )
        try addCopy(of: item.id, at: item.lastCopiedAt, db)
    }

    private static func addCopy(of id: UUID, at date: Date, _ db: Database) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO clipboard_copies (itemID, copiedAt) VALUES (?, ?)", arguments: [id.uuidString, date])
    }
}
