import Foundation
import GRDB

extension DatabaseClipRepository {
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
            try Row.fetchAll(
                db,
                sql: """
                    SELECT rowID, content, contentHash, kind, language FROM clipboard_items
                    WHERE rowID > ? AND isManual = 0 AND content IS NOT NULL ORDER BY rowID LIMIT 20
                    """,
                arguments: [last]
            )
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
            if let language = old.language.flatMap(ClipLanguage.init), language.family == type.language?.family,
                ![.yaml, .html].contains(language)
            {
                return nil
            }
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
        var last = Int64.max
        var hasChanges = false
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
            try Row.fetchAll(
                db,
                sql: """
                    SELECT rowID, content, snippet, kind, language, isConcealed, (\(Self.imageTextQuery) = clipboard_items.id) AS foundText,
                        (SELECT width FROM attachments JOIN item_attachments ON attachmentID = attachments.id WHERE itemID = clipboard_items.id) AS width,
                        (SELECT height FROM attachments JOIN item_attachments ON attachmentID = attachments.id WHERE itemID = clipboard_items.id) AS height
                    FROM clipboard_items WHERE titleVersion < ? AND rowID < ? ORDER BY rowID DESC LIMIT 20
                    """,
                arguments: [RowTitle.version, last]
            ).map {
                Untitled(
                    rowID: $0["rowID"],
                    type: Self.type($0),
                    isConcealed: $0["isConcealed"],
                    content: $0["content"],
                    names: $0["snippet"],
                    foundText: $0["foundText"],
                    width: $0["width"],
                    height: $0["height"]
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
            Set(
                try String.fetchAll(
                    db,
                    sql: "SELECT DISTINCT language FROM clipboard_items WHERE language IS NOT NULL AND id \(Self.isNotOneOf)",
                    arguments: [deletedIDs]
                ).compactMap(ClipLanguage.init)
            )
        }
    }
}
