import Foundation

enum Relationship: String { case anonymous = "ANONYMOUS", me = "SELF", none = "NONE", sent = "REQUEST_SENT", received = "REQUEST_RECEIVED", friends = "FRIENDS" }
enum Visibility: String, CaseIterable { case onlyMe = "ONLY_ME", friends = "FRIENDS", everyone = "PUBLIC" }

struct Person: Identifiable, Equatable, Hashable {
    var userId: String?
    var handle: String?
    var displayName: String?
    var avatarUrl: String?
    var copyCount: Int?
    var relationship: Relationship?
    var collectionPrivate = false
    var id: String { userId ?? handle ?? displayName ?? "" }
    var name: String { displayName?.trimmed.nilIfEmpty ?? handle.map { "@\($0)" } ?? "" }
    init(userId: String? = nil, handle: String?, displayName: String?, avatarUrl: String? = nil, copyCount: Int? = nil) {
        (self.userId, self.handle, self.displayName, self.avatarUrl, self.copyCount) = (userId, handle, displayName, avatarUrl, copyCount)
    }
    init(json d: JSONObject) {
        self.init(userId: d.str("id"), handle: d.str("handle"), displayName: d.str("displayName"), avatarUrl: d.str("avatarUrl"), copyCount: d.int("copyCount"))
        relationship = d.str("relationship").flatMap(Relationship.init)
        collectionPrivate = d.bool("collectionPrivate") ?? false
    }
}

struct FriendRequest: Identifiable, Equatable { var id: String; var from: Person; var createdAt: Date?; var mutualFriends: Int }

struct FriendsOverview: Equatable {
    var friends: [Person] = []
    var incoming: [FriendRequest] = []
    var outgoing: [Person] = []
}

struct Profile: Equatable {
    var person: Person
    var pendingRequestId: String?
    var canSeeCollection: Bool
    var canSeeWishlist: Bool
    var pricesVisible: Bool
    var copyCount: Int
    var wishlistCount: Int
    var collectingSince: String?
    init(json d: JSONObject) {
        person = Person(json: d)
        pendingRequestId = d.str("pendingRequestId")
        canSeeCollection = d.bool("canSeeCollection") ?? false
        canSeeWishlist = d.bool("canSeeWishlist") ?? false
        pricesVisible = d.bool("pricesVisible") ?? false
        copyCount = d.int("copyCount") ?? 0
        wishlistCount = d.int("wishlistCount") ?? 0
        collectingSince = d.str("collectingSince")
    }
}

/// One thing on somebody else's shelf, wishlist or in their activity.
struct SharedItem: Identifiable, Equatable, Hashable {
    var id: String
    var releaseId: String?
    var albumId: String?
    var title: String
    var artistName: String
    var year: Int?
    var format: Format?
    var coverArtUrl: String?
    var previewPhotoId: String?
    var condition: Condition?
    var sleeveCondition: Condition?
    var rating: Double?
    var pricePaidCents: Int?
    var currency: String?
    var occurredAt: Date?
    var isWish = false

    init(json d: JSONObject, isWish: Bool = false) {
        id = d.str("id") ?? d.str("subjectId") ?? newID()
        (releaseId, albumId) = (d.str("releaseId"), d.str("albumId"))
        (title, artistName, year) = (d.str("title") ?? "", d.str("artistName") ?? "", d.int("year"))
        format = (d.str("format") ?? d.str("desiredFormat")).flatMap(Format.init)
        (coverArtUrl, previewPhotoId) = (d.str("coverArtUrl"), d.str("previewPhotoId"))
        condition = d.str("condition").flatMap(Condition.init)
        sleeveCondition = d.str("sleeveCondition").flatMap(Condition.init)
        (rating, pricePaidCents, currency) = (d.double("rating"), d.int("pricePaidCents"), d.str("currency"))
        occurredAt = d.str("occurredAt").flatMap(ISO.date)
        self.isWish = isWish
    }
}

struct ActivityEntry: Identifiable, Equatable {
    enum Kind: String { case copyAdded = "COPY_ADDED", wishAdded = "WISH_ADDED", wishFulfilled = "WISH_FULFILLED", accepted = "FRIENDSHIP_ACCEPTED" }
    var id: String
    var kind: Kind
    var actor: Person
    var items: [SharedItem]
    var copyCount: Int
    var hiddenCount: Int
    var covers: [String]
    var occurredAt: Date
    var byViewer: Bool
    var wishedSince: String?

    init?(json d: JSONObject) {
        guard let kind = d.str("type").flatMap(Kind.init) else { return nil }
        self.kind = kind
        id = d.str("id") ?? newID()
        actor = Person(json: d.obj("actor") ?? [:])
        let wish = kind == .wishAdded
        // Servers before the detail sheet described only the newest record, on the line itself.
        let listed = d.list("items").map { SharedItem(json: $0, isWish: wish) }
        items = !listed.isEmpty ? listed : d.str("title") != nil ? [SharedItem(json: d, isWish: wish)] : []
        copyCount = d.int("copyCount") ?? items.count
        hiddenCount = d.int("hiddenCount") ?? 0
        covers = d["collapsedCovers"] as? [String] ?? []
        occurredAt = d.str("occurredAt").flatMap(ISO.date) ?? .now
        byViewer = d.bool("byViewer") ?? false
        wishedSince = d.str("wishedSince")
    }
}

struct SharingSettings: Equatable {
    var handle: String?
    var findable = false
    var collection = Visibility.onlyMe
    var wishlist = Visibility.onlyMe
    var prices = false
    var ratings = false
    var handleChangesRemaining: Int?
    init(json d: JSONObject) {
        handle = d.str("handle")?.nilIfEmpty
        findable = d.bool("findable") ?? false
        collection = d.str("collectionVisibility").flatMap(Visibility.init) ?? .onlyMe
        wishlist = d.str("wishlistVisibility").flatMap(Visibility.init) ?? .onlyMe
        prices = d.bool("pricesPublic") ?? false
        ratings = d.bool("ratingsShared") ?? false
        handleChangesRemaining = d.int("handleChangesRemaining")
    }
    var json: JSONObject {
        ["collectionVisibility": collection.rawValue, "wishlistVisibility": wishlist.rawValue, "pricesPublic": prices, "ratingsShared": ratings, "findable": findable]
    }
}

enum HandleVerdict: String { case ok = "OK", malformed = "MALFORMED", taken = "TAKEN", reserved = "RESERVED" }

enum FriendsAPI {
    private static var api: APIClient { .shared }
    static func overview() async throws -> FriendsOverview {
        let d = try await api.object("/api/v1/friends")
        return FriendsOverview(friends: d.list("friends").map(Person.init), incoming: d.list("incoming").compactMap { r in
            r.str("id").map { FriendRequest(id: $0, from: Person(json: r.obj("from") ?? [:]), createdAt: r.str("createdAt").flatMap(ISO.date), mutualFriends: r.int("mutualFriends") ?? 0) }
        }, outgoing: d.list("outgoing").map(Person.init))
    }
    static func activity() async throws -> [ActivityEntry] { try await api.object("/api/v1/friends/activity").list("entries").compactMap(ActivityEntry.init) }
    static func ask(_ handle: String) async throws { _ = try await api.data("/api/v1/friends/requests", method: "POST", body: ["handle": handle]) }
    static func answer(_ id: String, accept: Bool) async throws { _ = try await api.data("/api/v1/friends/requests/\(id)/\(accept ? "accept" : "decline")", method: "POST") }
    static func unfriend(_ userId: String) async throws { _ = try await api.data("/api/v1/friends/\(userId)", method: "DELETE") }
    static func search(_ query: String) async throws -> [Person] { try await api.array("/api/v1/profiles?q=\(query.urlEncoded)").map(Person.init) }
    static func profile(_ handle: String) async throws -> Profile { Profile(json: try await api.object("/api/v1/profiles/\(handle.urlEncoded)")) }
    static func collection(_ handle: String) async throws -> (items: [SharedItem], truncated: Bool) {
        let d = try await api.object("/api/v1/profiles/\(handle.urlEncoded)/collection")
        return (d.list("copies").map { SharedItem(json: $0) }, d.bool("truncated") ?? false)
    }
    static func wishlist(_ handle: String) async throws -> [SharedItem] {
        try await api.object("/api/v1/profiles/\(handle.urlEncoded)/wishlist").list("wishes").map { SharedItem(json: $0, isWish: true) }
    }
    static func sharing() async throws -> SharingSettings { .init(json: try await api.object("/api/v1/sharing")) }
    static func update(_ settings: SharingSettings) async throws -> SharingSettings { .init(json: try await api.object("/api/v1/sharing", method: "PUT", body: settings.json)) }
    static func availability(_ handle: String) async throws -> HandleVerdict {
        let d = try await api.object("/api/v1/handles/availability?handle=\(handle.urlEncoded)")
        return d.bool("available") == true ? .ok : d.str("reason").flatMap(HandleVerdict.init) ?? .malformed
    }
    static func claim(_ handle: String) async throws -> SharingSettings { .init(json: try await api.object("/api/v1/handles", method: "POST", body: ["handle": handle])) }
    static func photo(_ id: String) async throws -> Data { try await api.data("/api/v1/photos/\(id)/content") }
}
