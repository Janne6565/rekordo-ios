import Foundation

enum CopyOrigin: String { case manual = "MANUAL", csvImport = "CSV_IMPORT", firstSync = "FIRST_SYNC" }

/// Everything on this phone: the shelf, the wishlist, the photos and the small settings.
///
/// `put…` is an edit made here and queues the record for the next sync. `adopt…` is a record
/// that came from the account, which must not be sent straight back.
final class LocalStore: @unchecked Sendable {
    let db: Database
    let photoDirectory: URL
    /// Called after every edit made here, from whichever thread made it.
    var onLocalWrite: (() -> Void)?

    init(directory: URL) throws {
        db = try Database(url: directory.appending(path: "SQLite/music-collector.db"))
        photoDirectory = directory.appending(path: "photos")
        try Schema.prepare(db)
    }

    static func openDefault() throws -> LocalStore { try LocalStore(directory: .documentsDirectory) }

    // MARK: Copies

    private func copy(_ row: Database.Row) -> Copy? {
        var d = row
        d["hidden"] = (row["hidden"] as? Int ?? 0) == 1
        d["fieldClocks"] = (row["fieldClocks"] as? String).flatMap { JSON.parse($0) as? JSONObject } ?? [:]
        return Copy(json: d)
    }

    func copies() -> [Copy] {
        read("SELECT * FROM copies WHERE deletedAt IS NULL ORDER BY createdAt DESC").compactMap(copy)
    }

    func copy(_ id: String, includingDeleted: Bool = false) -> Copy? {
        read("SELECT * FROM copies WHERE id = ?", [id]).first.flatMap(copy).flatMap { includingDeleted || $0.deletedAt == nil ? $0 : nil }
    }

    func put(_ copy: Copy) throws { try put([copy]) }

    func put(_ copies: [Copy]) throws {
        guard !copies.isEmpty else { return }
        try db.transaction {
            for copy in copies { try adopt(copy) }
            try markPending(copies.map(\.id))
        }
        onLocalWrite?()
    }

    func adopt(_ c: Copy) throws {
        try insert("copies", [
            ("id", c.id), ("releaseId", c.releaseId), ("albumId", c.albumId), ("pendingBarcode", c.pendingBarcode),
            ("manualTitle", c.manualTitle), ("manualArtist", c.manualArtist), ("manualYear", c.manualYear),
            ("manualLabel", c.manualLabel), ("manualCatalogNumber", c.manualCatalogNumber), ("manualFormat", c.manualFormat?.rawValue),
            ("condition", c.condition?.rawValue), ("sleeveCondition", c.sleeveCondition?.rawValue), ("pricePaidCents", c.pricePaidCents),
            ("currency", c.currency), ("purchasedOn", c.purchasedOn), ("purchasedAt", c.purchasedAt), ("notes", c.notes),
            ("notesConflict", c.notesConflict), ("rating", c.rating), ("catalogArt", c.catalogArt.rawValue), ("hidden", c.hidden ? 1 : 0),
            ("sortIndex", c.sortIndex), ("createdAt", c.createdAt), ("deletedAt", c.deletedAt), ("fieldClocks", JSON.string(c.fieldClocks)),
        ])
    }

    // MARK: Releases

    private func release(_ row: Database.Row) -> Release? {
        var d = row
        d["coverTheme"] = (row["coverTheme"] as? String).flatMap { JSON.parse($0) }
        return Release(json: d)
    }

    func releases(_ ids: [String]) -> [String: Release] {
        var found: [String: Release] = [:]
        let (manual, cached) = (ids.uniqued.compactMap(ManualID.copyId), ids.uniqued.filter { !ManualID.isManual($0) })
        for chunk in cached.chunked(500) {
            for row in read("SELECT * FROM releases WHERE id IN (\(marks(chunk.count)))", chunk) {
                if let release = release(row) { found[release.id] = release }
            }
        }
        for id in manual { if let copy = copy(id, includingDeleted: true) { found[ManualID.make(id)] = copy.manualRelease } }
        return found
    }

    func release(_ id: String) -> Release? { releases([id])[id] }

    func cache(_ releases: [Release]) throws {
        guard !releases.isEmpty else { return }
        try db.transaction {
            let held = self.releases(releases.map(\.id))
            for var r in releases where !ManualID.isManual(r.id) {
                // A cover once found is not given up because one source forgot to mention it.
                r.coverArtUrl = r.coverArtUrl ?? held[r.id]?.coverArtUrl
                try insert("releases", [
                    ("id", r.id), ("albumId", r.albumId), ("title", r.title), ("artistName", r.artistName), ("year", r.year),
                    ("format", r.format.rawValue), ("label", r.label), ("catalogNumber", r.catalogNumber), ("country", r.country),
                    ("barcode", r.barcode), ("coverArtUrl", r.coverArtUrl), ("coverTheme", r.coverTheme.map { JSON.string($0.json) }),
                    ("cachedAt", r.cachedAt),
                ])
            }
        }
    }

    // MARK: Wishes

    private func wish(_ row: Database.Row) -> Wish? {
        var d = row
        d["fieldClocks"] = (row["fieldClocks"] as? String).flatMap { JSON.parse($0) as? JSONObject } ?? [:]
        return Wish(json: d)
    }

    func wishes() -> [Wish] { read("SELECT * FROM wishlist WHERE deletedAt IS NULL ORDER BY createdAt DESC").compactMap(wish) }

    func wish(_ id: String, includingDeleted: Bool = false) -> Wish? {
        read("SELECT * FROM wishlist WHERE id = ?", [id]).first.flatMap(wish).flatMap { includingDeleted || $0.deletedAt == nil ? $0 : nil }
    }

    func put(_ wish: Wish) throws { try put([wish]) }

    func put(_ wishes: [Wish]) throws {
        guard !wishes.isEmpty else { return }
        try db.transaction {
            for wish in wishes { try adopt(wish) }
            try markPending(wishes.map(\.id))
        }
        onLocalWrite?()
    }

    func adopt(_ w: Wish) throws {
        try insert("wishlist", [
            ("id", w.id), ("albumId", w.albumId), ("releaseId", w.releaseId), ("pendingBarcode", w.pendingBarcode), ("title", w.title),
            ("artistName", w.artistName), ("year", w.year), ("desiredFormat", w.desiredFormat?.rawValue), ("note", w.note),
            ("sortIndex", w.sortIndex), ("createdAt", w.createdAt), ("deletedAt", w.deletedAt), ("fieldClocks", JSON.string(w.fieldClocks)),
        ])
    }

    func pendingScans() -> (copies: [Copy], wishes: [Wish]) {
        (read("SELECT * FROM copies WHERE deletedAt IS NULL AND pendingBarcode IS NOT NULL").compactMap(copy),
         read("SELECT * FROM wishlist WHERE deletedAt IS NULL AND pendingBarcode IS NOT NULL").compactMap(wish))
    }

    // MARK: Photos

    private func photo(_ row: Database.Row) -> Photo? {
        var d = row
        d["fieldClocks"] = (row["fieldClocks"] as? String).flatMap { JSON.parse($0) as? JSONObject } ?? [:]
        return Photo(json: d)
    }

    func photos() -> [Photo] { read("SELECT * FROM photos WHERE deletedAt IS NULL ORDER BY sortIndex ASC, createdAt ASC").compactMap(photo) }

    func photo(_ id: String) -> Photo? { read("SELECT * FROM photos WHERE id = ?", [id]).first.flatMap(photo) }

    func put(_ photo: Photo) throws {
        try db.transaction { try adopt(photo); try markPending([photo.id]) }
        onLocalWrite?()
    }

    func adopt(_ p: Photo) throws {
        try insert("photos", [
            ("id", p.id), ("copyId", p.copyId), ("wishId", p.wishId), ("storageKey", p.storageKey), ("contentType", p.contentType),
            ("byteSize", p.byteSize), ("sortIndex", p.sortIndex), ("createdAt", p.createdAt), ("deletedAt", p.deletedAt),
            ("fieldClocks", JSON.string(p.fieldClocks)),
        ])
    }

    func photoURL(_ id: String) -> URL { photoDirectory.appending(path: id) }
    func hasPhotoBytes(_ id: String) -> Bool { FileManager.default.fileExists(atPath: photoURL(id).path) }
    func writePhotoBytes(_ id: String, _ data: Data) throws {
        try FileManager.default.createDirectory(at: photoDirectory, withIntermediateDirectories: true)
        try data.write(to: photoURL(id), options: .atomic)
    }
    func deletePhotoBytes(_ id: String) { try? FileManager.default.removeItem(at: photoURL(id)) }

    // MARK: Tracklists

    /// Kept once read, so they open without a connection and can be searched.
    func tracklist(_ releaseId: String) -> Tracklist? {
        (read("SELECT body FROM tracklists WHERE releaseId = ?", [releaseId]).first?["body"] as? String).flatMap { JSON.parse($0) as? JSONObject }.map(Tracklist.init)
    }
    func tracklists() -> [String: Tracklist] {
        read("SELECT releaseId, body FROM tracklists").reduce(into: [:]) { out, row in
            if let id = row["releaseId"] as? String, let body = (row["body"] as? String).flatMap({ JSON.parse($0) as? JSONObject }) { out[id] = Tracklist(json: body) }
        }
    }
    func keepTracklist(_ releaseId: String, _ body: JSONObject) {
        try? db.run("INSERT OR REPLACE INTO tracklists (releaseId, body) VALUES (?, ?)", [releaseId, JSON.string(body)])
    }

    // MARK: Where a copy came from

    func rememberOrigins(_ ids: [String], _ origin: CopyOrigin) {
        for id in ids { try? db.run("INSERT OR REPLACE INTO copyOrigins (id, origin) VALUES (?, ?)", [id, origin.rawValue]) }
    }
    func origins() -> [String: String] {
        read("SELECT id, origin FROM copyOrigins").reduce(into: [:]) { $0[$1["id"] as! String] = $1["origin"] as? String }
    }
    func forgetOrigins(_ ids: [String]) { for id in ids { try? db.run("DELETE FROM copyOrigins WHERE id = ?", [id]) } }

    // MARK: Meta

    func meta(_ key: String) -> String? { read("SELECT value FROM meta WHERE key = ?", [key]).first?["value"] as? String }
    @discardableResult func setMeta(_ key: String, _ value: String) -> Bool {
        (try? db.run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", [key, value])) != nil
    }
    func setting(_ key: String) -> String? { meta("setting:" + key) }
    @discardableResult func set(_ key: String, _ value: String) -> Bool { setMeta("setting:" + key, value) }

    func deviceId() -> String {
        if let known = meta("deviceId") { return known }
        let made = newID()
        setMeta("deviceId", made)
        return made
    }

    var syncCursor: Int {
        get { meta("syncCursor").flatMap(Int.init) ?? 0 }
        set { setMeta("syncCursor", String(newValue)) }
    }

    var pendingIds: [String] {
        get { meta("pendingIds").flatMap { JSON.parse($0) as? [String] } ?? [] }
        set { setMeta("pendingIds", JSON.string(newValue)) }
    }

    func markPending(_ ids: [String]) throws {
        try db.transaction { pendingIds = (pendingIds + ids).uniqued }
    }

    // MARK: Helpers

    private func read(_ sql: String, _ values: [Any?] = []) -> [Database.Row] {
        do { return try db.rows(sql, values) } catch { assertionFailure("\(error)"); return [] }
    }
    private func marks(_ count: Int) -> String { Array(repeating: "?", count: count).joined(separator: ",") }
    private func insert(_ table: String, _ values: [(String, Any?)]) throws {
        try db.run("INSERT OR REPLACE INTO \(table) (\(values.map(\.0).joined(separator: ", "))) VALUES (\(marks(values.count)))", values.map(\.1))
    }
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] { stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) } }
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
