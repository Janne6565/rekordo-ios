import Foundation
import Testing
@testable import Rekordo

func temporaryStore() throws -> LocalStore {
    try LocalStore(directory: FileManager.default.temporaryDirectory.appending(path: "rekordo-tests/\(UUID().uuidString)"))
}

func testClock(_ node: String = "me", at start: Int = 1_000) -> DeviceClock {
    let time = Counter(start)
    return DeviceClock(start: HLC(node: node), now: { time.next() })
}

final class Counter: @unchecked Sendable {
    private var value: Int
    init(_ start: Int) { value = start }
    func next() -> Int { value += 1; return value }
}

func makeCopy(_ id: String, _ clock: DeviceClock, createdAt: Int = 1, _ change: (inout Copy) -> Void = { _ in }) -> Copy {
    var copy = Copy(id: id, albumId: "musicbrainz:album-\(id)", releaseId: "musicbrainz:release-\(id)", createdAt: createdAt)
    change(&copy)
    return copy.stamped(clock)
}

func makeWish(_ id: String, _ clock: DeviceClock, _ change: (inout Wish) -> Void = { _ in }) -> Wish {
    var wish = Wish(id: id, albumId: "musicbrainz:wish-\(id)", title: "Wish \(id)", artistName: "Somebody", createdAt: 1)
    change(&wish)
    return wish.stamped(clock)
}

func makeRelease(_ key: String, cover: String? = "https://covers.example/x.jpg", format: Format = .vinyl) -> Release {
    Release(id: "musicbrainz:release-\(key)", albumId: "musicbrainz:album-\(key)", title: "Title \(key)", artistName: "Artist \(key)", year: 1999,
            format: format, coverArtUrl: cover, cachedAt: 1)
}

/// An account that behaves like the server: merges what it is sent and pages it back by sequence.
actor FakeServer: SyncTransport {
    var copies: [String: Copy] = [:]
    var wishes: [String: Wish] = [:]
    var photos: [String: Photo] = [:]
    var catalogue: [String: Release] = [:]
    var bytes: [String: Data] = [:]
    var sequence: [String: Int] = [:]
    var next = 0
    var offline = false
    var uploadStatus: Int?
    var origins: [String: String] = [:]
    var duringPush: (@Sendable () -> Void)?

    func seed(copies: [Copy] = [], wishes: [Wish] = [], catalogue: [Release] = []) {
        for copy in copies { self.copies[copy.id] = copy; stamp(copy.id) }
        for wish in wishes { self.wishes[wish.id] = wish; stamp(wish.id) }
        for release in catalogue { self.catalogue[release.id] = release }
    }
    func set(offline: Bool) { self.offline = offline }
    func set(uploadStatus: Int?) { self.uploadStatus = uploadStatus }
    func set(duringPush: @escaping @Sendable () -> Void) { self.duringPush = duringPush }
    private func stamp(_ id: String) { next += 1; sequence[id] = next }

    func pull(_ cursor: Int) throws -> SyncPage {
        if offline { throw URLError(.notConnectedToInternet) }
        let due = sequence.filter { $0.value > cursor }.sorted { $0.value < $1.value }
        let page = due.prefix(2)
        return SyncPage(copies: page.compactMap { copies[$0.key] }, wishes: page.compactMap { wishes[$0.key] }, photos: page.compactMap { photos[$0.key] },
                        cursor: page.last?.value ?? cursor, hasMore: due.count > page.count)
    }
    func push(copies: [Copy], wishes: [Wish], photos: [Photo], releases: [Release], origins: [String: String]) throws -> SyncPage {
        if offline { throw URLError(.notConnectedToInternet) }
        for copy in copies { self.copies[copy.id] = Copy.merge(local: self.copies[copy.id], remote: copy); stamp(copy.id) }
        for wish in wishes { self.wishes[wish.id] = Wish.merge(local: self.wishes[wish.id], remote: wish); stamp(wish.id) }
        for photo in photos { self.photos[photo.id] = Photo.merge(local: self.photos[photo.id], remote: photo); stamp(photo.id) }
        for release in releases { catalogue[release.id] = release }
        self.origins.merge(origins) { $1 }
        duringPush?()
        return SyncPage(copies: copies.compactMap { self.copies[$0.id] }, wishes: wishes.compactMap { self.wishes[$0.id] },
                        photos: photos.compactMap { self.photos[$0.id] }, cursor: next)
    }
    func upload(_ photo: Photo, _ bytes: Data) throws -> String? {
        if let uploadStatus { throw HTTPError(status: uploadStatus, path: "/photos") }
        self.bytes[photo.id] = bytes
        return "key-\(photo.id)"
    }
    func download(_ photo: Photo) throws -> Data {
        guard let data = bytes[photo.id] else { throw HTTPError(status: 404, path: "") }
        return data
    }
    func releases(_ ids: [String]) throws -> [Release] {
        if offline { throw URLError(.notConnectedToInternet) }
        return ids.compactMap { catalogue[$0] }
    }
}
