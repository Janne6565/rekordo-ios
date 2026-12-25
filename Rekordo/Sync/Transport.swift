import Foundation

struct SyncPage {
    var copies: [Copy] = []
    var wishes: [Wish] = []
    var photos: [Photo] = []
    var cursor = 0
    var hasMore = false

    init(copies: [Copy] = [], wishes: [Wish] = [], photos: [Photo] = [], cursor: Int = 0, hasMore: Bool = false) {
        (self.copies, self.wishes, self.photos, self.cursor, self.hasMore) = (copies, wishes, photos, cursor, hasMore)
    }
    var stamps: [String] { copies.flatMap(\.fieldClocks.values) + wishes.flatMap(\.fieldClocks.values) + photos.flatMap(\.fieldClocks.values) }

    init(json d: JSONObject) {
        self.init(copies: d.list("copies").compactMap(Copy.init), wishes: d.list("wishes").compactMap(Wish.init),
                  photos: d.list("photos").compactMap(Photo.init), cursor: d.int("cursor") ?? 0, hasMore: d.bool("hasMore") ?? false)
    }
}

protocol SyncTransport: Sendable {
    func pull(_ cursor: Int) async throws -> SyncPage
    func push(copies: [Copy], wishes: [Wish], photos: [Photo], releases: [Release], origins: [String: String]) async throws -> SyncPage
    /// The storage key, or nil when the server could not take it this time.
    func upload(_ photo: Photo, _ bytes: Data) async throws -> String?
    func download(_ photo: Photo) async throws -> Data
    func releases(_ ids: [String]) async throws -> [Release]
}

struct ServerTransport: SyncTransport {
    func pull(_ cursor: Int) async throws -> SyncPage { SyncPage(json: try await APIClient.shared.object("/api/v1/sync?since=\(cursor)")) }

    func push(copies: [Copy], wishes: [Wish], photos: [Photo], releases: [Release], origins: [String: String]) async throws -> SyncPage {
        let body: JSONObject = ["copies": copies.map(\.json), "wishes": wishes.map(\.json), "photos": photos.map(\.json),
                                "releases": releases.map(\.json), "origins": origins]
        return SyncPage(json: try await APIClient.shared.object("/api/v1/sync", method: "POST", body: body))
    }

    func upload(_ photo: Photo, _ bytes: Data) async throws -> String? {
        let owner = photo.copyId.map { ("copyId", $0) } ?? ("wishId", photo.wishId ?? "")
        let (status, answer) = try await APIClient.shared.upload("/api/v1/photos", fields: [("photoId", photo.id), owner], file: bytes,
                                                                 fileName: photo.id, contentType: photo.contentType)
        if status == 507 || status == 413 { throw HTTPError(status: status, path: "/api/v1/photos") }
        return (200..<300).contains(status) ? answer.str("storageKey") : nil
    }

    func download(_ photo: Photo) async throws -> Data { try await APIClient.shared.data("/api/v1/photos/\(photo.id)/content") }
    func releases(_ ids: [String]) async throws -> [Release] { try await Catalogue.releases(ids) }
}
