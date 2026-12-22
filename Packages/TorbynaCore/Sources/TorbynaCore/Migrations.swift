import GRDB

/// Released migrations never change. New structure means a new migration.
enum Migrations {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("1-history") { db in
            try db.execute(sql: """
                CREATE TABLE clipboard_items (
                    rowID INTEGER PRIMARY KEY,
                    id TEXT NOT NULL UNIQUE,
                    content TEXT,
                    snippet TEXT NOT NULL,
                    searchText TEXT NOT NULL,
                    contentHash TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    language TEXT,
                    isManual INTEGER NOT NULL DEFAULT 0,
                    sourceBundleID TEXT,
                    sourceName TEXT,
                    createdAt TEXT NOT NULL,
                    lastCopiedAt TEXT NOT NULL,
                    updatedAt TEXT NOT NULL,
                    pinnedAt TEXT,
                    usageCount INTEGER NOT NULL DEFAULT 0,
                    lastUsedAt TEXT
                );
                CREATE INDEX clipboard_items_hash ON clipboard_items(contentHash);
                CREATE INDEX clipboard_items_copied ON clipboard_items(lastCopiedAt, id);
                CREATE INDEX clipboard_items_pinned ON clipboard_items(pinnedAt, id);
                """)
        }
        migrator.registerMigration("2-attachments") { db in
            try db.execute(sql: """
                CREATE TABLE attachments (
                    id TEXT PRIMARY KEY NOT NULL,
                    hash TEXT NOT NULL UNIQUE,
                    relativePath TEXT NOT NULL,
                    contentType TEXT NOT NULL,
                    byteCount INTEGER NOT NULL,
                    width INTEGER NOT NULL,
                    height INTEGER NOT NULL,
                    createdAt TEXT NOT NULL
                );
                CREATE TABLE item_attachments (
                    itemID TEXT NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
                    attachmentID TEXT NOT NULL REFERENCES attachments(id),
                    position INTEGER NOT NULL,
                    PRIMARY KEY (itemID, position)
                );
                CREATE INDEX item_attachments_attachment ON item_attachments(attachmentID);
                CREATE TABLE item_files (
                    itemID TEXT NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
                    position INTEGER NOT NULL,
                    path TEXT NOT NULL,
                    name TEXT NOT NULL,
                    bookmark BLOB,
                    PRIMARY KEY (itemID, position)
                );
                """)
        }
        return migrator
    }
}
