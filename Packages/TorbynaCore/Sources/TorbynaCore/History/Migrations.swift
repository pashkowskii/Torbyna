import GRDB

/// Released migrations never change. New structure means a new migration.
enum Migrations {
    /// Fills the index from the main table.
    static func rebuildSearchIndex(_ db: Database) throws {
        try db.execute(sql: "INSERT INTO clipboard_search(clipboard_search) VALUES ('rebuild')")
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("1-history") { db in
            try db.execute(
                sql: """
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
                    """
            )
        }
        migrator.registerMigration("2-attachments") { db in
            try db.execute(
                sql: """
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
                    """
            )
        }
        migrator.registerMigration("3-search") { db in
            // Without FTS5 the search stays correct, only slower.
            guard try Bool.fetchOne(db, sql: "SELECT sqlite_compileoption_used('ENABLE_FTS5')") == true else { return }
            // The text is already lowercase, see `searchText`.
            try db.execute(
                sql: """
                    CREATE VIRTUAL TABLE clipboard_search USING fts5(
                        searchText, content='clipboard_items', content_rowid='rowID', tokenize='trigram case_sensitive 1'
                    );
                    CREATE TRIGGER clipboard_search_insert AFTER INSERT ON clipboard_items BEGIN
                        INSERT INTO clipboard_search(rowid, searchText) VALUES (new.rowID, new.searchText);
                    END;
                    CREATE TRIGGER clipboard_search_delete AFTER DELETE ON clipboard_items BEGIN
                        INSERT INTO clipboard_search(clipboard_search, rowid, searchText) VALUES ('delete', old.rowID, old.searchText);
                    END;
                    CREATE TRIGGER clipboard_search_update AFTER UPDATE OF searchText ON clipboard_items
                    WHEN old.searchText IS NOT new.searchText BEGIN
                        INSERT INTO clipboard_search(clipboard_search, rowid, searchText) VALUES ('delete', old.rowID, old.searchText);
                        INSERT INTO clipboard_search(rowid, searchText) VALUES (new.rowID, new.searchText);
                    END;
                    """
            )
            try rebuildSearchIndex(db)
        }
        migrator.registerMigration("4-analysis") { db in
            // Derived data: it can be made again from the originals. `text` is NULL if the analysis failed.
            try db.execute(
                sql: """
                    CREATE TABLE content_analysis (
                        attachmentID TEXT NOT NULL REFERENCES attachments(id) ON DELETE CASCADE,
                        kind TEXT NOT NULL,
                        version INTEGER NOT NULL,
                        text TEXT,
                        PRIMARY KEY (attachmentID, kind)
                    );
                    """
            )
        }
        migrator.registerMigration("5-organizer") { db in
            // In a collection NULL means any value. An empty language means code without a detected one.
            try db.execute(
                sql: """
                    CREATE TABLE tags (
                        id TEXT PRIMARY KEY NOT NULL,
                        name TEXT NOT NULL,
                        color TEXT NOT NULL,
                        createdAt TEXT NOT NULL
                    );
                    CREATE TABLE clipboard_item_tags (
                        itemID TEXT NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
                        tagID TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
                        PRIMARY KEY (itemID, tagID)
                    );
                    CREATE INDEX clipboard_item_tags_tag ON clipboard_item_tags(tagID);
                    CREATE TABLE collections (
                        id TEXT PRIMARY KEY NOT NULL,
                        name TEXT NOT NULL,
                        kind TEXT,
                        language TEXT,
                        sourceBundleID TEXT,
                        sourceName TEXT,
                        tagID TEXT REFERENCES tags(id) ON DELETE CASCADE,
                        createdAt TEXT NOT NULL
                    );
                    CREATE INDEX collections_tag ON collections(tagID);
                    """
            )
        }
        migrator.registerMigration("6-copies") { db in
            // Every copy of an item, to find it by any day it was copied on.
            // Of the earlier copies only the first and the last are known.
            try db.execute(
                sql: """
                    CREATE TABLE clipboard_copies (
                        itemID TEXT NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
                        copiedAt TEXT NOT NULL,
                        PRIMARY KEY (itemID, copiedAt)
                    );
                    CREATE INDEX clipboard_copies_date ON clipboard_copies(copiedAt);
                    INSERT INTO clipboard_copies (itemID, copiedAt)
                        SELECT id, createdAt FROM clipboard_items UNION SELECT id, lastCopiedAt FROM clipboard_items;
                    """
            )
        }
        migrator.registerMigration("7-concealed") { db in
            // Earlier copies have no such mark, it was not read.
            try db.execute(sql: "ALTER TABLE clipboard_items ADD COLUMN isConcealed BOOLEAN NOT NULL DEFAULT 0")
        }
        migrator.registerMigration("8-image-secrets") { db in
            // The parts of an image to blur, as JSON. NULL if there are none.
            try db.execute(sql: "ALTER TABLE content_analysis ADD COLUMN secretAreas TEXT")
        }
        migrator.registerMigration("9-file-texts") { db in
            // Derived data: the text of copied files, for the search only. `text` is NULL if the file has none or could not be read.
            try db.execute(
                sql: """
                    CREATE TABLE file_texts (
                        itemID TEXT NOT NULL,
                        position INTEGER NOT NULL,
                        version INTEGER NOT NULL,
                        text TEXT,
                        PRIMARY KEY (itemID, position),
                        FOREIGN KEY (itemID, position) REFERENCES item_files(itemID, position) ON DELETE CASCADE
                    );
                    """
            )
        }
        migrator.registerMigration("10-titles") { db in
            // Derived data about the title in `snippet`, see `RowTitle`. Version 0 is the first line of the text from before.
            // `titleSecrets` has the places of passwords in the title, `hasSecrets` tells about the whole item.
            try db.execute(
                sql: """
                    ALTER TABLE clipboard_items ADD COLUMN titleVersion INTEGER NOT NULL DEFAULT 0;
                    ALTER TABLE clipboard_items ADD COLUMN titleSecrets TEXT;
                    ALTER TABLE clipboard_items ADD COLUMN hasSecrets BOOLEAN NOT NULL DEFAULT 0;
                    CREATE INDEX clipboard_items_title ON clipboard_items(titleVersion);
                    """
            )
        }
        migrator.registerMigration("11-formats") { db in
            // The original formats of a text, see `ClipFormats`. They lie encrypted in `file` next to the image originals.
            // Earlier copies have none, they were not read.
            try db.execute(
                sql: """
                    CREATE TABLE item_formats (
                        itemID TEXT PRIMARY KEY NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
                        file TEXT NOT NULL UNIQUE,
                        byteCount INTEGER NOT NULL
                    );
                    """
            )
        }
        migrator.registerMigration("12-pictures") { db in
            // Derived data: the pictures of a formatted text, see `FormattedText.Picture`. A downloaded one lies encrypted in `file`,
            // `file` is NULL if the picture is in the copy itself. `version` is the one of the recognizer, 0 is not read yet.
            // `secretAreas` are the parts to blur, as JSON.
            try db.execute(
                sql: """
                    CREATE TABLE item_pictures (
                        itemID TEXT NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
                        key TEXT NOT NULL,
                        file TEXT UNIQUE,
                        width REAL NOT NULL,
                        height REAL NOT NULL,
                        version INTEGER NOT NULL DEFAULT 0,
                        secretAreas TEXT,
                        PRIMARY KEY (itemID, key)
                    );
                    """
            )
        }
        migrator.registerMigration("13-image-files") { db in
            // Derived data: `isImage` is known by the name of the file. `secretAreas` are the parts of the picture to blur, as JSON,
            // `fileDate` tells which version of the file they are for.
            try db.execute(
                sql: """
                    ALTER TABLE item_files ADD COLUMN isImage BOOLEAN NOT NULL DEFAULT 0;
                    ALTER TABLE file_texts ADD COLUMN secretAreas TEXT;
                    ALTER TABLE file_texts ADD COLUMN fileDate REAL;
                    """
            )
            for name in try String.fetchAll(db, sql: "SELECT DISTINCT name FROM item_files") where ImageFile.isImage(name) {
                try db.execute(sql: "UPDATE item_files SET isImage = 1 WHERE name = ?", arguments: [name])
            }
        }
        migrator.registerMigration("14-apostrophes") { db in
            // One apostrophe in the text for search, see `SearchWords.form`. The triggers update the index.
            try db.execute(
                sql: """
                    UPDATE clipboard_items SET searchText = replace(replace(replace(searchText, char(0x2019), char(0x27)), char(0x02BC), char(0x27)), char(0x2018), char(0x27))
                    WHERE instr(searchText, char(0x2019)) OR instr(searchText, char(0x02BC)) OR instr(searchText, char(0x2018))
                    """
            )
        }
        migrator.registerMigration("15-drafts") { db in
            // Changes of a text that are not used yet, see `ItemDraft`. `content` is JSON with the letters and the styles.
            // The item itself stays as it is, and the limits of the history do not remove it.
            try db.execute(
                sql: """
                    CREATE TABLE item_drafts (
                        itemID TEXT PRIMARY KEY NOT NULL REFERENCES clipboard_items(id) ON DELETE CASCADE,
                        content BLOB NOT NULL,
                        changedAt DATETIME NOT NULL
                    );
                    """
            )
        }
        return migrator
    }
}
