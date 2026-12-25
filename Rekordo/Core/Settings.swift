import Foundation

struct RecentCollector: Identifiable, Equatable {
    var handle: String
    var displayName: String?
    var seenAt: Int?
    var copyCount: Int?
    var avatarUrl: String?
    var id: String { handle.lowercased() }
}

struct CatalogueGap: Equatable { var missing = 0; var unreachable = false }

struct UploadRefusal: Equatable {
    enum Reason: String { case full, tooLarge }
    var reason: Reason
    var photoId: String
    var at: Int
}

enum LibrarySort: String, CaseIterable { case added = "ADDED_DESC", artist = "ARTIST_ASC", year = "YEAR_DESC", rating = "RATING_DESC", manual = "MANUAL" }
enum WishSort: String, CaseIterable { case newest = "NEWEST", oldest = "OLDEST", artist = "ARTIST", title = "TITLE", manual = "MANUAL" }

/// The same keys the earlier app wrote, so nothing somebody set has to be set again.
extension LocalStore {
    private func list(_ key: String) -> [Any] { setting(key).flatMap { JSON.parse($0) as? [Any] } ?? [] }

    var recentSearches: [String] { list("recentSearches").compactMap { $0 as? String } }
    func rememberSearch(_ term: String) { remember(term, "recentSearches") }
    func clearRecentSearches() -> Bool { set("recentSearches", "[]") }

    /// Finding in the library, the wishlist and a discography each keep their own short history.
    func recentFinds(_ scope: String) -> [String] { list("recentFinds.\(scope)").compactMap { $0 as? String } }
    func rememberFind(_ term: String, _ scope: String) { remember(term, "recentFinds.\(scope)") }
    func clearRecentFinds(_ scope: String) { set("recentFinds.\(scope)", "[]") }

    private func remember(_ term: String, _ key: String) {
        guard let term = term.trimmed.nilIfEmpty else { return }
        let kept = list(key).compactMap { $0 as? String }.filter { $0.lowercased() != term.lowercased() }
        set(key, JSON.string(Array(([term] + kept).prefix(6))))
    }

    var recentCollectors: [RecentCollector] {
        list("recentCollectors").compactMap { entry in
            guard let d = entry as? JSONObject, let handle = d.str("handle") else { return nil }
            return RecentCollector(handle: handle, displayName: d.str("displayName"), seenAt: d.int("seenAt"),
                                   copyCount: d.int("copyCount"), avatarUrl: d.str("avatarUrl"))
        }
    }
    func rememberCollector(_ entry: RecentCollector) {
        guard !entry.handle.trimmed.isEmpty else { return }
        var entry = entry
        entry.seenAt = nowMs()
        write([entry] + recentCollectors.filter { $0.id != entry.id })
    }
    func forgetCollector(_ handle: String) { write(recentCollectors.filter { $0.id != handle.lowercased() }) }
    func forgetCollectors() { write([]) }
    private func write(_ collectors: [RecentCollector]) {
        set("recentCollectors", JSON.string(collectors.prefix(6).map { c -> JSONObject in
            var d: JSONObject = ["handle": c.handle, "displayName": JSON.null(c.displayName)]
            d["seenAt"] = c.seenAt; d["copyCount"] = c.copyCount; d["avatarUrl"] = c.avatarUrl
            return d
        }))
    }

    var syncEnabled: Bool { setting("syncEnabled") != "false" }
    var lastSyncedAt: Int? { setting("lastSyncedAt").flatMap(Int.init) }
    var librarySort: LibrarySort { setting("librarySort").flatMap(LibrarySort.init) ?? .added }
    /// What the shelf was sorted by before the rating, which keeps deciding among equal ratings.
    var librarySortBase: LibrarySort {
        let base = setting("librarySortBase").flatMap(LibrarySort.init) ?? .added
        return base == .rating ? .added : base
    }
    var wishlistSort: WishSort { setting("wishlistSort").flatMap(WishSort.init) ?? .newest }
    var defaultCurrency: String { setting("defaultCurrency").flatMap(Currency.init)?.rawValue ?? "EUR" }
    func documentLanguage(_ ui: String) -> String {
        if let stored = setting("documentLanguage"), ["de", "en"].contains(stored) { return stored }
        return ui.hasPrefix("en") ? "en" : "de"
    }

    var catalogueGap: CatalogueGap {
        get {
            guard let d = setting("catalogueGap").flatMap({ JSON.parse($0) as? JSONObject }), let missing = d.int("missing") else { return .init() }
            return .init(missing: missing, unreachable: d.bool("unreachable") ?? false)
        }
        set { set("catalogueGap", JSON.string(["missing": newValue.missing, "unreachable": newValue.unreachable])) }
    }

    var uploadRefusal: UploadRefusal? {
        get {
            guard let d = setting("photo.upload.refusal")?.nilIfEmpty.flatMap({ JSON.parse($0) as? JSONObject }),
                  let reason = d.str("reason").flatMap(UploadRefusal.Reason.init), let id = d.str("photoId"), let at = d.int("at") else { return nil }
            return .init(reason: reason, photoId: id, at: at)
        }
        set { set("photo.upload.refusal", newValue.map { JSON.string(["reason": $0.reason.rawValue, "photoId": $0.photoId, "at": $0.at] as JSONObject) } ?? "") }
    }

    /// Covers a `.mc` archive brought along, for albums the catalogue has none for.
    var archivedAlbumCovers: [String: String] { setting("archivedAlbumCovers").flatMap { JSON.parse($0) as? [String: String] } ?? [:] }
    /// Wish covers the catalogue has answered, kept so the list is not blank without a connection.
    var knownWishCovers: [String: String] {
        get { setting("wishCovers").flatMap { JSON.parse($0) as? [String: String] } ?? [:] }
        set { set("wishCovers", JSON.string(newValue)) }
    }

    /// True exactly once for each key.
    func claimOnce(_ key: String) -> Bool {
        guard setting(key) != "true" else { return false }
        return set(key, "true")
    }

    /// Cursors belong to one server. Pointed at another, everything is asked for again.
    func alignSyncOrigin(_ origin: String) {
        guard setting("syncOrigin") != origin else { return }
        syncCursor = 0
        set("syncOrigin", origin)
    }
}
