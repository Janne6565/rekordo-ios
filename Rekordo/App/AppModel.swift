import SwiftUI
import Observation

enum AppTab: Hashable { case library, wishlist, friends, you, search }

enum SessionState: Equatable {
    /// The keychain holds a session and the server has not answered yet.
    case restoring, unreachable, signedOut, signedIn(AccountUser)
}

struct UndoOffer: Identifiable {
    enum Kind { case copy, wish, satisfied }
    let id = UUID()
    var kind: Kind
    var title: String
    var line: String
    var action: String
    var undo: @MainActor () -> Void
}

struct SyncOutcome: Equatable {
    enum Resolution: String { case merged = "MERGED", keptLocal = "KEPT_LOCAL", keptAccount = "KEPT_ACCOUNT", reviewed = "REVIEWED" }
    var resolution: Resolution
    var arrived: Int
    var edits: Int
    var ids: [String]
}

/// What the screens read, kept in step with the store. Every edit goes through here.
@MainActor @Observable
final class AppModel {
    @ObservationIgnored let store: LocalStore
    @ObservationIgnored let clock: DeviceClock
    @ObservationIgnored let engine: SyncEngine

    private(set) var copies: [Copy] = []
    private(set) var releases: [String: Release] = [:]
    private(set) var wishes: [Wish] = []
    private(set) var photos: [String: [Photo]] = [:]
    private(set) var wishPhotos: [String: Photo] = [:]
    private(set) var wishCovers: [String: String] = [:]
    private(set) var gap = CatalogueGap()
    private(set) var lastSyncedAt: Int?
    var librarySort: LibrarySort = .added
    private var librarySortBase: LibrarySort = .added
    var wishSort: WishSort = .newest

    var session: SessionState = .restoring
    /// Set while somebody signing in with records on this phone has not said what should happen to them.
    var firstSyncPending = false
    /// The server could not be read, so the question waits until the app is opened again.
    var firstSyncPostponed = false
    var outcome: SyncOutcome?
    var refusal: UploadRefusal?
    var undo: UndoOffer?
    /// Something worth one sentence, shown over whatever is open.
    var notice: String?

    var tab: AppTab = .library
    var record: RecordRoute?
    var cover: FullScreen?
    var friendsPath: [FriendRoute] = []
    var wishPath: [String] = []
    /// The wish somebody has just found, while they say which copy it is.
    var found: Wish?
    /// Friend requests waiting for an answer.
    var requests = 0
    var youPath: [YouRoute] = []
    /// What the search is asked to show next. Empty starts it over, nil leaves it as it is.
    var searchTerm: String?
    var searchScope: AddDestination = .shelf
    let crate = ScanCrate()

    @ObservationIgnored private var askedBarcodes = Set<String>()
    @ObservationIgnored private var sweeping = false
    @ObservationIgnored private var restoring: Task<Void, Never>?
    @ObservationIgnored private var undoTimer: Task<Void, Never>?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var syncAgain = false
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var firstUnsynced: Date?
    @ObservationIgnored private var themed = Set<String>()

    init(store: LocalStore) {
        self.store = store
        clock = DeviceClock(store: store)
        engine = SyncEngine(store: store, clock: clock)
        (librarySort, librarySortBase) = (store.librarySort, store.librarySortBase)
        wishSort = store.wishlistSort
        lastSyncedAt = store.lastSyncedAt
        reload()
        refreshRefusal()
        store.onLocalWrite = { [weak self] in Task { @MainActor in self?.wroteLocally() } }
    }

    // MARK: Reading

    func reload() {
        copies = store.copies()
        releases = store.releases(copies.compactMap(\.catalogueKey))
        wishes = store.wishes()
        var byCopy: [String: [Photo]] = [:], byWish: [String: Photo] = [:]
        for photo in store.photos() {
            if let id = photo.copyId { byCopy[id, default: []].append(photo) }
            else if let id = photo.wishId, byWish[id] == nil { byWish[id] = photo }
        }
        (photos, wishPhotos, gap) = (byCopy, byWish, store.catalogueGap)
        if wishCovers.isEmpty { wishCovers = store.knownWishCovers }
    }

    func release(_ copy: Copy) -> Release? {
        copy.isManual ? copy.manualRelease : copy.catalogueKey.flatMap { releases[$0] }
    }
    func copy(_ id: String) -> Copy? { copies.first { $0.id == id } }
    func wish(_ id: String) -> Wish? { wishes.first { $0.id == id } }
    var sortedCopies: [Copy] {
        guard librarySort == .rating else { return Ordering.copies(copies, librarySort, release: release) }
        return Ordering.byRating(Ordering.copies(copies, librarySortBase, release: release))
    }
    var sortedWishes: [Wish] { Ordering.wishes(wishes, wishSort) }

    /// The pictures to try for a copy, best first.
    func art(_ copy: Copy, release given: Release? = nil) -> [ArtSource] {
        let own = photos[copy.id]?.first.map { ArtSource.photo($0, store.photoURL($0.id)) }
        let catalogue = (given ?? release(copy))?.coverArtUrl.flatMap(ArtSource.init)
        return switch copy.catalogArt {
        case .preferred: [catalogue, own].compactMap { $0 }
        case .hidden: [own].compactMap { $0 }
        case .auto: [own, catalogue].compactMap { $0 }
        }
    }
    func art(_ wish: Wish) -> [ArtSource] {
        [wishPhotos[wish.id].map { ArtSource.photo($0, store.photoURL($0.id)) }, wishCover(wish).flatMap(ArtSource.init)].compactMap { $0 }
    }
    func wishCover(_ wish: Wish) -> String? { wish.releaseId.flatMap { wishCovers[$0] } ?? wishCovers[wish.albumId] }

    func album(of copy: Copy) -> String? { release(copy)?.albumId ?? copy.albumId }
    func siblings(of copy: Copy) -> [Copy] {
        guard let album = album(of: copy), !ManualID.isManual(album) else { return [] }
        return copies.filter { $0.id != copy.id && self.album(of: $0) == album }
    }
    var ownedAlbums: Set<String> { Set(copies.compactMap(album)) }
    /// By id, or by artist and title: the same record has another id in each catalogue.
    func copies(of album: Album) -> [Copy] {
        let name = album.name
        return copies.filter { self.album(of: $0) == album.albumId || release($0).map { self.name($0.title, $0.artistName) } == name }
    }
    func wish(for album: Album) -> Wish? {
        let name = album.name
        return wishes.first { $0.albumId == album.albumId } ?? wishes.first { self.name($0.title, $0.artistName) == name }
    }
    /// Everything `Shelf.has` needs to answer for a whole discography at once.
    var ownedShelf: Shelf { Shelf(ids: ownedAlbums, names: Set(copies.compactMap(release).map { name($0.title, $0.artistName) })) }
    var wishedShelf: Shelf { Shelf(ids: Set(wishes.map(\.albumId)), names: Set(wishes.map { name($0.title, $0.artistName) })) }
    @ObservationIgnored private var names: [String: String] = [:]
    private func name(_ title: String, _ artist: String) -> String {
        let key = artist + "\0" + title
        if let known = names[key] { return known }
        let name = AlbumResults.name(title, artist)
        names[key] = name
        return name
    }
    func ownedCopy(release id: String) -> Copy? { copies.last { $0.releaseId == id } }

    // MARK: Editing

    private func commit(_ work: () throws -> Void) {
        do { try work() } catch { assertionFailure("\(error)") }
        reload()
    }

    func edit(_ id: String, _ change: (inout Copy) -> Void) {
        guard let copy = store.copy(id) else { return }
        let next = copy.edited(clock, change)
        guard next != copy else { return }
        commit { try store.put(next) }
    }

    /// Settling a notes conflict writes the note even when its words did not change.
    func settleNotes(_ id: String, _ text: String?) {
        guard let copy = store.copy(id) else { return }
        var next = copy.edited(clock) { $0.notes = text }
        next.notesConflict = nil
        next.fieldClocks["notes"] = clock.next()
        commit { try store.put(next) }
    }

    func edit(wish id: String, _ change: (inout Wish) -> Void) {
        guard let wish = store.wish(id) else { return }
        let next = wish.patched(clock, change)
        guard next != wish else { return }
        commit { try store.put(next) }
    }

    func remove(copy: Copy) {
        let release = release(copy), held = photos[copy.id]?.count ?? 0, noted = copy.notes?.trimmed.nilIfEmpty != nil
        let with = held > 0 && noted ? L("remove.withPhotosAndNote", count: held) : held > 0 ? L("remove.withPhotos", count: held) : noted ? L("remove.withNote") : nil
        commit { try store.put(copy.tombstoned(clock, now: nowMs())) }
        offer(.init(kind: .copy, title: L("remove.offShelf"), line: [release?.title.nilIfEmpty, copy.format(in: release).label, with].compactMap { $0 }.joined(separator: " · "),
                    action: L("remove.undo")) { [weak self] in
            guard let self, let gone = store.copy(copy.id, includingDeleted: true) else { return }
            commit { try self.store.put(gone.restored(self.clock)) }
        })
    }

    func remove(wish: Wish) {
        let noted = wish.note?.trimmed.nilIfEmpty != nil, pictured = wishPhotos[wish.id] != nil
        let with = noted && pictured ? L("remove.withYourNoteAndPicture") : noted ? L("remove.withYourNote") : pictured ? L("remove.withYourPicture") : wish.artistName
        commit { try store.put(wish.tombstoned(clock, now: nowMs())) }
        offer(.init(kind: .wish, title: L("remove.offWishlist"), line: [wish.title, with].compactMap(\.nilIfEmpty).joined(separator: " · "), action: L("remove.undo")) { [weak self] in
            self?.restore(wish: wish.id)
        })
    }

    private func restore(wish id: String) {
        guard let gone = store.wish(id, includingDeleted: true) else { return }
        commit { try store.put(gone.restored(clock)) }
    }

    /// A record that lands on the shelf takes itself off the wishlist, and says so.
    /// `found` is the wish it was added from, which is met whatever format or edition it turned out to be.
    private func satisfy(_ copy: Copy, _ release: Release?, found: Wish?) {
        guard let wish = found.flatMap({ store.wish($0.id) }) ?? WishRules.satisfied(by: copy, release, in: store.wishes()) else { return }
        commit { try store.put(wish.tombstoned(clock, now: nowMs())) }
        let since = Date(ms: wish.createdAt).formatted(.dateTime.month(.abbreviated).year().locale(L10n.locale))
        offer(.init(kind: .satisfied, title: L("undo.wishSatisfied"), line: L("undo.wishSince", ["title": wish.title, "since": since]), action: L("undo.keepIt")) { [weak self] in
            self?.restore(wish: wish.id)
        })
    }

    func offer(_ next: UndoOffer) {
        withAnimation(.snappy) { undo = next }
        undoTimer?.cancel()
        undoTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 20 : 7))
            if !Task.isCancelled { withAnimation(.snappy) { self?.undo = nil } }
        }
    }
    func takeUndo() {
        undo?.undo()
        dismissUndo()
    }
    func dismissUndo() {
        undoTimer?.cancel()
        withAnimation(.snappy) { undo = nil }
    }

    func arrange(copies ordered: [Copy]) {
        librarySort = .manual
        store.set("librarySort", LibrarySort.manual.rawValue)
        // One stamp for the whole shelf, so two arrangements never interleave.
        let stamp = clock.next()
        let moved = ordered.enumerated().compactMap { index, copy in copy.sortIndex == index ? nil : store.copy(copy.id)?.edited(clock, stamp: stamp) { $0.sortIndex = index } }
        commit { try store.put(moved) }
    }
    func arrange(wishes ordered: [Wish]) {
        wishSort = .manual
        store.set("wishlistSort", WishSort.manual.rawValue)
        let stamp = clock.next()
        let moved = ordered.enumerated().compactMap { index, wish in wish.sortIndex == index ? nil : store.wish(wish.id)?.patched(clock, stamp: stamp) { $0.sortIndex = index } }
        commit { try store.put(moved) }
    }

    // MARK: Adding

    /// `release` is a pressing, or an album somebody has not chosen a pressing of.
    @discardableResult
    func addCopy(_ release: Release, pressingKnown: Bool = true, format: Format? = nil, found: Wish? = nil) -> Copy {
        var copy = Copy(id: newID(), albumId: release.albumId, releaseId: pressingKnown ? release.id : nil, currency: store.defaultCurrency, createdAt: nowMs())
        if let format, format != release.format { copy.manualFormat = format }
        return land(copy, release, found: found)
    }

    @discardableResult
    func addManual(_ fields: ManualFields, picture: PickedPicture? = nil, found: Wish? = nil) -> Copy {
        var copy = Copy(id: newID(), currency: store.defaultCurrency, createdAt: nowMs())
        (copy.releaseId, copy.albumId) = (ManualID.make(copy.id), ManualID.make(copy.id))
        copy.fill(fields)
        let landed = land(copy, nil, found: found)
        if let picture { addPhoto(picture, copy: landed.id) }
        return landed
    }

    private func land(_ draft: Copy, _ release: Release?, found: Wish? = nil) -> Copy {
        let copy = draft.stamped(clock)
        commit {
            if let release { try store.cache([release]) }
            try store.put(copy)
            store.rememberOrigins([copy.id], .manual)
        }
        if release != nil || found != nil { satisfy(copy, release, found: found) }
        if let release { enrich(release.id) }
        return copy
    }

    /// One entry per release: asking twice updates the wish that is already there.
    @discardableResult
    func addWish(_ release: Release, pressingKnown: Bool, format: Format?, note: String? = nil) -> Wish {
        if release.id != release.albumId || release.coverArtUrl != nil {
            remember(cover: release.coverArtUrl, for: pressingKnown ? [release.id, release.albumId] : [release.albumId])
        }
        if let held = wishes.first(where: { !$0.albumId.isEmpty && $0.albumId == release.albumId }) {
            edit(wish: held.id) { $0.desiredFormat = format; if note != nil { $0.note = note }; if pressingKnown { $0.releaseId = release.id } }
            return wish(held.id) ?? held
        }
        let wish = Wish(id: newID(), albumId: release.albumId, releaseId: pressingKnown ? release.id : nil, title: release.title, artistName: release.artistName,
                        year: release.year, desiredFormat: format, note: note, createdAt: nowMs()).stamped(clock)
        commit { try store.cache([release]); try store.put(wish) }
        return wish
    }

    @discardableResult
    func addManualWish(title: String, artist: String, year: Int?, format: Format?, note: String?, picture: PickedPicture?) -> Wish {
        let id = newID()
        let wish = Wish(id: id, albumId: ManualID.make(id), title: title.trimmed, artistName: artist.trimmed, year: year, desiredFormat: format, note: note, createdAt: nowMs()).stamped(clock)
        commit { try store.put(wish) }
        if let picture { setWishPicture(picture, wish: id) }
        return wish
    }

    /// Saves everything in the crate and returns what it became, so it can be taken back.
    func save(_ scans: [KeptScan]) -> (copyIds: [String], wishIds: [String]) {
        var copyIds: [String] = [], wishIds: [String] = []
        for scan in scans {
            if scan.destination == .shelf {
                let copy: Copy
                if let manual = scan.manual {
                    var fields = manual
                    fields.format = scan.format ?? manual.format
                    copy = addManual(fields, picture: scan.picture)
                } else if let release = scan.release {
                    copy = addCopy(release, format: scan.format)
                } else {
                    var waiting = Copy(id: newID(), currency: store.defaultCurrency, createdAt: nowMs())
                    (waiting.releaseId, waiting.albumId) = (ManualID.make(waiting.id), ManualID.make(waiting.id))
                    (waiting.pendingBarcode, waiting.manualFormat) = (scan.barcode, scan.format)
                    copy = land(waiting, nil)
                }
                copyIds.append(copy.id)
            } else {
                let format = (scan.format ?? scan.manual?.format ?? scan.release?.format).flatMap { Format.wishable.contains($0) ? $0 : nil }
                if let manual = scan.manual {
                    wishIds.append(addManualWish(title: manual.title ?? "", artist: manual.artist ?? "", year: manual.year, format: format, note: nil, picture: scan.picture).id)
                } else if let release = scan.release {
                    wishIds.append(addWish(release, pressingKnown: true, format: format).id)
                } else {
                    let wish = Wish(id: newID(), albumId: "", pendingBarcode: scan.barcode, title: "", artistName: "", desiredFormat: format, createdAt: nowMs()).stamped(clock)
                    commit { try store.put(wish) }
                    wishIds.append(wish.id)
                }
            }
        }
        Task { await sweepScans() }
        return (copyIds, wishIds)
    }

    func unsave(copyIds: [String], wishIds: [String]) {
        let now = nowMs()
        commit {
            try store.put(copyIds.compactMap { store.copy($0)?.tombstoned(clock, now: now) })
            try store.put(wishIds.compactMap { store.wish($0)?.tombstoned(clock, now: now) })
        }
        dismissUndo()
    }

    // MARK: Pictures

    func addPhoto(_ picture: PickedPicture, copy id: String) {
        let photo = Photo(id: newID(), copyId: id, contentType: picture.contentType, byteSize: picture.data.count, sortIndex: photos[id]?.count ?? 0, createdAt: nowMs()).stamped(clock)
        commit { try store.writePhotoBytes(photo.id, picture.data); try store.put(photo) }
    }
    func remove(photo: Photo) {
        commit { try store.put(photo.tombstoned(clock, now: nowMs())); store.deletePhotoBytes(photo.id) }
    }
    /// The picked photo goes first, which is what makes it the picture on the shelf.
    func feature(_ photo: Photo, of copy: Copy) {
        let held = photos[copy.id] ?? []
        let ordered = [photo] + held.filter { $0.id != photo.id }
        commit {
            for (index, item) in ordered.enumerated() where item.sortIndex != index { try store.put(item.patched(clock) { $0.sortIndex = index }) }
        }
        if copy.catalogArt == .preferred { edit(copy.id) { $0.catalogArt = .auto } }
    }
    func setWishPicture(_ picture: PickedPicture?, wish id: String) {
        let previous = wishPhotos[id]
        commit {
            if let picture {
                let photo = Photo(id: newID(), wishId: id, contentType: picture.contentType, byteSize: picture.data.count, createdAt: nowMs()).stamped(clock)
                try store.writePhotoBytes(photo.id, picture.data)
                try store.put(photo)
            }
            if let previous { try store.put(previous.tombstoned(clock, now: nowMs())); store.deletePhotoBytes(previous.id) }
        }
    }

    // MARK: Catalogue

    /// Asks once for the colours of a sleeve, and keeps them.
    func enrich(_ releaseId: String) {
        guard !ManualID.isManual(releaseId), themed.insert(releaseId).inserted, store.release(releaseId)?.coverTheme == nil else { return }
        Task {
            guard let found = try? await Catalogue.release(releaseId) else { themed.remove(releaseId); return }
            guard found.coverTheme != nil else { return }
            try? store.cache([found])
            reload()
        }
    }

    private func remember(cover: String?, for ids: [String]) {
        guard let cover else { return }
        for id in ids { wishCovers[id] = cover }
        store.knownWishCovers = wishCovers
    }

    /// The covers of wishes, kept so the list looks the same without a connection.
    func fetchWishCovers() async {
        let releaseIds = wishes.compactMap(\.releaseId).filter { !ManualID.isManual($0) }.uniqued
        let albumIds = wishes.map(\.albumId).filter { !$0.isEmpty && !ManualID.isManual($0) }.uniqued
        guard !(releaseIds + albumIds).isEmpty else { return }
        var found = store.archivedAlbumCovers.merging(wishCovers) { $1 }
        if let releases = try? await Catalogue.releases(releaseIds) { for r in releases { if let url = r.coverArtUrl { found[r.id] = url } } }
        if let albums = try? await Catalogue.albumCovers(albumIds) { found.merge(albums) { $1 } }
        guard found != wishCovers else { return }
        wishCovers = found
        store.knownWishCovers = found
    }

    // MARK: Session

    func start() {
        restore()
        Task { await sweepScans() }
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                await self?.syncNow()
            }
        })
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await self?.sweepScans()
            }
        })
    }

    func restore() {
        if case .signedIn = session { return }
        restoring?.cancel()
        if session == .unreachable { session = .restoring }
        restoring = Task { [weak self] in
            var delay = 3.0
            while !Task.isCancelled {
                let slow = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(8))
                    if !Task.isCancelled, self?.session == .restoring { self?.session = .unreachable }
                }
                let settled = await self?.settleSession() ?? true
                slow.cancel()
                if settled || Task.isCancelled { return }
                self?.session = .unreachable
                try? await Task.sleep(for: .seconds(delay))
                delay = min(delay * 2, 60)
            }
        }
    }

    private func settleSession() async -> Bool {
        switch await APIClient.shared.restoreSession() {
        case .unreachable: return false
        case .none:
            signedOut()
            return true
        case .restored:
            do {
                signedIn(try await AuthAPI.me())
                return true
            } catch let error as HTTPError where error.isRejection {
                signedOut()
                return true
            } catch { return false }
        }
    }

    var user: AccountUser? { if case .signedIn(let user) = session { user } else { nil } }

    func signedIn(_ user: AccountUser) {
        restoring?.cancel()
        store.alignSyncOrigin(APIClient.base)
        firstSyncPending = !copies.isEmpty && store.syncCursor == 0
        session = .signedIn(user)
        Task { await PushRegistration.shared.sync(store) }
        Task { await syncNow() }
    }

    func signedOut() {
        (session, firstSyncPending, outcome) = (.signedOut, false, nil)
        if SyncEngine.sweepOrphanPhotos(store, clock) > 0 { reload() }
    }

    func signOut() async { await AuthAPI.signOut(); signedOut() }

    /// False when only this phone could be signed out.
    func signOutEverywhere() async -> Bool {
        defer { signedOut() }
        do { try await AuthAPI.signOutEverywhere(); return true } catch { await AuthAPI.signOut(); return false }
    }

    func deleteAccount() async throws {
        try await AuthAPI.deleteAccount()
        signedOut()
        store.syncCursor = 0
    }

    func refreshAccount() async { if user != nil, let me = try? await AuthAPI.me() { session = .signedIn(me) } }
    func firstSyncDone(_ outcome: SyncOutcome?) {
        self.outcome = outcome
        (firstSyncPending, firstSyncPostponed) = (false, false)
        noteSynced()
        reload()
    }
    func adopt(_ user: AccountUser) { if self.user != nil { session = .signedIn(user) } }

    // MARK: Sync

    private var canSync: Bool { user != nil && !firstSyncPending && store.syncEnabled }

    private func wroteLocally() {
        guard canSync else { return }
        let first = firstUnsynced ?? .now
        firstUnsynced = first
        debounce?.cancel()
        let wait = max(0, min(1.5, 5 - Date.now.timeIntervalSince(first)))
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { await self?.syncNow() }
        }
    }

    func syncNow() async {
        guard canSync else { return }
        if let syncing { syncAgain = true; await syncing.value; return }
        let run = Task { [weak self] in
            guard let self else { return }
            repeat {
                syncAgain = false
                debounce?.cancel()
                firstUnsynced = nil
                do {
                    store.alignSyncOrigin(APIClient.base)
                    let result = try await engine.sync()
                    store.catalogueGap = result.gap
                    noteSynced()
                } catch { Log.sync.info("Sync did not finish: \(error)") }
                reload()
                refreshRefusal()
            } while syncAgain && canSync
        }
        syncing = run
        await run.value
        syncing = nil
    }

    func noteSynced() {
        lastSyncedAt = nowMs()
        store.set("lastSyncedAt", String(lastSyncedAt!))
    }

    private func refreshRefusal() {
        let found = store.uploadRefusal
        refusal = found.flatMap { store.setting("photo.upload.refusal.seen") == String($0.at) ? nil : $0 }
    }
    func dismissRefusal() {
        if let refusal { store.set("photo.upload.refusal.seen", String(refusal.at)) }
        refusal = nil
    }

    func sweepScans() async {
        guard !sweeping else { return }
        sweeping = true
        var asked = askedBarcodes
        if await PendingScans.resolve(store, clock, asked: &asked, lookup: Catalogue.barcode) > 0 { reload() }
        askedBarcodes = asked
        sweeping = false
    }

    func phaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            firstSyncPostponed = false
            if session == .unreachable { restore() }
            Task { await syncNow(); await sweepScans() }
        case .background:
            // Whatever was typed last still leaves, even when the app is swiped away.
            guard debounce != nil, firstUnsynced != nil else { return }
            let job = UIApplication.shared.beginBackgroundTask()
            Task { await syncNow(); UIApplication.shared.endBackgroundTask(job) }
        default: break
        }
    }

    // MARK: Going places

    func open(_ url: URL) {
        let link = DeepLink(url)
        switch link {
        case .confirm(let token): cover = .confirmEmail(token)
        case .profile(let handle):
            (cover, record) = (nil, nil)
            tab = .friends
            friendsPath = [FriendRoute(handle: handle)]
        case nil: break
        }
    }

    func show(wish id: String) {
        tab = .wishlist
        wishPath = [id]
    }
    /// Straight to adding the copy. Only a barcode nobody has identified yet still has to be looked up.
    func find(_ wish: Wish) {
        if wish.title.isEmpty, let barcode = wish.pendingBarcode { search(barcode) } else { found = wish }
    }
    /// What is known of the record a wish names: the pressing if one was wished for, otherwise the album.
    func wanted(_ wish: Wish) -> (release: Release, pressingKnown: Bool) {
        if let id = wish.releaseId, var release = store.releases([id])[id] {
            release.coverArtUrl = release.coverArtUrl ?? wishCover(wish)
            return (release, true)
        }
        return (Release(id: wish.albumId, albumId: wish.albumId, title: wish.title, artistName: wish.artistName, year: wish.year, format: .other, coverArtUrl: wishCover(wish), cachedAt: nowMs()), false)
    }
    func sort(copies sort: LibrarySort) {
        if sort == .rating, librarySort != .rating { librarySortBase = librarySort; store.set("librarySortBase", librarySort.rawValue) }
        librarySort = sort
        store.set("librarySort", sort.rawValue)
    }
    func sort(wishes sort: WishSort) { wishSort = sort; store.set("wishlistSort", sort.rawValue) }

    func search(_ term: String = "", for destination: AddDestination = .shelf) {
        (searchTerm, searchScope) = (term, destination)
        tab = .search
    }
}

struct RecordRoute: Identifiable, Equatable {
    var id: String
    /// The shelf as it was when the record was opened, so a swipe goes to the neighbour somebody saw.
    var order: [String] = []
    var editing = false
}

enum FullScreen: Identifiable, Equatable {
    case scanner, review, confirmEmail(String), priming(friend: String?)
    var id: String {
        switch self {
        case .scanner: "scanner"
        case .review: "review"
        case .confirmEmail(let token): "confirm-\(token)"
        case .priming: "priming"
        }
    }
}

struct FriendRoute: Hashable { var handle: String; var wishlist = false; var open: String? }

enum AddDestination: Hashable { case shelf, wishlist }

enum DeepLink: Equatable {
    case confirm(String), profile(String)
    /// `musiccollector://profiles/ada` as well as `https://rekordo.de/profiles/ada`.
    init?(_ url: URL) {
        var parts = url.pathComponents.filter { $0 != "/" }
        if url.scheme == "musiccollector", let host = url.host() { parts.insert(host, at: 0) }
        if let first = parts.first, first.hasPrefix("@"), first.count > 1 { self = .profile(String(first.dropFirst())); return }
        guard parts.count >= 2 else { return nil }
        switch parts[0] {
        case "confirm": self = .confirm(parts[1])
        case "profiles": self = .profile(parts[1])
        default: return nil
        }
    }
}

enum WishRules {
    /// A wish is met by the same album, on the format that was wanted if one was named.
    static func satisfied(by copy: Copy, _ release: Release?, in wishes: [Wish]) -> Wish? {
        guard let album = release?.albumId ?? copy.albumId, !album.isEmpty else { return nil }
        let format = copy.format(in: release)
        return wishes.first { $0.albumId == album && ($0.desiredFormat == nil || $0.desiredFormat == format) }
    }
}

extension Copy {
    mutating func fill(_ fields: ManualFields) {
        (manualTitle, manualArtist, manualYear) = (fields.title?.trimmed.nilIfEmpty, fields.artist?.trimmed.nilIfEmpty, fields.year)
        (manualLabel, manualCatalogNumber, manualFormat) = (fields.label?.trimmed.nilIfEmpty, fields.catalogNumber?.trimmed.nilIfEmpty, fields.format)
    }
}

/// What has been scanned and not saved yet.
@MainActor @Observable
final class ScanCrate {
    var kept: [KeptScan] = []
    var saved: (copyIds: [String], wishIds: [String], scans: [KeptScan])?
    func count(_ destination: AddDestination) -> Int { kept.filter { $0.destination == destination }.count }
}

struct KeptScan: Identifiable, Equatable {
    var id = UUID()
    var barcode: String
    var release: Release?
    var manual: ManualFields?
    var picture: PickedPicture?
    var format: Format?
    var destination: AddDestination
    var secondCopy = false

    var isWaiting: Bool { release == nil && manual == nil }
    var title: String? { release?.title ?? manual?.title }
    var artist: String? { release?.artistName ?? manual?.artist }
}
