import Foundation

/// The schema the React Native app wrote, brought up to date from any version of it.
/// Changes here must stay additive: a build of the old app has to be able to open this file.
enum Schema {
    private static let copyColumns = """
        id TEXT PRIMARY KEY NOT NULL, releaseId TEXT, albumId TEXT, manualTitle TEXT, manualArtist TEXT,
        manualYear INTEGER, manualLabel TEXT, manualCatalogNumber TEXT, manualFormat TEXT, pendingBarcode TEXT,
        condition TEXT, sleeveCondition TEXT, pricePaidCents INTEGER, currency TEXT NOT NULL, purchasedOn TEXT,
        purchasedAt TEXT, notes TEXT, notesConflict TEXT, rating INTEGER, catalogArt TEXT NOT NULL DEFAULT 'AUTO',
        hidden INTEGER NOT NULL DEFAULT 0, sortIndex INTEGER, createdAt INTEGER NOT NULL, deletedAt INTEGER,
        fieldClocks TEXT NOT NULL
        """
    private static let photoColumns = """
        id TEXT PRIMARY KEY NOT NULL, copyId TEXT, wishId TEXT, storageKey TEXT, contentType TEXT NOT NULL,
        byteSize INTEGER NOT NULL, sortIndex INTEGER NOT NULL, createdAt INTEGER NOT NULL, deletedAt INTEGER,
        fieldClocks TEXT NOT NULL
        """

    static func prepare(_ db: Database) throws {
        try db.exec("PRAGMA journal_mode = WAL")
        try db.transaction {
            try settleRebuild(db, live: "copies", working: "copies_optional_pressing")
            try settleRebuild(db, live: "photos", working: "photos_widened")
            // First, not last: everything below speaks in the new column names.
            try qualifyIds(db)
            try db.exec("""
                CREATE TABLE IF NOT EXISTS copies (\(copyColumns));
                CREATE TABLE IF NOT EXISTS releases (
                    id TEXT PRIMARY KEY NOT NULL, albumId TEXT NOT NULL, title TEXT NOT NULL, artistName TEXT NOT NULL,
                    year INTEGER, format TEXT NOT NULL, label TEXT, catalogNumber TEXT, country TEXT, barcode TEXT,
                    coverArtUrl TEXT, coverTheme TEXT, cachedAt INTEGER NOT NULL);
                CREATE TABLE IF NOT EXISTS wishlist (
                    id TEXT PRIMARY KEY NOT NULL, albumId TEXT NOT NULL, releaseId TEXT, pendingBarcode TEXT,
                    title TEXT NOT NULL, artistName TEXT NOT NULL, year INTEGER, desiredFormat TEXT, note TEXT,
                    sortIndex INTEGER, createdAt INTEGER NOT NULL, deletedAt INTEGER, fieldClocks TEXT NOT NULL DEFAULT '{}');
                CREATE TABLE IF NOT EXISTS photos (\(photoColumns));
                CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS copyOrigins (id TEXT PRIMARY KEY NOT NULL, origin TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS tracklists (releaseId TEXT PRIMARY KEY NOT NULL, body TEXT NOT NULL);
                """)
            let hadAlbum = try db.columns("copies")["albumId"] != nil
            try add(db, "copies", [
                ("albumId", "TEXT"), ("sleeveCondition", "TEXT"), ("manualTitle", "TEXT"), ("manualArtist", "TEXT"),
                ("manualYear", "INTEGER"), ("manualLabel", "TEXT"), ("manualCatalogNumber", "TEXT"), ("manualFormat", "TEXT"),
                ("hidden", "INTEGER NOT NULL DEFAULT 0"), ("sortIndex", "INTEGER"), ("pendingBarcode", "TEXT"),
                ("catalogArt", "TEXT NOT NULL DEFAULT 'AUTO'"),
            ])
            if !hadAlbum {
                try db.exec("""
                    UPDATE copies SET albumId = (SELECT releases.albumId FROM releases WHERE releases.id = copies.releaseId) WHERE albumId IS NULL;
                    UPDATE copies SET albumId = releaseId WHERE albumId IS NULL AND releaseId LIKE 'local:%';
                    """)
            }
            try add(db, "wishlist", [("sortIndex", "INTEGER"), ("releaseId", "TEXT"), ("pendingBarcode", "TEXT"),
                                     ("deletedAt", "INTEGER"), ("fieldClocks", "TEXT NOT NULL DEFAULT '{}'")])
            try add(db, "photos", [("wishId", "TEXT")])
            if try db.columns("copies")["releaseId"] == true {
                try rebuild(db, "copies", as: "copies_optional_pressing", copyColumns)
            }
            if try db.columns("photos")["copyId"] == true {
                try rebuild(db, "photos", as: "photos_widened", photoColumns)
            }
            try db.exec("""
                CREATE INDEX IF NOT EXISTS copies_release_idx ON copies (releaseId);
                CREATE INDEX IF NOT EXISTS copies_album_idx ON copies (albumId);
                CREATE INDEX IF NOT EXISTS copies_alive_idx ON copies (deletedAt);
                CREATE INDEX IF NOT EXISTS releases_group_idx ON releases (albumId);
                CREATE INDEX IF NOT EXISTS wishlist_group_idx ON wishlist (albumId);
                CREATE INDEX IF NOT EXISTS photos_copy_idx ON photos (copyId);
                CREATE INDEX IF NOT EXISTS photos_wish_idx ON photos (wishId);
                """)
        }
    }

    private static func add(_ db: Database, _ table: String, _ wanted: [(String, String)]) throws {
        let existing = try db.columns(table)
        for (name, type) in wanted where existing[name] == nil { try db.exec("ALTER TABLE \(table) ADD COLUMN \(name) \(type)") }
    }

    private static func rebuild(_ db: Database, _ table: String, as working: String, _ definition: String) throws {
        try db.exec("CREATE TABLE \(working) (\(definition))")
        let kept = try Set(db.columns(working).keys).intersection(db.columns(table).keys).sorted().joined(separator: ", ")
        try db.exec("""
            INSERT INTO \(working) (\(kept)) SELECT \(kept) FROM \(table);
            DROP TABLE \(table);
            ALTER TABLE \(working) RENAME TO \(table);
            """)
    }

    /// A rebuild the old app was killed in the middle of leaves its working table behind.
    private static func settleRebuild(_ db: Database, live: String, working: String) throws {
        if try db.count(working) == 0 || db.count(live) > 0 {
            try db.exec("DROP TABLE IF EXISTS \(working)")
        } else {
            try db.exec("DROP TABLE IF EXISTS \(live); ALTER TABLE \(working) RENAME TO \(live);")
        }
    }

    /// Ids were bare MusicBrainz uuids once; they carry their source now.
    private static func qualifyIds(_ db: Database) throws {
        guard try db.columns("copies")["releaseMbid"] != nil else { return }
        for (table, old, new) in [("copies", "releaseMbid", "releaseId"), ("releases", "mbid", "id"),
                                  ("releases", "releaseGroupMbid", "albumId"), ("wishlist", "releaseGroupMbid", "albumId")] {
            guard try db.columns(table)[old] != nil else { continue }
            try db.exec("""
                ALTER TABLE \(table) RENAME COLUMN \(old) TO \(new);
                UPDATE \(table) SET \(new) = 'musicbrainz:' || \(new) WHERE \(new) NOT LIKE '%:%';
                """)
        }
        try db.exec("UPDATE copies SET fieldClocks = replace(fieldClocks, '\"releaseMbid\"', '\"releaseId\"')")
        if try db.columns("wishlist")["fieldClocks"] != nil {
            try db.exec("UPDATE wishlist SET fieldClocks = replace(fieldClocks, '\"releaseGroupMbid\"', '\"albumId\"')")
        }
    }
}
