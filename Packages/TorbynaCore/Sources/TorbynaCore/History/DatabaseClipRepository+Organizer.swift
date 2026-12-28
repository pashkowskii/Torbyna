import Foundation
import GRDB

extension DatabaseClipRepository {
    static let tagIDs = "(SELECT group_concat(tagID) FROM clipboard_item_tags WHERE itemID = clipboard_items.id)"

    static func tags(of row: Row, among all: [ClipTag]) -> [ClipTag] {
        guard let ids: String = row["tagIDs"] else { return [] }
        let set = Set(ids.split(separator: ",").map(String.init))
        return all.filter { set.contains($0.id.uuidString) }
    }

    static func tags(_ db: Database) throws -> [ClipTag] {
        try Row.fetchAll(db, sql: "SELECT id, name, color FROM tags").map {
            ClipTag(id: UUID(uuidString: $0["id"])!, name: $0["name"], color: TagColor(rawValue: $0["color"]) ?? .gray)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func collections(_ db: Database) throws -> [ClipCollection] {
        try Row.fetchAll(db, sql: "SELECT * FROM collections").map { row in
            let language: String? = row["language"]
            let kind = (row["kind"] as String?).flatMap(ClipKind.init)
            let bundleID: String? = row["sourceBundleID"]
            return ClipCollection(
                id: UUID(uuidString: row["id"])!,
                name: row["name"],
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
            try db.execute(
                sql: """
                    INSERT INTO tags (id, name, color, createdAt) VALUES (?, ?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET name = excluded.name, color = excluded.color
                    """,
                arguments: [tag.id.uuidString, name, tag.color.rawValue, Date()]
            )
        }
    }

    public func deleteTag(_ id: UUID) throws {
        try writeSync { try $0.execute(sql: "DELETE FROM tags WHERE id = ?", arguments: [id.uuidString]) }
    }

    public func setTag(_ tagID: UUID, _ isOn: Bool, itemIDs: [UUID]) throws {
        try writeSync { db in
            try db.execute(
                sql: isOn
                    ? "INSERT OR IGNORE INTO clipboard_item_tags (tagID, itemID) SELECT tags.id, clipboard_items.id FROM tags, clipboard_items WHERE tags.id = ? AND clipboard_items.id \(Self.isOneOf)"
                    : "DELETE FROM clipboard_item_tags WHERE tagID = ? AND itemID \(Self.isOneOf)",
                arguments: [tagID.uuidString, Self.list(itemIDs)]
            )
        }
    }

    public func collections() throws -> [ClipCollection] { try readSync(Self.collections) }

    public func saveCollection(_ collection: ClipCollection) throws {
        let (kind, language): (ClipKind?, String?) =
            switch collection.type {
            case nil: (nil, nil)
            case .kind(let kind): (kind, nil)
            case .language(let language): (.code, language?.rawValue ?? "")
            }
        try writeSync { db in
            let name = try Self.validName(collection.name, among: Self.collections(db).filter { $0.id != collection.id }.map(\.name))
            try db.execute(
                sql: """
                    INSERT INTO collections (id, name, kind, language, sourceBundleID, sourceName, tagID, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET name = excluded.name, kind = excluded.kind, language = excluded.language,
                        sourceBundleID = excluded.sourceBundleID, sourceName = excluded.sourceName, tagID = excluded.tagID
                    """,
                arguments: [
                    collection.id.uuidString, name, kind?.rawValue, language,
                    collection.source?.bundleID, collection.source?.name, collection.tagID?.uuidString, Date()
                ]
            )
        }
    }

    public func deleteCollection(_ id: UUID) throws {
        try writeSync { try $0.execute(sql: "DELETE FROM collections WHERE id = ?", arguments: [id.uuidString]) }
    }

    /// An app may have changed its name, so the latest one is taken.
    public func sources() throws -> [ClipSource] {
        try readSync { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT sourceBundleID, sourceName, MAX(lastCopiedAt) FROM clipboard_items
                    WHERE sourceBundleID IS NOT NULL AND id \(Self.isNotOneOf) GROUP BY sourceBundleID
                    """,
                arguments: [deletedIDs]
            ).map { ClipSource(bundleID: $0["sourceBundleID"], name: $0["sourceName"] ?? $0["sourceBundleID"]) }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
