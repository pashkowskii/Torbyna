import CoreGraphics
import Foundation
import GRDB

extension DatabaseClipRepository {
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
        let (items, itemArguments) = Self.items(copiedIn: query.dates)
        let copiedAt = query.dates == nil ? "lastCopiedAt" : "datedAt"
        let arguments = itemArguments + filterArguments
        let words = query.text.isEmpty ? [] : SearchWords.words(Self.searchForm(query.text))
        // Read only while searching: the text may be long.
        let foundText =
            words.isEmpty
            ? "NULL"
            : """
            CASE kind WHEN 'image' THEN (\(Self.imageTextQuery) = clipboard_items.id) WHEN 'file' THEN (\(Self.fileTextQuery) = clipboard_items.id) END
            """
        let searchText = words.isEmpty ? "NULL" : "CASE WHEN kind IN ('image', 'file') THEN searchText END"
        let secretAreas =
            "CASE kind WHEN 'image' THEN (\(Self.imageQuery("secretAreas")) = clipboard_items.id) WHEN 'file' THEN (SELECT secretAreas FROM \(Self.filePictures)) END"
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
                return try Row.fetchAll(
                    db,
                    sql: """
                        SELECT id, snippet, titleVersion, titleSecrets, hasSecrets, \(Self.hasFormats) AS hasFormats, kind, language, isConcealed, sourceBundleID, sourceName, \(copiedAt) AS shownAt, pinnedAt, \(key) AS sortKey, \(foundText) AS foundText, \(searchText) AS searchText, \(secretAreas) AS secretAreas, \(files), \(Self.tagIDs) AS tagIDs FROM \(items)
                        WHERE \(group)\(filter)\(start) ORDER BY \(key) DESC, id LIMIT ?
                        """,
                    arguments: arguments + [limit]
                ).map { Self.summary($0, words: words, tags: tags) }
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
            let isEmpty =
                try total == 0
                && !Bool.fetchOne(
                    db,
                    sql: "SELECT EXISTS (SELECT 1 FROM clipboard_items WHERE id \(Self.isNotOneOf))",
                    arguments: [deleted]
                )!
            return ClipList(items: rows, total: total, historyIsEmpty: isEmpty)
        }
    }

    /// The items copied in this time, each one once with its latest copy in `datedAt`.
    private static func items(copiedIn dates: Range<Date>?) -> (sql: String, arguments: StatementArguments) {
        guard let dates else { return ("clipboard_items", []) }
        return (
            """
            clipboard_items JOIN (
                SELECT itemID AS datedID, MAX(copiedAt) AS datedAt FROM clipboard_copies WHERE copiedAt >= ? AND copiedAt < ? GROUP BY itemID
            ) ON datedID = clipboard_items.id
            """, [dates.lowerBound, dates.upperBound]
        )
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
                "SELECT 'tag', tagID, COUNT(*) FROM clipboard_item_tags JOIN found ON found.id = itemID GROUP BY tagID"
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
            for row in try Row.fetchAll(
                db,
                sql: """
                    WITH found AS MATERIALIZED (SELECT id, kind, language, sourceBundleID, pinnedAt FROM \(items) WHERE TRUE\(found))
                    \(parts.joined(separator: " UNION ALL "))
                    """,
                arguments: arguments
            ) {
                let name: String = row["name"]
                let number: Int = row["number"]
                guard number > 0 else { continue }
                switch row["part"] as String {
                case "kind":
                    counts.all += number
                    ClipKind(rawValue: name).map { counts.kinds[$0] = number }
                case "language":
                    // A language that this version does not know has no filter either.
                    if name.isEmpty {
                        counts.languages[nil] = number
                    } else if let language = ClipLanguage(rawValue: name) {
                        counts.languages[language] = number
                    }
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
            let rows = try Row.fetchCursor(
                db,
                sql: """
                    SELECT itemID, copiedAt FROM clipboard_copies JOIN clipboard_items ON clipboard_items.id = itemID
                    WHERE copiedAt >= ? AND copiedAt < ? AND \(group)\(filter)
                    """,
                arguments: [dates.lowerBound, dates.upperBound] + arguments
            )
            while let row = try rows.next() { days[calendar.startOfDay(for: row["copiedAt"]), default: []].insert(row["itemID"]) }
            return days.mapValues(\.count)
        }
    }

    public func firstCopyDate() throws -> Date? {
        try readSync {
            try Date.fetchOne(
                $0,
                sql: "SELECT MIN(copiedAt) FROM clipboard_copies WHERE itemID \(Self.isNotOneOf)",
                arguments: [deletedIDs]
            )
        }
    }

    nonisolated public func item(_ id: UUID) async throws -> ClipItem {
        var (item, files) = try await savedItem(id)
        if !files.isEmpty { item.content = .files(await onDisk { [files] in files.map(\.url) }) }
        return item
    }

    /// The copied files come apart: looking for them may take long.
    private func savedItem(_ id: UUID) throws -> (item: ClipItem, files: [CopiedFile]) {
        try readSync { db in
            guard
                let row = try Row.fetchOne(
                    db,
                    sql: "SELECT *, \(Self.tagIDs) AS tagIDs, \(Self.hasFormats) AS hasFormats FROM clipboard_items WHERE id = ?",
                    arguments: [id.uuidString]
                )
            else {
                throw ClipRepositoryError.itemNotFound
            }
            let type = Self.type(row)
            let files = type.kind == .file ? try Self.files(id, db) : []
            let content: ClipContent =
                switch type.kind {
                case .image: try Self.imageInfo(id, db)
                case .file: .files([])
                default: .text(row["content"] ?? "")
                }
            let isConcealed: Bool = row["isConcealed"]
            var pictures: [Int: [ImageArea]] = [:]
            var imageText = try String.fetchOne(db, sql: Self.imageTextQuery + " = ?", arguments: [id.uuidString])
            if type.kind == .file {
                for file in try Row.fetchAll(
                    db,
                    sql:
                        "SELECT position, secretAreas FROM item_files LEFT JOIN file_texts USING (itemID, position) WHERE itemID = ? AND isImage",
                    arguments: [id.uuidString]
                ) {
                    pictures[file["position"]] = isConcealed ? [.whole] : Self.areas(file["secretAreas"])
                }
                if files.count == 1, !pictures.isEmpty {
                    imageText = try String.fetchOne(db, sql: Self.fileTextQuery + " = ?", arguments: [id.uuidString])
                }
            }
            return (
                ClipItem(
                    id: id,
                    content: content,
                    type: type,
                    isManual: row["isManual"],
                    sourceBundleID: row["sourceBundleID"],
                    sourceName: row["sourceName"],
                    lastCopiedAt: row["lastCopiedAt"],
                    pinnedAt: row["pinnedAt"],
                    imageText: imageText.flatMap { $0.isEmpty ? nil : $0 },
                    tags: Self.tags(of: row, among: try Self.tags(db)),
                    isConcealed: isConcealed,
                    hiddenAreas: Self.hiddenAreas(
                        try String.fetchOne(db, sql: Self.imageQuery("secretAreas") + " = ?", arguments: [id.uuidString]),
                        row
                    ),
                    filePictures: pictures,
                    hasFormats: row["hasFormats"]
                ), files
            )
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
        let position = try await writer.read {
            try Int.fetchOne(
                $0,
                sql: "SELECT position FROM item_files WHERE itemID = ? AND isImage ORDER BY position",
                arguments: [id.uuidString]
            )
        }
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
        let image =
            Task.isCancelled
            ? nil
            : await Task.detached(priority: .userInitiated) { file.flatMap { ImageFile.image($0.url, maxPixelSize: maxPixelSize) } }.value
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
            try String.fetchOne(
                db,
                sql: """
                    SELECT hash FROM attachments JOIN item_attachments ON attachmentID = attachments.id
                    WHERE itemID = ? ORDER BY position
                    """,
                arguments: [id.uuidString]
            )
        }
        guard let hash else { throw ClipRepositoryError.itemNotFound }
        return hash
    }

    // MARK: Rows

    static func searchForm(_ text: String) -> String { SearchWords.form(text) }

    /// The rest of the query is the item to look for.
    static let imageTextQuery = imageQuery("text")

    private static func imageQuery(_ column: String) -> String {
        "SELECT \(column) FROM content_analysis JOIN item_attachments USING (attachmentID) WHERE content_analysis.kind = 'text' AND itemID"
    }

    /// The texts of all files of the item. The item to look for follows.
    static let fileTextQuery = "SELECT group_concat(text, char(10) ORDER BY position) FROM file_texts WHERE itemID"

    /// The first picture among the files of the item in `clipboard_items`
    private static let filePictures =
        "(SELECT secretAreas FROM item_files LEFT JOIN file_texts USING (itemID, position) WHERE itemID = clipboard_items.id AND isImage ORDER BY position LIMIT 1)"

    private static func hiddenAreas(_ json: String?, _ row: Row, hasPicture: Bool = false) -> [ImageArea] {
        guard hasPicture || type(row).kind == .image else { return [] }
        return row["isConcealed"] ? [.whole] : areas(json)
    }

    /// - Parameter foundText: the text in the image or in the files.
    static func searchText(_ content: ClipContent, foundText: String? = nil, source: String?) -> String {
        let text: String? =
            switch content {
            case .text(let text): text
            case .image: foundText
            case .files(let urls): fileSearch(urls.map(\.lastPathComponent), foundText)
            }
        return searchForm([text, source].compactMap(\.self).joined(separator: "\n"))
    }

    /// The names take one line, the text of the files begins on the next one.
    static func fileSearch(_ names: [String], _ text: String?) -> String {
        [names.joined(separator: " / ").replacingOccurrences(of: "\n", with: " "), text].compactMap(\.self).joined(separator: "\n")
    }

    static func type(_ row: Row) -> ClipType {
        let kind = ClipKind(rawValue: row["kind"]) ?? .text
        return kind == .code ? .code((row["language"] as String?).flatMap(ClipLanguage.init)) : ClipType(kind)
    }

    private static func summary(_ row: Row, words: [String], tags: [ClipTag]) -> ClipSummary {
        let type = type(row)
        let files = FileSet(files: row["files"], images: row["fileImages"])
        let hasPicture = row["fileImages"] as Int > 0
        var match: TextMatch?
        if let text: String = row["foundText"], let search: String = row["searchText"] {
            let snippet: String? = row["snippet"]
            let source: String? = row["sourceName"]
            let names = type.kind == .file ? searchForm([snippet, source].compactMap(\.self).joined(separator: "\n")) : ""
            // A file found by its name needs no explanation.
            if !words.allSatisfy(names.contains) {
                match = .find(
                    words,
                    in: search,
                    skipping: type.kind == .file ? 1 : 0,
                    original: text,
                    isConcealed: row["isConcealed"],
                    isRecognized: type.kind == .image || hasPicture
                )
            }
        }
        return ClipSummary(
            id: UUID(uuidString: row["id"])!,
            title: title(row, type),
            type: type,
            sourceBundleID: row["sourceBundleID"],
            sourceName: row["sourceName"],
            lastCopiedAt: row["shownAt"],
            pinnedAt: row["pinnedAt"],
            tags: self.tags(of: row, among: tags),
            match: match,
            fileSet: files,
            hiddenAreas: hiddenAreas(row["secretAreas"], row, hasPicture: hasPicture),
            hasFileSecrets: row["hasFileSecrets"],
            hasFormats: row["hasFormats"],
            sortKey: row["sortKey"]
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
    static func setTitle(_ title: RowTitle, _ condition: String, _ arguments: StatementArguments, _ db: Database) throws {
        let places = title.secrets.isEmpty ? nil : title.secrets.map { "\($0.location) \($0.length)" }.joined(separator: " ")
        try db.execute(
            sql:
                "UPDATE clipboard_items SET snippet = ?, titleSecrets = ?, hasSecrets = ?, titleVersion = \(RowTitle.version) WHERE \(condition)",
            arguments: [title.text, places, title.hasSecrets] + arguments
        )
    }

    static func imageInfo(_ id: UUID, _ db: Database) throws -> ClipContent {
        let row = try Row.fetchOne(
            db,
            sql: """
                SELECT width, height, byteCount FROM attachments JOIN item_attachments ON attachmentID = attachments.id
                WHERE itemID = ? ORDER BY position
                """,
            arguments: [id.uuidString]
        )
        guard let row else { throw ClipRepositoryError.imageUnavailable }
        return .image(ImageInfo(width: row["width"], height: row["height"], byteCount: row["byteCount"]))
    }

    private static func files(_ id: UUID, _ db: Database) throws -> [CopiedFile] {
        try Row.fetchAll(
            db,
            sql: "SELECT path, name, bookmark FROM item_files WHERE itemID = ? ORDER BY position",
            arguments: [id.uuidString]
        ).map { CopiedFile($0) }
    }

    static func file(_ id: UUID, _ position: Int, _ db: Database) throws -> CopiedFile? {
        try Row.fetchOne(
            db,
            sql: "SELECT path, name, bookmark FROM item_files WHERE itemID = ? AND position = ?",
            arguments: [id.uuidString, position]
        ).map { CopiedFile($0) }
    }

    static func json(_ areas: [ImageArea]) throws -> String? {
        areas.isEmpty ? nil : String(decoding: try JSONEncoder().encode(areas), as: UTF8.self)
    }

    static func areas(_ json: String?) -> [ImageArea] {
        json.flatMap { try? JSONDecoder().decode([ImageArea].self, from: Data($0.utf8)) } ?? []
    }
}
