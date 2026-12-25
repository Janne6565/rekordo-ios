import Foundation

/// The metadata endpoints. They need no account, so they are asked without one.
enum Catalogue {
    private static func list(_ path: String) async throws -> [JSONObject] { try await APIClient.shared.array(path, anonymous: true) }
    private static func object(_ path: String) async throws -> JSONObject { try await APIClient.shared.object(path, anonymous: true) }

    static func searchReleases(_ query: String, limit: Int = 25) async throws -> [Release] {
        try await list("/api/v1/metadata/search?q=\(query.urlEncoded)&limit=\(limit)").compactMap { Release(json: $0) }
    }
    static func searchAlbums(_ query: String, limit: Int = 25) async throws -> [Album] {
        try await list("/api/v1/metadata/albums/search?q=\(query.urlEncoded)&limit=\(limit)").compactMap(Album.init)
    }
    static func artists(_ query: String, limit: Int = 5) async throws -> [Artist] {
        try await list("/api/v1/metadata/artists?q=\(query.urlEncoded)&limit=\(limit)").compactMap(Artist.init)
    }
    static func artistImage(_ mbid: String) async throws -> String? {
        try await object("/api/v1/metadata/artists/\(mbid.urlEncoded)/image").str("imageUrl")
    }
    static func barcode(_ barcode: String) async throws -> [Release] {
        try await list("/api/v1/metadata/barcode/\(barcode.urlEncoded)").compactMap { Release(json: $0) }
    }
    static func release(_ id: String) async throws -> Release? {
        Release(json: try await object("/api/v1/metadata/releases/\(id.urlEncoded)"))
    }
    static func pressings(_ albumId: String, limit: Int = 25) async throws -> [Release] {
        try await list("/api/v1/metadata/albums/\(albumId.urlEncoded)/releases?limit=\(limit)").compactMap { Release(json: $0) }
    }
    static func discography(_ mbid: String, type: String?, limit: Int = 25) async throws -> (albums: [Album], total: Int) {
        let kind = type.map { "type=\($0.urlEncoded)&" } ?? ""
        let answer = try await object("/api/v1/metadata/artists/\(mbid.urlEncoded)/albums?\(kind)limit=\(limit)")
        return (answer.list("albums").compactMap(Album.init), answer.int("total") ?? 0)
    }
    static func releases(_ ids: [String]) async throws -> [Release] {
        var out: [Release] = []
        for batch in ids.chunked(100) {
            out += try await list("/api/v1/metadata/releases?" + batch.map { "releaseId=\($0.urlEncoded)" }.joined(separator: "&")).compactMap { Release(json: $0) }
        }
        return out
    }
    static func albumCovers(_ ids: [String]) async throws -> [String: String] {
        var out: [String: String] = [:]
        for batch in ids.chunked(100) {
            for entry in try await list("/api/v1/metadata/albums/covers?" + batch.map { "albumId=\($0.urlEncoded)" }.joined(separator: "&")) {
                if let id = entry.str("albumId"), let url = entry.str("coverArtUrl") { out[id] = url }
            }
        }
        return out
    }
    static func tracklist(_ releaseId: String) async throws -> Tracklist {
        Tracklist(json: try await object("/api/v1/metadata/releases/\(releaseId.urlEncoded)/tracks"))
    }
}

struct Track: Equatable, Hashable { var number: String; var title: String; var lengthMs: Int?; var artistName: String? }

struct TrackMedium: Equatable, Hashable { var position: Int; var format: String?; var title: String?; var tracks: [Track] }

struct Tracklist: Equatable {
    enum Absence: String { case handEntered = "HAND_ENTERED", discogs = "DISCOGS", notInCatalogue = "NOT_IN_CATALOGUE" }
    var trackCount: Int?
    var discCount: Int?
    var media: [TrackMedium]
    var absence: Absence?

    init(json d: JSONObject) {
        trackCount = d.int("trackCount")
        discCount = d.int("discCount")
        media = d.list("media").map { m in
            TrackMedium(position: m.int("position") ?? 1, format: m.str("format"), title: m.str("title"), tracks: m.list("tracks").compactMap { t in
                guard let number = t.str("number"), let title = t.str("title") else { return nil }
                return Track(number: number, title: title, lengthMs: t.int("lengthMs"), artistName: t.str("artistName"))
            })
        }.filter { !$0.tracks.isEmpty }
        absence = d.str("unavailableReason").flatMap(Absence.init)
    }
    init(absence: Absence) { media = []; self.absence = absence }
}
