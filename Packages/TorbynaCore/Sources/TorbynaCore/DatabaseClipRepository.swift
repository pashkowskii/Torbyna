import CoreGraphics
import Foundation
import GRDB
import Synchronization

/// The history in SQLite. The actor keeps database changes and image files in step.
public actor DatabaseClipRepository: ClipRepository {
    private let writer: any DatabaseWriter
    private let storage: AttachmentStorage
    private let usesIndex: Bool
    /// Here the app looks for the files of the user. A network disk may not answer for a while, and nothing else has to wait for it.
    private let disk: DispatchQueue
    /// The deleted items that can still be brought back. They are only in memory: if the app is killed, the items stay in the history.
    private let deleted = Mutex<Set<UUID>>([])
    /// The items with unfinished changes, see `keep`
    private let changing = Mutex<Set<UUID>>([])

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

    func close() throws { try writer.close() }

    // MARK: Reading

    /// The filter and the text of the query. Every condition starts with AND.
    nonisolated private func conditions(_ query: ClipQuery) -> (sql: String, arguments: StatementArguments) {
        var conditions: [String] = []
        var arguments: StatementArguments = []
        func add(_ condition: String, _ values: StatementArguments) {
            conditions.append(condition)
            arguments += values
        }
        func add(_ type: ClipCollection.TypeRule) {
            switch type {
            case .kind(let kind): add("kind = ?", [kind.rawValue])
            case .language(let language): add("kind = 'code' AND language IS ?", [language?.rawValue])
            }
        }
        let deleted = deleted.withLock(\.self)
        if !deleted.isEmpty { add("id \(Self.isNotOneOf)", [Self.list(deleted)]) }
        func add(tag: UUID) { add("id IN (SELECT itemID FROM clipboard_item_tags WHERE tagID = ?)", [tag.uuidString]) }
        switch query.filter {
        case .all, .pinned: break
        case .kind(let kind): add(.kind(kind))
        case .language(let language): add(.language(language))
        case .tag(let id): add(tag: id)
        case .collection(let collection):
            if let type = collection.type { add(type) }
            if let source = collection.source { add("sourceBundleID = ?", [source.bundleID]) }
            if let id = collection.tagID { add(tag: id) }
        }
        if !query.text.isEmpty {
            let words = SearchWords.words(Self.searchForm(query.text))
            // The trigram index does not find texts shorter than three characters.
            let indexed = usesIndex ? words.filter { $0.unicodeScalars.count >= 3 && !$0.contains("\0") } : []
            if !indexed.isEmpty {
                let phrases = indexed.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                add("rowID IN (SELECT rowid FROM clipboard_search WHERE clipboard_search MATCH ?)", [phrases.joined(separator: " AND ")])
            }
            // Not LIKE or lower(): in SQLite they change the case of Latin letters only.
            for word in words where !indexed.contains(word) { add("instr(searchText, ?) > 0", [word]) }
        }
        return (conditions.map { " AND \($0)" }.joined(), arguments)
    }

    public func list(_ query: ClipQuery, after last: ClipSummary?, limit: Int) throws -> ClipList {
        let (filter, filterArguments) = conditions(query)
        let (items, itemArguments) = Self.items(copiedIn: query.dates), copiedAt = query.dates == nil ? "lastCopiedAt" : "datedAt"
        let arguments = itemArguments + filterArguments
        let words = query.text.isEmpty ? [] : SearchWords.words(Self.searchForm(query.text))
        // Read only while searching: the text may be long.
        let foundText = words.isEmpty ? "NULL" : """
            CASE kind WHEN 'image' THEN (\(Self.imageTextQuery) = clipboard_items.id) WHEN 'file' THEN (\(Self.fileTextQuery) = clipboard_items.id) END
            """
        let searchText = words.isEmpty ? "NULL" : "CASE WHEN kind IN ('image', 'file') THEN searchText END"
        let secretAreas = "CASE kind WHEN 'image' THEN (\(Self.imageQuery("secretAreas")) = clipboard_items.id) WHEN 'file' THEN (SELECT secretAreas FROM \(Self.filePictures)) END"
        let files = """
            CASE kind WHEN 'file' THEN (SELECT COUNT(*) FROM item_files WHERE itemID = clipboard_items.id) ELSE 0 END AS files,
            CASE kind WHEN 'file' THEN (SELECT COUNT(*) FROM item_files WHERE itemID = clipboard_items.id AND isImage) ELSE 0 END AS fileImages,
            CASE kind WHEN 'file' THEN EXISTS (SELECT 1 FROM file_texts WHERE itemID = clipboard_items.id AND secretAreas IS NOT NULL) ELSE 0 END AS hasFileSecrets
            """
        let deleted = deletedIDs

        return try readSync { db in
            let tags = try Self.tags(db)
            func page(_ group: String, _ key: String, after last: ClipSummary?, limit: Int) throws -> [ClipSummary] {
                guard limit > 0 else { return [] }
                var arguments = arguments
                var start = ""
                if let last {
                    start = " AND (\(key) < ? OR (\(key) = ? AND id > ?))"
                    arguments += [last.sortKey, last.sortKey, last.id.uuidString]
                }
                return try Row.fetchAll(db, sql: """
                    SELECT id, snippet, titleVersion, titleSecrets, hasSecrets, \(Self.hasFormats) AS hasFormats, kind, language, isConcealed, sourceBundleID, sourceName, \(copiedAt) AS shownAt, pinnedAt, \(key) AS sortKey, \(foundText) AS foundText, \(searchText) AS searchText, \(secretAreas) AS secretAreas, \(files), \(Self.tagIDs) AS tagIDs FROM \(items)
                    WHERE \(group)\(filter)\(start) ORDER BY \(key) DESC, id LIMIT ?
                    """, arguments: arguments + [limit]).map { Self.summary($0, words: words, tags: tags) }
            }
            var rows: [ClipSummary] = []
            if last?.isPinned != false {
                rows = try page("pinnedAt IS NOT NULL", "pinnedAt", after: last, limit: limit)
            }
            if query.filter != .pinned {
                let start = last?.isPinned == false ? last : nil
                // The plus keeps SQLite from the index of `pinnedAt`: almost every item has NULL there, and all of them would be sorted.
                rows += try page("+pinnedAt IS NULL", copiedAt, after: start, limit: limit - rows.count)
            }
            let group = query.filter == .pinned ? "pinnedAt IS NOT NULL" : "TRUE"
            let total = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(items) WHERE \(group)\(filter)", arguments: arguments)!
            let isEmpty = try total == 0 && !Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM clipboard_items WHERE id \(Self.isNotOneOf))", arguments: [deleted])!
            return ClipList(items: rows, total: total, historyIsEmpty: isEmpty)
        }
    }

    /// The items copied in this time, each one once with its latest copy in `datedAt`.
    private static func items(copiedIn dates: Range<Date>?) -> (sql: String, arguments: StatementArguments) {
        guard let dates else { return ("clipboard_items", []) }
        return ("""
            clipboard_items JOIN (
                SELECT itemID AS datedID, MAX(copiedAt) AS datedAt FROM clipboard_copies WHERE copiedAt >= ? AND copiedAt < ? GROUP BY itemID
            ) ON datedID = clipboard_items.id
            """, [dates.lowerBound, dates.upperBound])
    }

    /// Reads outside the actor, so counting never delays the list.
    nonisolated public func sectionCounts(_ query: ClipQuery) async throws -> SectionCounts {
        let (items, itemArguments) = Self.items(copiedIn: query.dates)
        let (found, foundArguments) = conditions(ClipQuery(text: query.text))
        return try await writer.read { db in
            var parts = [
                "SELECT 'kind' AS part, kind AS name, COUNT(*) AS number FROM found GROUP BY kind",
                "SELECT 'language', IFNULL(language, ''), COUNT(*) FROM found WHERE kind = 'code' GROUP BY language",
                "SELECT 'pinned', '', COUNT(pinnedAt) FROM found",
                "SELECT 'tag', tagID, COUNT(*) FROM clipboard_item_tags JOIN found ON found.id = itemID GROUP BY tagID",
            ]
            var arguments = itemArguments + foundArguments
            // SQLite takes up to 500 parts in one statement.
            for collection in try Self.collections(db).prefix(400) {
                let (condition, values) = self.conditions(ClipQuery(filter: .collection(collection)))
                parts.append("SELECT 'collection', ?, COUNT(*) FROM found WHERE TRUE\(condition)")
                arguments += [collection.id.uuidString] + values
            }
            var counts = SectionCounts()
            // The search runs once for all sections.
            for row in try Row.fetchAll(db, sql: """
                WITH found AS MATERIALIZED (SELECT id, kind, language, sourceBundleID, pinnedAt FROM \(items) WHERE TRUE\(found))
                \(parts.joined(separator: " UNION ALL "))
                """, arguments: arguments) {
                let name: String = row["name"], number: Int = row["number"]
                guard number > 0 else { continue }
                switch row["part"] as String {
                case "kind":
                    counts.all += number
                    ClipKind(rawValue: name).map { counts.kinds[$0] = number }
                case "language":
                    // A language that this version does not know has no filter either.
                    if name.isEmpty { counts.languages[nil] = number } else if let language = ClipLanguage(rawValue: name) { counts.languages[language] = number }
                case "pinned": counts.pinned = number
                case "tag": UUID(uuidString: name).map { counts.tags[$0] = number }
                default: UUID(uuidString: name).map { counts.collections[$0] = number }
                }
            }
            return counts
        }
    }

    public func dayCounts(_ query: ClipQuery, in dates: Range<Date>, calendar: Calendar) throws -> [Date: Int] {
        let (filter, arguments) = conditions(query)
        let group = query.filter == .pinned ? "pinnedAt IS NOT NULL" : "TRUE"
        return try readSync { db in
            // Days belong to the time zone of the Mac, so they are counted in Swift.
            var days: [Date: Set<String>] = [:]
            let rows = try Row.fetchCursor(db, sql: """
                SELECT itemID, copiedAt FROM clipboard_copies JOIN clipboard_items ON clipboard_items.id = itemID
                WHERE copiedAt >= ? AND copiedAt < ? AND \(group)\(filter)
                """, arguments: [dates.lowerBound, dates.upperBound] + arguments)
            while let row = try rows.next() { days[calendar.startOfDay(for: row["copiedAt"]), default: []].insert(row["itemID"]) }
            return days.mapValues(\.count)
        }
    }

    public func firstCopyDate() throws -> Date? { try readSync { try Date.fetchOne($0, sql: "SELECT MIN(copiedAt) FROM clipboard_copies WHERE itemID \(Self.isNotOneOf)", arguments: [deletedIDs]) } }

    nonisolated public func item(_ id: UUID) async throws -> ClipItem {
        var (item, files) = try await savedItem(id)
        if !files.isEmpty { item.content = .files(await onDisk { [files] in files.map(\.url) }) }
        return item
    }

    /// The copied files come apart: looking for them may take long.
    private func savedItem(_ id: UUID) throws -> (item: ClipItem, files: [CopiedFile]) {
        try readSync { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT *, \(Self.tagIDs) AS tagIDs, \(Self.hasFormats) AS hasFormats FROM clipboard_items WHERE id = ?", arguments: [id.uuidString]) else {
                throw ClipRepositoryError.itemNotFound
            }
            let type = Self.type(row), files = type.kind == .file ? try Self.files(id, db) : []
            let content: ClipContent = switch type.kind {
            case .image: try Self.imageInfo(id, db)
            case .file: .files([])
            default: .text(row["content"] ?? "")
            }
            let isConcealed: Bool = row["isConcealed"]
            var pictures: [Int: [ImageArea]] = [:], imageText = try String.fetchOne(db, sql: Self.imageTextQuery + " = ?", arguments: [id.uuidString])
            if type.kind == .file {
                for file in try Row.fetchAll(db, sql: "SELECT position, secretAreas FROM item_files LEFT JOIN file_texts USING (itemID, position) WHERE itemID = ? AND isImage", arguments: [id.uuidString]) {
                    pictures[file["position"]] = isConcealed ? [.whole] : Self.areas(file["secretAreas"])
                }
                if files.count == 1, !pictures.isEmpty { imageText = try String.fetchOne(db, sql: Self.fileTextQuery + " = ?", arguments: [id.uuidString]) }
            }
            return (ClipItem(
                id: id, content: content, type: type, isManual: row["isManual"],
                sourceBundleID: row["sourceBundleID"], sourceName: row["sourceName"],
                lastCopiedAt: row["lastCopiedAt"], pinnedAt: row["pinnedAt"],
                imageText: imageText.flatMap { $0.isEmpty ? nil : $0 },
                tags: Self.tags(of: row, among: try Self.tags(db)), isConcealed: isConcealed,
                hiddenAreas: Self.hiddenAreas(try String.fetchOne(db, sql: Self.imageQuery("secretAreas") + " = ?", arguments: [id.uuidString]), row),
                filePictures: pictures,
                hasFormats: row["hasFormats"]
            ), files)
        }
    }

    nonisolated public func payload(_ id: UUID) async throws -> ClipCapture.Payload {
        switch try await item(id).content {
        case .text(let text): .text(text)
        case .files(let urls): .files(urls)
        case .image: .image(try await original(id))
        }
    }

    private func original(_ id: UUID) throws -> Data {
        guard let data = try? storage.read(originalHash(id)) else { throw ClipRepositoryError.imageUnavailable }
        return data
    }

    /// Decoding runs outside the actor, so a large image does not delay the search.
    nonisolated public func thumbnail(_ id: UUID, maxPixelSize: Int) async throws -> CGImage {
        let position = try await writer.read { try Int.fetchOne($0, sql: "SELECT position FROM item_files WHERE itemID = ? AND isImage ORDER BY position", arguments: [id.uuidString]) }
        if let position { return try await fileImage(id, at: position, maxPixelSize: maxPixelSize) }
        let hash = try await originalHash(id)
        guard let data = try? storage.read(hash), let image = AttachmentStorage.thumbnail(of: data, maxPixelSize: maxPixelSize) else {
            throw ClipRepositoryError.imageUnavailable
        }
        return image
    }

    /// A folder that the user has not allowed, a file in the cloud or a broken one gives an error like a deleted file.
    nonisolated public func fileImage(_ id: UUID, at position: Int, maxPixelSize: Int) async throws -> CGImage {
        let file = try await writer.read { try Self.file(id, position, $0) }
        // Many large files at once would take the memory and all threads.
        await Self.fileImages.wait()
        // The row may have been scrolled away meanwhile.
        let image = Task.isCancelled ? nil : await Task.detached(priority: .userInitiated) { file.flatMap { ImageFile.image($0.url, maxPixelSize: maxPixelSize) } }.value
        await Self.fileImages.signal()
        guard let image else { throw ClipRepositoryError.imageUnavailable }
        return image
    }

    private static let fileImages = Places(3)

    /// Lets in only a few at a time, in the order they came.
    private actor Places {
        private var free: Int
        private var waiting: [CheckedContinuation<Void, Never>] = []

        init(_ count: Int) { free = count }

        func wait() async {
            if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
        }

        func signal() { if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } }
    }

    private func originalHash(_ id: UUID) throws -> String {
        let hash = try readSync { db in
            try String.fetchOne(db, sql: """
                SELECT hash FROM attachments JOIN item_attachments ON attachmentID = attachments.id
                WHERE itemID = ? ORDER BY position
                """, arguments: [id.uuidString])
        }
        guard let hash else { throw ClipRepositoryError.itemNotFound }
        return hash
    }

    // MARK: Formats

    private static let hasFormats = "EXISTS (SELECT 1 FROM item_formats WHERE itemID = clipboard_items.id)"

    private static func formatsFile(_ id: UUID, _ db: Database) throws -> String? {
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
        let data = try formats.encoded(), file = AttachmentStorage.randomName()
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
            try db.execute(sql: """
                INSERT INTO item_formats (itemID, file, byteCount) SELECT id, ?, ? FROM clipboard_items WHERE id = ? AND content IS NOT NULL
                ON CONFLICT (itemID) DO UPDATE SET file = excluded.file, byteCount = excluded.byteCount
                """, arguments: [file, byteCount, id.uuidString])
            return db.changesCount > 0 ? old : file
        }
    }

    // MARK: Pictures of formatted texts

    public func pictures(_ id: UUID) throws -> [String: PictureFacts] {
        let rows = try readSync { try Row.fetchAll($0, sql: "SELECT key, width, height, secretAreas FROM item_pictures WHERE itemID = ?", arguments: [id.uuidString]) }
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["key"], PictureFacts(width: $0["width"], height: $0["height"], secretAreas: Self.areas($0["secretAreas"]))) })
    }

    nonisolated public func picture(_ key: String, of id: UUID) async throws -> Data {
        let file = try await writer.read { try String.fetchOne($0, sql: "SELECT file FROM item_pictures WHERE itemID = ? AND key = ?", arguments: [id.uuidString, key]) }
        guard let file, let data = try? storage.read(file) else { throw ClipRepositoryError.imageUnavailable }
        return data
    }

    /// Notes the pictures that came with the copy and returns the ones that have to be downloaded. The pictures of earlier formats are forgotten.
    nonisolated public func findPictures(_ id: UUID) async throws -> [PictureLink] {
        guard let formats = try await formats(id), let text = try await item(id).text else { return [] }
        let formatted: FormattedText? = await Task.detached(priority: .utility) { if case .formatted(let text) = FormattedText.read(formats, text: text) { text } else { nil } }.value
        return try await notePictures(formatted?.pictures ?? [], formatted?.embedded ?? [:], of: id)
    }

    private func notePictures(_ pictures: [FormattedText.Picture], _ embedded: [String: EmbeddedPicture], of id: UUID) throws -> [PictureLink] {
        let keys = pictures.compactMap(\.key), arguments: StatementArguments = [id.uuidString, String(decoding: try JSONEncoder().encode(keys), as: UTF8.self)]
        let (unused, known) = try writeSync { db in
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM clipboard_items WHERE id = ?)", arguments: [id.uuidString])! else { return ([String](), Set(keys)) }
            let old = "itemID = ? AND key NOT IN (SELECT value FROM json_each(?))"
            let unused = try String.fetchAll(db, sql: "SELECT file FROM item_pictures WHERE file IS NOT NULL AND \(old)", arguments: arguments)
            try db.execute(sql: "DELETE FROM item_pictures WHERE \(old)", arguments: arguments)
            for (key, picture) in embedded {
                try db.execute(
                    sql: "INSERT OR IGNORE INTO item_pictures (itemID, key, width, height, version) VALUES (?, ?, ?, ?, ?)",
                    arguments: [id.uuidString, key, picture.size.width, picture.size.height, Self.pictureVersion(picture.data, picture.size)]
                )
            }
            return (unused, Set(try String.fetchAll(db, sql: "SELECT key FROM item_pictures WHERE itemID = ?", arguments: [id.uuidString])))
        }
        storage.remove(unused)
        return pictures.compactMap { picture in picture.key.flatMap { key in picture.link.flatMap { known.contains(key) ? nil : PictureLink(key: key, url: $0) } } }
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
            let old = try String.fetchOne(db, sql: "SELECT file FROM item_pictures WHERE itemID = ? AND key = ?", arguments: [id.uuidString, key])
            try db.execute(sql: """
                INSERT INTO item_pictures (itemID, key, file, width, height, version) SELECT itemID, ?, ?, ?, ?, ? FROM item_formats WHERE itemID = ?
                ON CONFLICT (itemID, key) DO UPDATE SET file = excluded.file, width = excluded.width, height = excluded.height, version = excluded.version, secretAreas = NULL
                """, arguments: [key, file, size.width, size.height, version, id.uuidString])
            return db.changesCount > 0 ? old : file
        }
    }

    /// The next picture to look for passwords in, from the newest texts to the oldest.
    nonisolated public func nextUnreadPicture() async throws -> UnreadPicture? {
        while true {
            let row = try await writer.read { db in
                try Row.fetchOne(db, sql: """
                    SELECT itemID, key, file FROM item_pictures JOIN clipboard_items ON id = itemID
                    WHERE version < ? ORDER BY lastCopiedAt DESC, item_pictures.rowid LIMIT 1
                    """, arguments: [TextRecognizer.version]).map { (id: $0["itemID"] as String, key: $0["key"] as String, file: $0["file"] as String?) }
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

    /// The pictures of the text that is being read. Opening the text again for every one of them would take long.
    private var openPictures: (id: UUID, pictures: [String: EmbeddedPicture])?
    private func keepPictures(_ pictures: (id: UUID, pictures: [String: EmbeddedPicture])?) { openPictures = pictures }

    nonisolated private func embeddedPicture(_ key: String, of id: UUID) async throws -> Data? {
        if let open = await openPictures, open.id == id, let picture = open.pictures[key] { return picture.data }
        guard let formats = try await formats(id), let text = try await item(id).text, case .formatted(let formatted) = FormattedText.read(formats, text: text) else { return nil }
        await keepPictures((id, formatted.embedded))
        return formatted.embedded[key]?.data
    }

    /// A result for an already deleted picture is dropped.
    public func savePictureSecrets(_ areas: [ImageArea], for picture: UnreadPicture) throws {
        let json = areas.isEmpty ? nil : String(decoding: try JSONEncoder().encode(areas), as: UTF8.self)
        try writeSync { db in
            try db.execute(sql: "UPDATE item_pictures SET version = ?, secretAreas = ? WHERE itemID = ? AND key = ?", arguments: [TextRecognizer.version, json, picture.itemID.uuidString, picture.key])
        }
    }

    private static func areas(_ json: String?) -> [ImageArea] { json.flatMap { try? JSONDecoder().decode([ImageArea].self, from: Data($0.utf8)) } ?? [] }

    // MARK: Adding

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
            content: .text(text), type: type, title: .make(.text(text), type: type, isConcealed: capture.isConcealed), hash: AttachmentStorage.hash(Data(text.utf8))
        )
        return try await add(capture, prepared: prepared, limits: limits)
    }

    private static func prepare(_ urls: [URL]) -> Prepared {
        let files = urls.map { CopiedFile($0) }, hash = AttachmentStorage.hash(Data(files.map(\.path).joined(separator: "\0").utf8))
        return Prepared(content: .files(urls), type: ClipType(.file), title: .make(.files(urls), type: ClipType(.file)), hash: hash, files: files)
    }

    /// The text, its formats and its pictures get into the history together.
    nonisolated private func add(_ capture: ClipCapture, _ text: String, _ edit: ClipCapture.Edit, _ limits: RetentionLimits) async throws -> UUID? {
        let type = ClipType(.text), data = try edit.formats.encoded(), file = AttachmentStorage.randomName()
        let prepared = Prepared(content: .text(text), type: type, title: .make(.text(text), type: type, isConcealed: capture.isConcealed), hash: Self.hash(text, edit.formats), formats: (file, data.count))
        var known: Set<String> = []
        if case .formatted(let shown) = FormattedText.read(edit.formats, text: text) { known = Set(shown.pictures.filter { $0.link != nil }.compactMap(\.key)) }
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
                return (id, try Self.enforce(limits, at: capture.date, except: Self.list(deleted.withLock(\.self).subtracting([id]).union(changing.withLock(\.self))), db))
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
    private struct CopiedFile {
        let path: String, name: String, bookmark: Data?

        init(_ url: URL) { (path, name, bookmark) = (url.standardizedFileURL.path, url.lastPathComponent, try? url.bookmarkData()) }
        init(_ row: Row) { (path, name, bookmark) = (row["path"], row["name"], row["bookmark"]) }

        /// The bookmark finds a moved or renamed file. Without it the saved path is used.
        var url: URL {
            if !FileManager.default.fileExists(atPath: path), let bookmark {
                var isStale = false
                if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &isStale) { return url }
            }
            return URL(filePath: path)
        }
    }

    nonisolated private func onDisk<Result: Sendable>(_ body: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in disk.async { continuation.resume(returning: body()) } }
    }

    private static func save(_ prepared: Prepared, _ capture: ClipCapture, _ db: Database) throws -> UUID {
        if let id = try duplicate(of: prepared, db) {
            func look() throws -> (type: ClipType, isConcealed: Bool) {
                let row = try Row.fetchOne(db, sql: "SELECT kind, language, isConcealed FROM clipboard_items WHERE id = ?", arguments: [id.uuidString])!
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
            if capture.isConcealed { try db.execute(sql: "UPDATE clipboard_items SET isConcealed = 1 WHERE id = ?", arguments: [id.uuidString]) }
            var foundText: String?
            if case .files = prepared.content {
                // The files may have changed since then. The old text works until the new one is ready.
                try db.execute(sql: "UPDATE file_texts SET version = 0 WHERE itemID = ?", arguments: [id.uuidString])
                foundText = try String.fetchOne(db, sql: fileTextQuery + " = ?", arguments: [id.uuidString])
            }
            if case .image = prepared.content {
                // The copy may have brought back a lost original, so a failed analysis gets another try.
                try db.execute(sql: "DELETE FROM content_analysis WHERE text IS NULL AND secretAreas IS NULL AND attachmentID IN (SELECT id FROM attachments WHERE hash = ?)", arguments: [prepared.hash])
                foundText = try String.fetchOne(db, sql: imageTextQuery + " = ?", arguments: [id.uuidString])
            }
            let new = try look()
            if new != old {
                let isPrepared = foundText == nil && new == (prepared.type, capture.isConcealed)
                let title = isPrepared ? prepared.title : RowTitle.make(prepared.content, type: new.type, imageText: foundText, isConcealed: new.isConcealed)
                try setTitle(title, "id = ?", [id.uuidString], db)
            }
            let search = searchText(prepared.content, foundText: foundText, source: capture.sourceName)
            // A copy that waited for its writing may be older than the last one.
            try db.execute(sql: """
                UPDATE clipboard_items SET lastCopiedAt = ?, updatedAt = ?, sourceBundleID = ?, sourceName = ?, searchText = ?
                WHERE id = ? AND lastCopiedAt <= ?
                """, arguments: [capture.date, capture.date, capture.sourceBundleID, capture.sourceName, search, id.uuidString, capture.date])
            try addCopy(of: id, at: capture.date, db)
            return id
        }
        let item = ClipItem(
            content: prepared.content, type: prepared.type,
            sourceBundleID: capture.sourceBundleID, sourceName: capture.sourceName, lastCopiedAt: capture.date, isConcealed: capture.isConcealed
        )
        try insert(item, title: prepared.title, hash: prepared.hash, into: db)
        switch prepared.content {
        case .text:
            guard let formats = prepared.formats else { break }
            try db.execute(sql: "INSERT INTO item_formats (itemID, file, byteCount) VALUES (?, ?, ?)", arguments: [item.id.uuidString, formats.file, formats.byteCount])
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
        let rows = try Row.fetchAll(db, sql: "SELECT id, kind, content FROM clipboard_items WHERE contentHash = ?", arguments: [prepared.hash])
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
        try db.execute(sql: """
            INSERT INTO attachments (id, hash, relativePath, contentType, byteCount, width, height, createdAt)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT (hash) DO NOTHING
            """, arguments: [
                UUID().uuidString, prepared.hash, AttachmentStorage.relativePath(prepared.hash), prepared.imageType,
                info.byteCount, info.width, info.height, date,
            ])
        try db.execute(
            sql: "INSERT INTO item_attachments (itemID, attachmentID, position) SELECT ?, id, 0 FROM attachments WHERE hash = ?",
            arguments: [itemID.uuidString, prepared.hash]
        )
    }

    private static func insert(_ item: ClipItem, title: RowTitle? = nil, hash: String? = nil, into db: Database) throws {
        try db.execute(sql: """
            INSERT INTO clipboard_items (id, content, snippet, searchText, contentHash, kind, language, isManual, isConcealed,
                sourceBundleID, sourceName, createdAt, lastCopiedAt, updatedAt, pinnedAt)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
                item.id.uuidString, item.text, "",
                searchText(item.content, source: item.sourceName),
                hash ?? AttachmentStorage.hash(Data((item.text ?? "").utf8)),
                item.type.kind.rawValue, item.type.language?.rawValue, item.isManual, item.isConcealed,
                item.sourceBundleID, item.sourceName, item.lastCopiedAt, item.lastCopiedAt, item.lastCopiedAt, item.pinnedAt,
            ])
        try setTitle(title ?? .make(item.content, type: item.type, imageText: item.imageText, isConcealed: item.isConcealed), "id = ?", [item.id.uuidString], db)
        try addCopy(of: item.id, at: item.lastCopiedAt, db)
    }

    private static func addCopy(of id: UUID, at date: Date, _ db: Database) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO clipboard_copies (itemID, copiedAt) VALUES (?, ?)", arguments: [id.uuidString, date])
    }

    // MARK: Changing

    public func markUsed(_ ids: [UUID], at date: Date) throws {
        try update(ids, "usageCount = usageCount + 1, lastUsedAt = ?", [date])
    }

    public func setPinned(_ pinned: Bool, ids: [UUID], at date: Date) throws {
        // Unpinning an old item does not remove it at once: the limits apply at the next cleanup.
        try update(ids, "pinnedAt = \(pinned ? "COALESCE(pinnedAt, ?)" : "NULL"), updatedAt = ?", pinned ? [date, date] : [date])
    }

    nonisolated public func setManualType(_ type: ClipType?, id: UUID) async throws {
        let item = try await item(id)
        guard let text = item.text, type?.isChangeable != false else { return }
        let new = type ?? ClipClassifier.classify(text)
        try await setType(new, isManual: type != nil, title: .make(item.content, type: new, isConcealed: item.isConcealed), id: id)
    }

    private func setType(_ new: ClipType, isManual: Bool, title: RowTitle, id: UUID) throws {
        try writeSync { db in
            try db.execute(
                sql: "UPDATE clipboard_items SET kind = ?, language = ?, isManual = ?, updatedAt = ? WHERE id = ?",
                arguments: [new.kind.rawValue, new.language?.rawValue, isManual, Date(), id.uuidString]
            )
            guard db.changesCount > 0 else { throw ClipRepositoryError.itemNotFound }
            try Self.setTitle(title, "id = ?", [id.uuidString], db)
        }
    }

    /// Detects the types of saved texts again after the rules have changed. Manual corrections stay. Returns whether anything changed.
    public func detectTypesAgain() async throws -> Bool {
        guard try readSync({ try Int.fetchOne($0, sql: "PRAGMA user_version") ?? 0 }) < ClipClassifier.version else { return false }
        var last: Int64 = 0
        var hasChanges = false
        while let page = try detectPage(after: last) {
            last = page.last
            hasChanges = hasChanges || page.hasChanges
            // Copies and searches go in between.
            await Task.yield()
        }
        try writeSync { try $0.execute(sql: "PRAGMA user_version = \(ClipClassifier.version)") }
        return hasChanges
    }

    private func detectPage(after last: Int64) throws -> (last: Int64, hasChanges: Bool)? {
        let rows = try readSync { db in
            try Row.fetchAll(db, sql: """
                SELECT rowID, content, contentHash, kind, language FROM clipboard_items
                WHERE rowID > ? AND isManual = 0 AND content IS NOT NULL ORDER BY rowID LIMIT 20
                """, arguments: [last])
        }
        guard let end = rows.last else { return nil }
        let changes: [(Int64, ClipType)] = rows.compactMap { row in
            let old = (kind: row["kind"] as String, language: row["language"] as String?)
            // The result of the editor is always a text.
            guard row["contentHash"] == AttachmentStorage.hash(Data((row["content"] as String).utf8)) else { return nil }
            let type = ClipClassifier.classify(row["content"])
            // An editor may have named this language, so an unclear text does not take it away.
            if old.language != nil, type.language == nil, [.text, .code, .command].contains(type.kind) { return nil }
            // It also knows TypeScript from JavaScript in a line that fits both. YAML and HTML are known more exactly from the content.
            if let language = old.language.flatMap(ClipLanguage.init), language.family == type.language?.family, ![.yaml, .html].contains(language) { return nil }
            return old == (type.kind.rawValue, type.language?.rawValue) ? nil : (row["rowID"], type)
        }
        if !changes.isEmpty {
            try writeSync { db in
                for (rowID, type) in changes {
                    try db.execute(
                        // The title follows the type, see `updateTitles`.
                        sql: "UPDATE clipboard_items SET kind = ?, language = ?, titleVersion = 0 WHERE rowID = ?",
                        arguments: [type.kind.rawValue, type.language?.rawValue, rowID]
                    )
                }
            }
        }
        return (end["rowID"], !changes.isEmpty)
    }

    /// Makes the titles of saved items again after their rules have changed. Returns whether anything changed.
    nonisolated public func updateTitles() async throws -> Bool {
        var last = Int64.max, hasChanges = false
        // The newest items first: the list begins with them. Copies and searches go in between.
        while let page = try await untitledPage(before: last), let end = page.last {
            last = end.rowID
            let titles = page.map { ($0.rowID, $0.title()) }
            try await save(titles)
            hasChanges = true
        }
        return hasChanges
    }

    private struct Untitled: Sendable {
        let rowID: Int64, type: ClipType, isConcealed: Bool
        let content: String?, names: String, foundText: String?, width: Int?, height: Int?

        func title() -> RowTitle {
            if let content { return .make(.text(content), type: type, isConcealed: isConcealed) }
            guard type.kind == .image, let width, let height else { return RowTitle(text: names, secrets: [], hasSecrets: false) }
            return .make(imageText: foundText, width: width, height: height, isConcealed: isConcealed)
        }
    }

    private func untitledPage(before last: Int64) throws -> [Untitled]? {
        try readSync { db in
            try Row.fetchAll(db, sql: """
                SELECT rowID, content, snippet, kind, language, isConcealed, (\(Self.imageTextQuery) = clipboard_items.id) AS foundText,
                    (SELECT width FROM attachments JOIN item_attachments ON attachmentID = attachments.id WHERE itemID = clipboard_items.id) AS width,
                    (SELECT height FROM attachments JOIN item_attachments ON attachmentID = attachments.id WHERE itemID = clipboard_items.id) AS height
                FROM clipboard_items WHERE titleVersion < ? AND rowID < ? ORDER BY rowID DESC LIMIT 20
                """, arguments: [RowTitle.version, last]).map {
                    Untitled(
                        rowID: $0["rowID"], type: Self.type($0), isConcealed: $0["isConcealed"],
                        content: $0["content"], names: $0["snippet"], foundText: $0["foundText"], width: $0["width"], height: $0["height"]
                    )
                }
        }
    }

    private func save(_ titles: [(rowID: Int64, title: RowTitle)]) throws {
        try writeSync { db in
            // A title that was made meanwhile with a new type or text is newer.
            for (rowID, title) in titles { try Self.setTitle(title, "rowID = ? AND titleVersion < \(RowTitle.version)", [rowID], db) }
        }
    }

    public func languages() throws -> Set<ClipLanguage> {
        try readSync { db in
            Set(try String.fetchAll(db, sql: "SELECT DISTINCT language FROM clipboard_items WHERE language IS NOT NULL AND id \(Self.isNotOneOf)", arguments: [deletedIDs]).compactMap(ClipLanguage.init))
        }
    }

    // MARK: Deleting

    /// Conditions with one argument for any number of identifiers, see `list`.
    private static let isOneOf = "IN (SELECT value FROM json_each(?))", isNotOneOf = "NOT \(isOneOf)"
    private static func list(_ ids: some Sequence<UUID>) -> String { "[" + ids.map { "\"\($0.uuidString)\"" }.joined(separator: ",") + "]" }
    private var deletedIDs: String { Self.list(deleted.withLock(\.self)) }

    public func deleteLater(_ ids: [UUID]) throws {
        try finishDeletion()
        let found = try readSync { try String.fetchAll($0, sql: "SELECT id FROM clipboard_items WHERE id \(Self.isOneOf)", arguments: [Self.list(ids)]) }.compactMap(UUID.init)
        guard !found.isEmpty else { throw ClipRepositoryError.itemNotFound }
        deleted.withLock { $0 = Set(found) }
    }

    public func waitingDeletion() -> Set<UUID> { deleted.withLock(\.self) }

    public func undoDeletion() { deleted.withLock { $0 = [] } }

    public func finishDeletion() throws {
        // After an error the items are in the history again.
        let ids = deleted.withLock { ids in defer { ids = [] }; return ids }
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
        storage.remove(try writeSync { try Self.enforce(limits, at: date, except: Self.list(deleted.withLock(\.self).union(changing.withLock(\.self))), $0) })
    }

    public func count(over limits: RetentionLimits, at date: Date) throws -> Int {
        let waiting = Self.list(deleted.withLock(\.self).union(changing.withLock(\.self)))
        return try writer.read { db in
            let all = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM clipboard_items WHERE \(Self.isUnderLimits)", arguments: [waiting]) ?? 0
            var recent = all
            if let days = limits.days {
                recent = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM clipboard_items WHERE \(Self.isUnderLimits) AND lastCopiedAt >= ?", arguments: [waiting, Self.oldest(days, date)]) ?? 0
            }
            return all - min(recent, limits.count ?? recent)
        }
    }

    public func keep(_ ids: Set<UUID>) { changing.withLock { $0 = ids } }

    // MARK: Unfinished changes

    nonisolated public func drafts() async throws -> [UUID: ItemDraft] {
        let rows = try await writer.read { db in
            try Row.fetchAll(db, sql: "SELECT itemID, content, (SELECT content FROM clipboard_items WHERE id = itemID) AS text FROM item_drafts")
                .map { (id: $0["itemID"] as String, content: $0["content"] as Data, text: $0["text"] as String?) }
        }
        var result: [UUID: ItemDraft] = [:]
        for row in rows {
            // What cannot be read stays, a newer version may understand it.
            guard let id = UUID(uuidString: row.id), let saved = try? JSONDecoder().decode(SavedDraft.self, from: row.content) else { continue }
            var embedded: [String: EmbeddedPicture] = [:]
            if saved.hasPictures, let text = row.text, let formats = try? await formats(id), case .formatted(let formatted) = FormattedText.read(formats, text: text) { embedded = formatted.embedded }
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
                try db.execute(sql: """
                    INSERT INTO item_drafts (itemID, content, changedAt) SELECT id, ?, ? FROM clipboard_items WHERE id = ?
                    ON CONFLICT (itemID) DO UPDATE SET content = excluded.content, changedAt = excluded.changedAt
                    """, arguments: [content, date, id.uuidString])
            }
        }
    }

    private func update(_ ids: [UUID], _ assignments: String, _ arguments: StatementArguments) throws {
        try writeSync { db in
            try db.execute(sql: "UPDATE clipboard_items SET \(assignments) WHERE id \(Self.isOneOf)", arguments: arguments + [Self.list(ids)])
            guard db.changesCount > 0 else { throw ClipRepositoryError.itemNotFound }
        }
    }

    /// Neither pinned nor tagged. Only such items are subject to the limits and the usual clearing. For the plus see `list`.
    private static let isRegular = "+pinnedAt IS NULL AND id NOT IN (SELECT itemID FROM clipboard_item_tags)"

    /// Neither kept nor being changed. Its argument is the list of items that wait.
    private static let isUnderLimits = "\(isRegular) AND id \(isNotOneOf) AND id NOT IN (SELECT itemID FROM item_drafts)"
    private static func oldest(_ days: Int, _ date: Date) -> Date { date.addingTimeInterval(-Double(days) * 86_400) }

    /// - Parameter deleted: the items that wait for their deletion or are changed now. They neither count nor disappear, so they can be brought back.
    private static func enforce(_ limits: RetentionLimits, at date: Date, except deleted: String, _ db: Database) throws -> [String] {
        var hashes: [String] = []
        if let days = limits.days {
            hashes += try deleteItems(where: "\(isUnderLimits) AND lastCopiedAt < ?", [deleted, oldest(days, date)], db).hashes
        }
        if let count = limits.count {
            hashes += try deleteItems(where: """
                rowID IN (SELECT rowID FROM clipboard_items WHERE \(isUnderLimits) ORDER BY lastCopiedAt DESC, rowID DESC LIMIT -1 OFFSET ?)
                """, [deleted, count], db).hashes
        }
        return hashes
    }

    /// Returns the originals, the formats and the pictures that no item refers to any more. Their files are removed after the transaction.
    private static func deleteItems(where condition: String, _ arguments: StatementArguments, _ db: Database) throws -> (count: Int, hashes: [String]) {
        let ids = try String.fetchAll(db, sql: "SELECT id FROM clipboard_items WHERE \(condition)", arguments: arguments)
        // Almost every copy ends here.
        guard !ids.isEmpty else { return (0, []) }
        let items: StatementArguments = [String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)]
        let formats = try String.fetchAll(db, sql: "SELECT file FROM item_formats WHERE itemID \(isOneOf)", arguments: items)
        let pictures = try String.fetchAll(db, sql: "SELECT file FROM item_pictures WHERE file IS NOT NULL AND itemID \(isOneOf)", arguments: items)
        try db.execute(sql: "DELETE FROM clipboard_items WHERE id \(isOneOf)", arguments: items)
        let unused = "id NOT IN (SELECT attachmentID FROM item_attachments)"
        let hashes = try String.fetchAll(db, sql: "SELECT hash FROM attachments WHERE \(unused)")
        try db.execute(sql: "DELETE FROM attachments WHERE \(unused)")
        return (ids.count, hashes + formats + pictures)
    }

    // MARK: Tags and collections

    private static let tagIDs = "(SELECT group_concat(tagID) FROM clipboard_item_tags WHERE itemID = clipboard_items.id)"

    private static func tags(of row: Row, among all: [ClipTag]) -> [ClipTag] {
        guard let ids: String = row["tagIDs"] else { return [] }
        let set = Set(ids.split(separator: ",").map(String.init))
        return all.filter { set.contains($0.id.uuidString) }
    }

    private static func tags(_ db: Database) throws -> [ClipTag] {
        try Row.fetchAll(db, sql: "SELECT id, name, color FROM tags").map {
            ClipTag(id: UUID(uuidString: $0["id"])!, name: $0["name"], color: TagColor(rawValue: $0["color"]) ?? .gray)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func collections(_ db: Database) throws -> [ClipCollection] {
        try Row.fetchAll(db, sql: "SELECT * FROM collections").map { row in
            let language: String? = row["language"]
            let kind = (row["kind"] as String?).flatMap(ClipKind.init)
            let bundleID: String? = row["sourceBundleID"]
            return ClipCollection(
                id: UUID(uuidString: row["id"])!, name: row["name"],
                type: language.map { .language(ClipLanguage(rawValue: $0)) } ?? kind.map { .kind($0) },
                source: bundleID.map { ClipSource(bundleID: $0, name: row["sourceName"] ?? $0) },
                tagID: (row["tagID"] as String?).flatMap(UUID.init)
            )
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func validName(_ name: String, among others: [String]) throws -> String {
        let name = OrganizerName.clean(name)
        guard !name.isEmpty, !OrganizerName.isTaken(name, among: others) else { throw ClipRepositoryError.invalidName }
        return name
    }

    public func tags() throws -> [ClipTag] { try readSync(Self.tags) }

    public func saveTag(_ tag: ClipTag) throws {
        try writeSync { db in
            let name = try Self.validName(tag.name, among: Self.tags(db).filter { $0.id != tag.id }.map(\.name))
            // Not REPLACE: it would delete the old row together with its relations.
            try db.execute(sql: """
                INSERT INTO tags (id, name, color, createdAt) VALUES (?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET name = excluded.name, color = excluded.color
                """, arguments: [tag.id.uuidString, name, tag.color.rawValue, Date()])
        }
    }

    public func deleteTag(_ id: UUID) throws {
        try writeSync { try $0.execute(sql: "DELETE FROM tags WHERE id = ?", arguments: [id.uuidString]) }
    }

    public func setTag(_ tagID: UUID, _ isOn: Bool, itemIDs: [UUID]) throws {
        try writeSync { db in
            try db.execute(sql: isOn
                ? "INSERT OR IGNORE INTO clipboard_item_tags (tagID, itemID) SELECT tags.id, clipboard_items.id FROM tags, clipboard_items WHERE tags.id = ? AND clipboard_items.id \(Self.isOneOf)"
                : "DELETE FROM clipboard_item_tags WHERE tagID = ? AND itemID \(Self.isOneOf)", arguments: [tagID.uuidString, Self.list(itemIDs)])
        }
    }

    public func collections() throws -> [ClipCollection] { try readSync(Self.collections) }

    public func saveCollection(_ collection: ClipCollection) throws {
        let (kind, language): (ClipKind?, String?) = switch collection.type {
        case nil: (nil, nil)
        case .kind(let kind): (kind, nil)
        case .language(let language): (.code, language?.rawValue ?? "")
        }
        try writeSync { db in
            let name = try Self.validName(collection.name, among: Self.collections(db).filter { $0.id != collection.id }.map(\.name))
            try db.execute(sql: """
                INSERT INTO collections (id, name, kind, language, sourceBundleID, sourceName, tagID, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET name = excluded.name, kind = excluded.kind, language = excluded.language,
                    sourceBundleID = excluded.sourceBundleID, sourceName = excluded.sourceName, tagID = excluded.tagID
                """, arguments: [
                    collection.id.uuidString, name, kind?.rawValue, language,
                    collection.source?.bundleID, collection.source?.name, collection.tagID?.uuidString, Date(),
                ])
        }
    }

    public func deleteCollection(_ id: UUID) throws {
        try writeSync { try $0.execute(sql: "DELETE FROM collections WHERE id = ?", arguments: [id.uuidString]) }
    }

    /// An app may have changed its name, so the latest one is taken.
    public func sources() throws -> [ClipSource] {
        try readSync { db in
            try Row.fetchAll(db, sql: """
                SELECT sourceBundleID, sourceName, MAX(lastCopiedAt) FROM clipboard_items
                WHERE sourceBundleID IS NOT NULL AND id \(Self.isNotOneOf) GROUP BY sourceBundleID
                """, arguments: [deletedIDs]).map { ClipSource(bundleID: $0["sourceBundleID"], name: $0["sourceName"] ?? $0["sourceBundleID"]) }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Text in images

    /// The newest image that has not been read by the current version of the recognizer.
    public func nextUnreadImage() throws -> UnreadImage? {
        while true {
            let row = try readSync { db in
                try Row.fetchOne(db, sql: """
                    SELECT attachments.id, hash FROM attachments
                    JOIN item_attachments ON attachmentID = attachments.id
                    JOIN clipboard_items ON clipboard_items.id = itemID
                    WHERE NOT EXISTS (
                        SELECT 1 FROM content_analysis AS done
                        WHERE done.attachmentID = attachments.id AND done.kind = 'text' AND done.version >= ?
                    )
                    ORDER BY lastCopiedAt DESC LIMIT 1
                    """, arguments: [TextRecognizer.version])
            }
            guard let row else { return nil }
            if let data = try? storage.read(row["hash"]) { return UnreadImage(attachmentID: row["id"], data: data) }
            // A lost original must not hold up the others.
            try saveImageText(nil, for: UnreadImage(attachmentID: row["id"], data: Data()))
        }
    }

    /// `nil` means that the image could not be read. A result for an already deleted image is dropped.
    public func saveImageText(_ text: String?, secretAreas: [ImageArea] = [], for image: UnreadImage) throws {
        let areas = secretAreas.isEmpty ? nil : String(decoding: try JSONEncoder().encode(secretAreas), as: UTF8.self)
        try writeSync { db in
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM attachments WHERE id = ?)", arguments: [image.attachmentID])! else { return }
            try db.execute(
                sql: "INSERT OR REPLACE INTO content_analysis (attachmentID, kind, version, text, secretAreas) VALUES (?, 'text', ?, ?, ?)",
                arguments: [image.attachmentID, TextRecognizer.version, text, areas]
            )
            try Self.updateImageSearch("id IN (SELECT itemID FROM item_attachments WHERE attachmentID = ?)", [image.attachmentID], text, db)
        }
    }

    /// Forgets all recognized text, so it can no longer be found. The images stay, and so do the places of passwords in them:
    /// turning the search off must not show a password that was hidden.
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
            try Row.fetchAll(db, sql: """
                SELECT rowID, text FROM \(table) WHERE rowID > ? AND version >= ? AND version < ? AND text IS NOT NULL AND secretAreas IS NULL
                    \(table == "file_texts" ? "AND " + Self.isImageFile : "") ORDER BY rowID LIMIT 20
                """, arguments: [last, TextRecognizer.textVersion, TextRecognizer.version]).map { ($0["rowID"], $0["text"]) }
        }
    }

    private func keep(_ rows: [Int64], in table: String) throws {
        guard !rows.isEmpty else { return }
        try writeSync { try $0.execute(sql: "UPDATE \(table) SET version = ? WHERE rowID IN (\(rows.map(String.init).joined(separator: ",")))", arguments: [TextRecognizer.version]) }
    }

    private static func updateImageSearch(_ condition: String, _ arguments: StatementArguments, _ text: String?, _ db: Database) throws {
        for row in try Row.fetchAll(db, sql: "SELECT rowID, id, sourceName, isConcealed FROM clipboard_items WHERE \(condition)", arguments: arguments) {
            let search = searchForm([text, row["sourceName"]].compactMap(\.self).joined(separator: "\n"))
            try db.execute(sql: "UPDATE clipboard_items SET searchText = ? WHERE rowID = ?", arguments: [search, row["rowID"] as Int64])
            guard let id = UUID(uuidString: row["id"]), let info = try? imageInfo(id, db) else { continue }
            let title = RowTitle.make(info, type: ClipType(.image), imageText: text, isConcealed: row["isConcealed"])
            try setTitle(title, "rowID = ?", [row["rowID"] as Int64], db)
        }
    }

    // MARK: Text in files

    /// The file of the newest item that has not been read by the current version of the reader. Pictures are read by `nextUnreadImageFile`.
    nonisolated public func nextUnreadFile() async throws -> UnreadFile? { try await nextUnreadFile(isImage: false, version: FileTextReader.version) }

    /// The same for the pictures among the files. Their text is recognized.
    nonisolated public func nextUnreadImageFile() async throws -> UnreadFile? { try await nextUnreadFile(isImage: true, version: TextRecognizer.version) }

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
            let row = try Row.fetchOne(db, sql: """
                SELECT itemID, position FROM item_files JOIN clipboard_items ON clipboard_items.id = itemID
                WHERE isImage = ? AND NOT EXISTS (
                    SELECT 1 FROM file_texts AS done
                    WHERE done.itemID = item_files.itemID AND done.position = item_files.position AND done.version >= ?
                )
                ORDER BY lastCopiedAt DESC, position LIMIT 1
                """, arguments: [isImage, version])
            guard let row, let id = UUID(uuidString: row["itemID"]) else { return nil }
            let position: Int = row["position"]
            return try Self.file(id, position, db).map { (id.uuidString, position, $0) }
        }
    }

    /// `nil` means that the file has no text or could not be read. A result for an already deleted item is dropped.
    public func saveFileText(_ text: String?, for file: UnreadFile) throws { try saveFile(text, areas: [], for: file, version: FileTextReader.version) }

    /// Without a text the file is tried again later, see `checkFiles`.
    public func saveImageFileText(_ text: String?, secretAreas: [ImageArea], for file: UnreadFile) throws {
        try saveFile(text, areas: secretAreas, for: file, version: TextRecognizer.version)
    }

    private func saveFile(_ text: String?, areas: [ImageArea], for file: UnreadFile, version: Int) throws {
        let json = areas.isEmpty ? nil : String(decoding: try JSONEncoder().encode(areas), as: UTF8.self)
        try writeSync { db in
            let exists = try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM item_files WHERE itemID = ? AND position = ?)", arguments: [file.itemID, file.position])!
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
            try Row.fetchAll(db, sql: """
                SELECT position, fileDate, path, name, bookmark FROM item_files JOIN file_texts USING (itemID, position) WHERE itemID = ? AND isImage AND version > 0
                """, arguments: [id.uuidString]).map { ($0["position"], $0["fileDate"], CopiedFile($0)) }
        }
    }

    private func readAgain(_ files: [ReadFile], of id: UUID) throws -> Bool {
        try writeSync { db in
            var hasChanges = false
            for file in files {
                // A file that was read meanwhile has another date.
                try db.execute(sql: "UPDATE file_texts SET version = 0 WHERE itemID = ? AND position = ? AND fileDate IS ?", arguments: [id.uuidString, file.position, file.date])
                hasChanges = hasChanges || db.changesCount > 0
            }
            return hasChanges
        }
    }

    private static let isImageFile = "EXISTS (SELECT 1 FROM item_files WHERE item_files.itemID = file_texts.itemID AND item_files.position = file_texts.position AND isImage)"

    private static func updateFileSearch(_ condition: String, _ arguments: StatementArguments, _ db: Database) throws {
        for row in try Row.fetchAll(db, sql: "SELECT rowID, id, sourceName FROM clipboard_items WHERE \(condition)", arguments: arguments) {
            let id: String = row["id"]
            let names = try String.fetchAll(db, sql: "SELECT name FROM item_files WHERE itemID = ? ORDER BY position", arguments: [id])
            let text = fileSearch(names, try String.fetchOne(db, sql: fileTextQuery + " = ?", arguments: [id])), source: String? = row["sourceName"]
            let search = searchForm([text, source].compactMap(\.self).joined(separator: "\n"))
            try db.execute(sql: "UPDATE clipboard_items SET searchText = ? WHERE rowID = ?", arguments: [search, row["rowID"] as Int64])
        }
    }

    // MARK: Helpers

    /// Synchronous access keeps every operation of the actor whole: nothing else runs in between.
    private func readSync<T>(_ body: (Database) throws -> T) throws -> T { try writer.read(body) }
    private func writeSync<T>(_ body: (Database) throws -> T) throws -> T { try writer.write(body) }

    private func isReferenced(_ hash: String) throws -> Bool {
        try readSync { try Bool.fetchOne($0, sql: "SELECT EXISTS (SELECT 1 FROM attachments WHERE hash = ?)", arguments: [hash])! }
    }

    private static func searchForm(_ text: String) -> String { SearchWords.form(text) }

    /// The rest of the query is the item to look for.
    private static let imageTextQuery = imageQuery("text")

    private static func imageQuery(_ column: String) -> String {
        "SELECT \(column) FROM content_analysis JOIN item_attachments USING (attachmentID) WHERE content_analysis.kind = 'text' AND itemID"
    }

    /// The texts of all files of the item. The item to look for follows.
    private static let fileTextQuery = "SELECT group_concat(text, char(10) ORDER BY position) FROM file_texts WHERE itemID"

    /// The first picture among the files of the item in `clipboard_items`
    private static let filePictures = "(SELECT secretAreas FROM item_files LEFT JOIN file_texts USING (itemID, position) WHERE itemID = clipboard_items.id AND isImage ORDER BY position LIMIT 1)"

    private static func hiddenAreas(_ json: String?, _ row: Row, hasPicture: Bool = false) -> [ImageArea] {
        guard hasPicture || type(row).kind == .image else { return [] }
        return row["isConcealed"] ? [.whole] : areas(json)
    }

    /// - Parameter foundText: the text in the image or in the files.
    private static func searchText(_ content: ClipContent, foundText: String? = nil, source: String?) -> String {
        let text: String? = switch content {
        case .text(let text): text
        case .image: foundText
        case .files(let urls): fileSearch(urls.map(\.lastPathComponent), foundText)
        }
        return searchForm([text, source].compactMap(\.self).joined(separator: "\n"))
    }

    /// The names take one line, the text of the files begins on the next one.
    private static func fileSearch(_ names: [String], _ text: String?) -> String {
        [names.joined(separator: " / ").replacingOccurrences(of: "\n", with: " "), text].compactMap(\.self).joined(separator: "\n")
    }

    private static func type(_ row: Row) -> ClipType {
        let kind = ClipKind(rawValue: row["kind"]) ?? .text
        return kind == .code ? .code((row["language"] as String?).flatMap(ClipLanguage.init)) : ClipType(kind)
    }

    private static func summary(_ row: Row, words: [String], tags: [ClipTag]) -> ClipSummary {
        let type = type(row), files = FileSet(files: row["files"], images: row["fileImages"]), hasPicture = row["fileImages"] as Int > 0
        var match: TextMatch?
        if let text: String = row["foundText"], let search: String = row["searchText"] {
            let snippet: String? = row["snippet"], source: String? = row["sourceName"]
            let names = type.kind == .file ? searchForm([snippet, source].compactMap(\.self).joined(separator: "\n")) : ""
            // A file found by its name needs no explanation.
            if !words.allSatisfy(names.contains) {
                match = .find(words, in: search, skipping: type.kind == .file ? 1 : 0, original: text, isConcealed: row["isConcealed"], isRecognized: type.kind == .image || hasPicture)
            }
        }
        return ClipSummary(
            id: UUID(uuidString: row["id"])!, title: title(row, type), type: type,
            sourceBundleID: row["sourceBundleID"], sourceName: row["sourceName"], lastCopiedAt: row["shownAt"], pinnedAt: row["pinnedAt"],
            tags: self.tags(of: row, among: tags), match: match,
            fileSet: files, hiddenAreas: hiddenAreas(row["secretAreas"], row, hasPicture: hasPicture), hasFileSecrets: row["hasFileSecrets"],
            hasFormats: row["hasFormats"], sortKey: row["sortKey"]
        )
    }

    private static func title(_ row: Row, _ type: ClipType) -> RowTitle {
        let text: String = row["snippet"]
        guard row["titleVersion"] as Int > 0 else {
            // Not made again yet, so only the title itself can be checked.
            let secrets = [.image, .file].contains(type.kind) ? [] : SecretFinder.ranges(in: text, isConcealed: row["isConcealed"])
            return RowTitle(text: text, secrets: secrets, hasSecrets: !secrets.isEmpty)
        }
        let places = (row["titleSecrets"] as String?)?.split(separator: " ").compactMap { Int($0) } ?? []
        let secrets = stride(from: 0, to: places.count - 1, by: 2).map { NSRange(location: places[$0], length: places[$0 + 1]) }
        return RowTitle(text: text, secrets: secrets, hasSecrets: row["hasSecrets"])
    }

    /// Every change of the content, the type or the recognized text comes with a new title.
    private static func setTitle(_ title: RowTitle, _ condition: String, _ arguments: StatementArguments, _ db: Database) throws {
        let places = title.secrets.isEmpty ? nil : title.secrets.map { "\($0.location) \($0.length)" }.joined(separator: " ")
        try db.execute(
            sql: "UPDATE clipboard_items SET snippet = ?, titleSecrets = ?, hasSecrets = ?, titleVersion = \(RowTitle.version) WHERE \(condition)",
            arguments: [title.text, places, title.hasSecrets] + arguments
        )
    }

    private static func imageInfo(_ id: UUID, _ db: Database) throws -> ClipContent {
        let row = try Row.fetchOne(db, sql: """
            SELECT width, height, byteCount FROM attachments JOIN item_attachments ON attachmentID = attachments.id
            WHERE itemID = ? ORDER BY position
            """, arguments: [id.uuidString])
        guard let row else { throw ClipRepositoryError.imageUnavailable }
        return .image(ImageInfo(width: row["width"], height: row["height"], byteCount: row["byteCount"]))
    }

    private static func files(_ id: UUID, _ db: Database) throws -> [CopiedFile] {
        try Row.fetchAll(db, sql: "SELECT path, name, bookmark FROM item_files WHERE itemID = ? ORDER BY position", arguments: [id.uuidString]).map { CopiedFile($0) }
    }

    private static func file(_ id: UUID, _ position: Int, _ db: Database) throws -> CopiedFile? {
        try Row.fetchOne(db, sql: "SELECT path, name, bookmark FROM item_files WHERE itemID = ? AND position = ?", arguments: [id.uuidString, position]).map { CopiedFile($0) }
    }
}
