import Foundation

struct SyncResult: Equatable { var pulled = 0; var pushed = 0; var gap = CatalogueGap() }

enum FirstSyncStrategy { case merge, keepLocal, keepAccount }

/// Pull, merge field by field, then push what was edited here.
actor SyncEngine {
    private let store: LocalStore
    private let clock: DeviceClock
    private let transport: SyncTransport

    init(store: LocalStore, clock: DeviceClock, transport: SyncTransport = ServerTransport()) {
        (self.store, self.clock, self.transport) = (store, clock, transport)
    }

    func sync() async throws -> SyncResult {
        let pulled = try await pullAll()
        await downloadMissingPhotos()
        let gap = await cacheMissingReleases()
        try? await offerCatalogue()
        Self.sweepOrphanPhotos(store, clock)
        let pushed = try await pushPending()
        return SyncResult(pulled: pulled.copies.count + pulled.wishes.count + pulled.photos.count, pushed: pushed, gap: gap)
    }

    // MARK: Pull

    @discardableResult
    private func pullAll() async throws -> SyncPage {
        var all = SyncPage()
        var cursor = store.syncCursor
        while true {
            let page = try await transport.pull(cursor)
            clock.witness(page.stamps)
            try store.db.transaction {
                for remote in page.photos {
                    let merged = Photo.merge(local: store.photo(remote.id), remote: remote)
                    try store.adopt(merged)
                    all.photos.append(merged)
                }
                for remote in page.wishes {
                    let merged = Wish.merge(local: store.wish(remote.id, includingDeleted: true), remote: remote)
                    try store.adopt(merged)
                    all.wishes.append(merged)
                }
                for remote in page.copies {
                    let merged = Copy.merge(local: store.copy(remote.id, includingDeleted: true), remote: remote)
                    try store.adopt(merged)
                    all.copies.append(merged)
                }
                store.syncCursor = page.cursor
            }
            for photo in all.photos where photo.deletedAt != nil { store.deletePhotoBytes(photo.id) }
            // A cursor that does not move would ask the same question for ever.
            if !page.hasMore || page.cursor == cursor { return all }
            cursor = page.cursor
        }
    }

    private func downloadMissingPhotos() async {
        for photo in store.photos() where photo.storageKey != nil && !store.hasPhotoBytes(photo.id) {
            if let bytes = try? await transport.download(photo) { try? store.writePhotoBytes(photo.id, bytes) }
        }
    }

    // MARK: Catalogue

    private func catalogueIds(_ copies: [Copy]) -> [String] { copies.compactMap(\.catalogueKey).filter { !ManualID.isManual($0) }.uniqued }

    /// The account knows which records somebody owns, not what they are called. Those come from
    /// the catalogue, and a second device starts with none of them.
    private func cacheMissingReleases() async -> CatalogueGap {
        let wanted = catalogueIds(store.copies())
        guard !wanted.isEmpty else { return .init() }
        let held = store.releases(wanted)
        let missing = wanted.filter { held[$0] == nil }
        let repairing = store.setting("catalogue.coverRepair") != "1"
        let sleeveless = repairing ? wanted.filter { held[$0] != nil && held[$0]?.coverArtUrl == nil } : []
        var gap = CatalogueGap(missing: missing.count)
        for batch in (missing + sleeveless).chunked(100) {
            do {
                let found = try await transport.releases(batch)
                try store.cache(found)
                gap.missing -= found.filter { held[$0.id] == nil }.count
            } catch { gap.unreachable = true }
        }
        gap.missing = max(0, gap.missing)
        if repairing && !gap.unreachable { store.set("catalogue.coverRepair", "1") }
        return gap
    }

    /// Once per install: hand the server the releases it has never seen, so the next device finds them.
    private func offerCatalogue() async throws {
        guard store.setting("catalogueOffered") != "true" else { return }
        let held = Array(store.releases(catalogueIds(store.copies())).values)
        var landed = true
        for batch in held.chunked(100) {
            let known = Set(try await transport.releases(batch.map(\.id)).map(\.id))
            let unknown = batch.filter { !known.contains($0.id) }
            guard !unknown.isEmpty else { continue }
            _ = try await transport.push(copies: [], wishes: [], photos: [], releases: unknown, origins: [:])
            let after = Set(try await transport.releases(unknown.map(\.id)).map(\.id))
            if unknown.contains(where: { !after.contains($0.id) }) { landed = false }
        }
        if landed { store.set("catalogueOffered", "true") }
    }

    // MARK: Push

    private func uploadPhotos() async {
        var uploaded = false
        var refused: UploadRefusal?
        for photo in store.photos() where photo.storageKey == nil {
            guard let bytes = try? Data(contentsOf: store.photoURL(photo.id)) else { continue }
            do {
                guard let key = try await transport.upload(photo, bytes) else { continue }
                // Read again: it may have been removed or reordered while it was going up.
                try store.db.transaction {
                    if let current = store.photo(photo.id) { try store.adopt(current.patched(clock) { $0.storageKey = key }); try store.markPending([photo.id]) }
                }
                uploaded = true
            } catch let error as HTTPError where error.status == 507 || error.status == 413 {
                refused = refused ?? UploadRefusal(reason: error.status == 507 ? .full : .tooLarge, photoId: photo.id, at: nowMs())
            } catch {}
        }
        if uploaded { store.uploadRefusal = nil } else if let refused { store.uploadRefusal = refused }
    }

    private func pushPending() async throws -> Int {
        await uploadPhotos()
        var page = SyncPage()
        var settled: [String] = []
        for id in store.pendingIds {
            if let copy = store.copy(id, includingDeleted: true) { page.copies.append(copy) }
            else if let wish = store.wish(id, includingDeleted: true) { page.wishes.append(wish) }
            else if let photo = store.photo(id) {
                // Without bytes on the server there is nothing for another device to show.
                if photo.storageKey != nil { page.photos.append(photo) } else if photo.deletedAt != nil { settled.append(id) }
            } else { settled.append(id) }
        }
        let sent = page.copies.count + page.wishes.count + page.photos.count
        guard sent > 0 else { settle(settled); return 0 }

        let remembered = store.origins()
        let origins = page.copies.reduce(into: [String: String]()) { $0[$1.id] = remembered[$1.id] }
        let answer = try await transport.push(copies: page.copies, wishes: page.wishes, photos: page.photos,
                                              releases: Array(store.releases(catalogueIds(page.copies)).values), origins: origins)
        clock.witness(answer.stamps)
        store.forgetOrigins(Array(origins.keys))
        try store.db.transaction {
            // An edit made while the request was in the air is still pending and still wins.
            settled += page.copies.filter { store.copy($0.id, includingDeleted: true) == $0 }.map(\.id)
            settled += page.wishes.filter { store.wish($0.id, includingDeleted: true) == $0 }.map(\.id)
            settled += page.photos.filter { store.photo($0.id) == $0 }.map(\.id)
            for remote in answer.copies { try store.adopt(Copy.merge(local: store.copy(remote.id, includingDeleted: true), remote: remote)) }
            for remote in answer.wishes { try store.adopt(Wish.merge(local: store.wish(remote.id, includingDeleted: true), remote: remote)) }
            for remote in answer.photos { try store.adopt(Photo.merge(local: store.photo(remote.id), remote: remote)) }
            if answer.cursor > 0 { store.syncCursor = answer.cursor }
            settle(settled)
        }
        return sent
    }

    private func settle(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let done = Set(ids)
        store.pendingIds = store.pendingIds.filter { !done.contains($0) }
    }

    /// Photos outlive their copy for a moment so an undo brings them back, then go.
    @discardableResult
    static func sweepOrphanPhotos(_ store: LocalStore, _ clock: DeviceClock, now: Int = nowMs()) -> Int {
        var swept = 0
        for photo in store.photos() {
            let removedAt = photo.copyId.flatMap { store.copy($0, includingDeleted: true)?.deletedAt } ?? photo.wishId.flatMap { store.wish($0, includingDeleted: true)?.deletedAt }
            guard let removedAt, now - removedAt >= 2 * 60 * 1000 else { continue }
            try? store.put(photo.tombstoned(clock, now: now))
            store.deletePhotoBytes(photo.id)
            swept += 1
        }
        return swept
    }

    // MARK: First sync

    /// Everything in the account, without touching this phone.
    private func readAccount() async throws -> SyncPage {
        var account = SyncPage()
        while true {
            let page = try await transport.pull(account.cursor)
            clock.witness(page.stamps)
            account.copies += page.copies
            account.wishes += page.wishes
            account.photos += page.photos
            let stuck = page.cursor == account.cursor
            account.cursor = page.cursor
            if !page.hasMore || stuck { return account }
        }
    }

    func compare() async throws -> ShelfComparison {
        let account = try await readAccount()
        let local = store.copies()
        let wanted = catalogueIds(local + account.copies)
        var releases = store.releases(wanted)
        for batch in wanted.filter({ releases[$0] == nil }).chunked(100) {
            guard let found = try? await transport.releases(batch) else { continue }
            try? store.cache(found)
            for release in found { releases[release.id] = release }
        }
        return ShelfComparison(localCopies: local, localWishes: store.wishes(), accountCopies: account.copies, accountWishes: account.wishes,
                               photos: store.photos().count, releases: releases)
    }

    func firstSync(_ strategy: FirstSyncStrategy) async throws -> SyncResult {
        switch strategy {
        case .merge:
            store.pendingIds = localIds()
        case .keepAccount:
            // Read first: without a connection nothing here may change. The local rows are taken
            // away rather than tombstoned, because a fresh tombstone would also win over every
            // copy that is on both sides.
            let account = try await readAccount()
            try store.db.transaction {
                try store.db.run("DELETE FROM copies")
                try store.db.run("DELETE FROM wishlist")
                for copy in account.copies { try store.adopt(copy) }
                for wish in account.wishes { try store.adopt(wish) }
                let photos = Set(store.photos().map(\.id))
                store.pendingIds = store.pendingIds.filter(photos.contains)
            }
        case .keepLocal:
            let account = try await readAccount()
            let now = nowMs()
            try store.db.transaction {
                var settled = localIds()
                for remote in account.copies { settled += try keepingLocal(remote, store.copy(remote.id), now: now) { try store.adopt($0) } }
                for remote in account.wishes { settled += try keepingLocal(remote, store.wish(remote.id), now: now) { try store.adopt($0) } }
                store.pendingIds = (store.pendingIds + settled).uniqued
            }
        }
        return try await sync()
    }

    func firstSync(reviewed plan: ReviewPlan, of comparison: ShelfComparison) async throws -> SyncResult {
        store.pendingIds = localIds()
        let merged = try await sync()
        var corrections = 0
        let now = nowMs()
        for id in plan.dropped {
            if let copy = store.copy(id) { try store.put(copy.tombstoned(clock, now: now)); corrections += 1 }
            else if let wish = store.wish(id) { try store.put(wish.tombstoned(clock, now: now)); corrections += 1 }
        }
        for difference in comparison.values {
            guard let side = plan.picks[difference.key] else { continue }
            let value = side == .local ? difference.local : difference.account
            if let copy = store.copy(difference.recordId) {
                let next = copy.edited(clock) { difference.field.apply(value, to: &$0) }
                if next != copy { try store.put(next); corrections += 1 }
            } else if let wish = store.wish(difference.recordId) {
                let next = wish.patched(clock) { difference.field.apply(value, to: &$0) }
                if next != wish { try store.put(next); corrections += 1 }
            }
        }
        return corrections == 0 ? merged : try await sync()
    }

    /// This phone's version of a record the account also knows: its values win whatever the clocks
    /// say, and what only the account has is deleted for every device.
    private func keepingLocal<R: Mergeable>(_ remote: R, _ local: R?, now: Int, adopt: (R) throws -> Void) throws -> [String] {
        guard let local else {
            guard remote.deletedAt == nil else { try adopt(remote); return [] }
            try adopt(remote.tombstoned(clock, now: now))
            return [remote.id]
        }
        let merged = R.merge(local: local, remote: remote)
        try adopt(merged.patched(clock) { next in for field in R.fields { field.copy(local, &next) } })
        return [remote.id]
    }

    private func localIds() -> [String] { store.copies().map(\.id) + store.wishes().map(\.id) }
}
