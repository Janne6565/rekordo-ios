import Foundation
import Testing
@testable import Rekordo

struct StoreTests {
    private func directory() -> URL { FileManager.default.temporaryDirectory.appending(path: "rekordo-tests/\(UUID().uuidString)") }
    private func legacy(_ sql: String) throws -> URL {
        let url = directory()
        let db = try Database(url: url.appending(path: "SQLite/music-collector.db"))
        try db.exec(sql)
        return url
    }

    @Test func oneRecordInTwoCatalogues() {
        let shelf = Shelf(ids: ["mb-1"], names: [AlbumResults.name("USB", "Daughter (2)")])
        #expect(shelf.has(Album(albumId: "applemusic:9", title: "USB - EP", artistName: "Daughter")))
        #expect(shelf.has(Album(albumId: "mb-1", title: "Other", artistName: "Other")))
        #expect(!shelf.has(Album(albumId: "applemusic:9", title: "USB (Deluxe)", artistName: "Daughter")))
    }

    @MainActor @Test func aFoundWishLeavesTheWishlist() throws {
        let store = try temporaryStore(), clock = testClock()
        let pressing = makeRelease("a", format: .cd)
        try store.cache([pressing])
        try store.put(makeWish("album", clock) { $0.desiredFormat = .vinyl })
        try store.put(makeWish("pressing", clock) { $0.albumId = pressing.albumId; $0.releaseId = pressing.id })
        try store.put(makeWish("typed", clock) { $0.albumId = ManualID.make("typed") })
        let model = AppModel(store: store)

        let album = try #require(model.wish("album")), wanted = model.wanted(album)
        #expect(!wanted.pressingKnown && wanted.release.albumId == album.albumId)
        // Found on another format than the one wished for, and listed under another catalogue's id.
        var other = wanted.release
        other.albumId = "discogs:master-1"
        model.addCopy(other, pressingKnown: false, format: .cd, found: album)
        #expect(model.wish("album") == nil && model.copies.count == 1)
        model.takeUndo()
        #expect(model.wish("album") != nil && model.copies.count == 1)

        #expect(model.wanted(try #require(model.wish("pressing"))).release.id == pressing.id)
        #expect(model.wanted(try #require(model.wish("pressing"))).pressingKnown)

        model.addManual(ManualFields(title: "Typed", artist: "Somebody"), found: model.wish("typed"))
        #expect(model.wish("typed") == nil && model.wish("pressing") != nil)
    }

    @Test func pressingAStar() {
        #expect(Rating.pressed(5, nil, last: nil) == 5)
        #expect(Rating.pressed(5, 5, last: 5) == 4.5)
        #expect(Rating.pressed(5, 4.5, last: 5) == nil)
        #expect(Rating.pressed(5, 4.5, last: nil) == 5)
        #expect((1...5).map { Rating.fill($0, 3.5) } == [1, 1, 1, 0.5, 0])
    }

    @Test func ratingMovesOnlyWhatItMust() {
        let clock = testClock()
        let shelf = ([("a", nil), ("b", 3), ("c", 4.5), ("d", 3), ("e", nil), ("f", 5)] as [(String, Double?)]).map { id, rating in makeCopy(id, clock) { $0.rating = rating } }
        #expect(Ordering.byRating(shelf).map(\.id) == ["f", "c", "b", "d", "a", "e"])
    }

    @Test func recordsSurviveARoundTrip() throws {
        let store = try temporaryStore(), clock = testClock()
        let copy = makeCopy("a", clock) {
            $0.condition = .vgPlus; $0.pricePaidCents = 1999; $0.notes = "it's \"fine\""; $0.rating = 4.5; $0.hidden = true; $0.sortIndex = 3; $0.catalogArt = .hidden
        }
        let wish = makeWish("w", clock) { $0.desiredFormat = .cassette; $0.note = "blue one" }
        let photo = Photo(id: "p", copyId: "a", byteSize: 12, createdAt: 5).stamped(clock)
        var release = makeRelease("a")
        release.coverTheme = CoverTheme(dominantColor: "#112233", accentColor: "#ddaa88", lightness: 0.4, dark: true)
        try store.put(copy); try store.put(wish); try store.put(photo); try store.cache([release])
        #expect(store.copies() == [copy])
        #expect(store.wishes() == [wish])
        #expect(store.photos() == [photo])
        #expect(store.release(release.id) == release)
        #expect(store.pendingIds == ["a", "w", "p"])
    }

    @Test func aCoverOnceFoundIsKept() throws {
        let store = try temporaryStore()
        try store.cache([makeRelease("a")])
        try store.cache([makeRelease("a", cover: nil)])
        #expect(store.release("musicbrainz:release-a")?.coverArtUrl != nil)
    }

    /// The very first shape: MusicBrainz ids without a source, a required pressing, no albums.
    @Test func theOldestDatabaseOpens() throws {
        let url = try legacy("""
            CREATE TABLE copies (id TEXT PRIMARY KEY NOT NULL, releaseMbid TEXT NOT NULL, condition TEXT, pricePaidCents INTEGER, currency TEXT NOT NULL,
                purchasedOn TEXT, purchasedAt TEXT, notes TEXT, notesConflict TEXT, rating INTEGER, createdAt INTEGER NOT NULL, deletedAt INTEGER, fieldClocks TEXT NOT NULL);
            CREATE TABLE releases (mbid TEXT PRIMARY KEY NOT NULL, releaseGroupMbid TEXT NOT NULL, title TEXT NOT NULL, artistName TEXT NOT NULL, year INTEGER,
                format TEXT NOT NULL, label TEXT, catalogNumber TEXT, country TEXT, barcode TEXT, coverArtUrl TEXT, coverTheme TEXT, cachedAt INTEGER NOT NULL);
            CREATE TABLE wishlist (id TEXT PRIMARY KEY NOT NULL, releaseGroupMbid TEXT NOT NULL, title TEXT NOT NULL, artistName TEXT NOT NULL, year INTEGER,
                desiredFormat TEXT, note TEXT, createdAt INTEGER NOT NULL, deletedAt INTEGER, fieldClocks TEXT NOT NULL DEFAULT '{}');
            CREATE TABLE photos (id TEXT PRIMARY KEY NOT NULL, copyId TEXT NOT NULL, storageKey TEXT, contentType TEXT NOT NULL, byteSize INTEGER NOT NULL,
                sortIndex INTEGER NOT NULL, createdAt INTEGER NOT NULL, deletedAt INTEGER, fieldClocks TEXT NOT NULL);
            INSERT INTO copies VALUES ('c1','abc','VG_PLUS',1200,'EUR',NULL,NULL,'mine',NULL,4,10,NULL,'{"releaseMbid":"000000000000010:0000:x","hidden":null}');
            INSERT INTO releases VALUES ('abc','grp','Blue','Joni',1971,'VINYL',NULL,NULL,NULL,NULL,NULL,NULL,10);
            INSERT INTO wishlist VALUES ('w1','grp2','Hejira','Joni',1976,NULL,NULL,11,NULL,'{"releaseGroupMbid":"000000000000011:0000:x"}');
            INSERT INTO photos VALUES ('p1','c1',NULL,'image/jpeg',4,0,12,NULL,'{}');
            """)
        for _ in 0..<2 {
            let store = try LocalStore(directory: url)
            let copy = try #require(store.copies().first)
            #expect(copy.releaseId == "musicbrainz:abc")
            #expect(copy.albumId == "musicbrainz:grp")
            #expect((copy.condition, copy.pricePaidCents, copy.notes, copy.rating) == (.vgPlus, 1200, "mine", 4))
            #expect(copy.fieldClocks["releaseId"] == "000000000000010:0000:x")
            #expect(store.release("musicbrainz:abc")?.title == "Blue")
            #expect(store.wishes().first?.albumId == "musicbrainz:grp2")
            #expect(store.wishes().first?.fieldClocks["albumId"] != nil)
            #expect(store.photos().first?.copyId == "c1")
            // An album copy without a pressing has to fit now.
            var album = copy; album.id = "c2"; album.releaseId = nil
            try store.adopt(album)
            try store.db.run("DELETE FROM copies WHERE id = 'c2'")
        }
    }

    /// Rebuilding the table must not lose the arranged shelf or the chosen covers.
    @Test func aRebuildKeepsOrderAndArt() throws {
        let url = try legacy("""
            CREATE TABLE copies (id TEXT PRIMARY KEY NOT NULL, releaseId TEXT NOT NULL, currency TEXT NOT NULL, catalogArt TEXT NOT NULL DEFAULT 'AUTO',
                sortIndex INTEGER, createdAt INTEGER NOT NULL, fieldClocks TEXT NOT NULL);
            INSERT INTO copies VALUES ('c1','local:c1','EUR','HIDDEN',7,10,'{}');
            """)
        let copy = try #require(try LocalStore(directory: url).copies().first)
        #expect((copy.sortIndex, copy.catalogArt, copy.albumId) == (7, .hidden, "local:c1"))
    }

    @Test func anInterruptedRebuildIsRecovered() throws {
        let columns = "id TEXT PRIMARY KEY NOT NULL, releaseId TEXT, currency TEXT NOT NULL, createdAt INTEGER NOT NULL, deletedAt INTEGER, fieldClocks TEXT NOT NULL"
        let lost = try legacy("CREATE TABLE copies (\(columns)); CREATE TABLE copies_optional_pressing (\(columns)); INSERT INTO copies_optional_pressing VALUES ('c1','x:1','EUR',1,NULL,'{}');")
        #expect(try LocalStore(directory: lost).copies().map(\.id) == ["c1"])
        let whole = try legacy("CREATE TABLE copies (\(columns)); INSERT INTO copies VALUES ('real','x:1','EUR',1,NULL,'{}'); CREATE TABLE copies_optional_pressing (\(columns)); INSERT INTO copies_optional_pressing VALUES ('half','x:1','EUR',1,NULL,'{}');")
        #expect(try LocalStore(directory: whole).copies().map(\.id) == ["real"])
    }

    @Test func settingsKeepTheirOldShape() throws {
        let store = try temporaryStore()
        for term in ["a", "b", "A", "c", "d", "e", "f", "g"] { store.rememberSearch(term) }
        #expect(store.recentSearches == ["g", "f", "e", "d", "c", "A"])
        store.rememberCollector(.init(handle: "Mara", displayName: "Mara B", copyCount: 3))
        store.rememberCollector(.init(handle: "mara", displayName: "Mara"))
        #expect(store.recentCollectors.map(\.displayName) == ["Mara"])
        store.uploadRefusal = .init(reason: .full, photoId: "p", at: 9)
        #expect(store.uploadRefusal?.reason == .full)
        store.uploadRefusal = nil
        #expect(store.uploadRefusal == nil)
        #expect(store.claimOnce("pushPrimingSeen"))
        #expect(!store.claimOnce("pushPrimingSeen"))
    }

    /// Written the way expo-secure-store wrote it, read the way this app reads it.
    @Test func theSignedInSessionIsFound() {
        let key = "test.\(UUID().uuidString)"
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "app:no-auth", kSecAttrGeneric: Data(key.utf8),
                                     kSecAttrAccount: Data(key.utf8), kSecValueData: Data("token-1".utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlocked]
        #expect(SecItemAdd(item as CFDictionary, nil) == errSecSuccess)
        #expect(Keychain.read(key) == .found("token-1"))
        #expect(Keychain.write("token-2", key))
        #expect(Keychain.read(key) == .found("token-2"))
        Keychain.delete(key)
        #expect(Keychain.read(key) == .absent)
    }

    @Test func smallParsers() {
        #expect(Money.parse("12,50 €") == 1250)
        #expect(Money.parse("7") == 700)
        #expect(Money.parse("") == nil)
        #expect(Money.parse("-3") == nil)
        #expect(Money.input(1205) == "12.05")
        #expect(ISODay.date("2024-02-30") == nil)
        #expect(ISODay.string(ISODay.date("2024-02-29")!) == "2024-02-29")
        #expect(Barcode.format("4001617288320") == "4 001617 288320")
        #expect(ISO.date("2026-12-25T10:11:12.123456789Z") != nil)
        #expect(ISO.date("2026-12-25T10:11:12Z") != nil)
    }

    @Test func theArchiveIsAZipOthersCanRead() throws {
        let store = try temporaryStore(), clock = testClock()
        try store.put(makeCopy("a", clock) { $0.notes = "comma, and \"quote\"" })
        try store.cache([makeRelease("a")])
        try store.put(Photo(id: "p", copyId: "a", createdAt: 5).stamped(clock))
        try store.writePhotoBytes("p", Data([1, 2, 3]))
        let bytes = try Data(contentsOf: McArchive.build(store: store, albumCovers: ["x": "y"]))
        #expect(ZipWriter.crc(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(bytes.prefix(4) == Data([0x50, 0x4b, 3, 4]))
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(text.contains("\"app\" : \"music-collector\""))
        #expect(text.contains("photos/p.jpg"))
        #expect(text.contains("\"comma, and \"\"quote\"\"\""))
        try bytes.write(to: FileManager.default.temporaryDirectory.appending(path: "rekordo-archive-test.mc"))
    }
}
