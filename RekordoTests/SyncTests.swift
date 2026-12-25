import Foundation
import Testing
@testable import Rekordo

struct SyncTests {
    private struct Phone { let store: LocalStore; let clock: DeviceClock; let engine: SyncEngine }
    private func phone(_ server: FakeServer, _ node: String, at start: Int = 1_000) throws -> Phone {
        let store = try temporaryStore(), clock = testClock(node, at: start)
        return Phone(store: store, clock: clock, engine: SyncEngine(store: store, clock: clock, transport: server))
    }

    @Test func twoPhonesSettleOnTheSameShelf() async throws {
        let server = FakeServer()
        await server.seed(catalogue: ["a", "b", "c"].map { makeRelease($0) })
        let one = try phone(server, "one"), two = try phone(server, "two", at: 5_000)
        for id in ["a", "b", "c"] { try one.store.put(makeCopy(id, one.clock)) }
        _ = try await one.engine.sync()
        let arrived = try await two.engine.sync()
        #expect(arrived.pulled == 3)
        #expect(arrived.gap == CatalogueGap())
        #expect(two.store.release("musicbrainz:release-a")?.title == "Title a")
        // Different fields of one record, edited apart, both survive.
        try two.store.put(two.store.copy("a")!.edited(two.clock) { $0.rating = 5 })
        try one.store.put(one.store.copy("a")!.edited(one.clock) { $0.notes = "first press" })
        try one.store.put(one.store.copy("b")!.tombstoned(one.clock))
        for phone in [one, two, one, two] { _ = try await phone.engine.sync() }
        #expect(one.store.copy("a") == two.store.copy("a"))
        #expect(one.store.copy("a")?.rating == 5)
        #expect(two.store.copy("a")?.notes == "first press")
        #expect(two.store.copies().map(\.id).sorted() == ["a", "c"])
        #expect(one.store.pendingIds.isEmpty && two.store.pendingIds.isEmpty)
    }

    @Test func anEditDuringThePushIsNotLost() async throws {
        let server = FakeServer()
        let me = try phone(server, "me")
        try me.store.put(makeCopy("a", me.clock))
        await server.set(duringPush: {
            if me.store.copy("a")?.rating == nil { try? me.store.put(me.store.copy("a")!.edited(me.clock) { $0.rating = 3 }) }
        })
        _ = try await me.engine.sync()
        #expect(me.store.copy("a")?.rating == 3)
        #expect(me.store.pendingIds == ["a"])
        _ = try await me.engine.sync()
        #expect(await server.copies["a"]?.rating == 3)
        #expect(me.store.pendingIds.isEmpty)
    }

    @Test func offlineKeepsEverythingPending() async throws {
        let server = FakeServer()
        await server.set(offline: true)
        let me = try phone(server, "me")
        try me.store.put(makeCopy("a", me.clock))
        await #expect(throws: (any Error).self) { try await me.engine.sync() }
        #expect(me.store.pendingIds == ["a"])
    }

    @Test func photosTravelAndRefusalsAreRemembered() async throws {
        let server = FakeServer()
        let one = try phone(server, "one"), two = try phone(server, "two")
        try one.store.put(makeCopy("a", one.clock))
        try one.store.put(Photo(id: "p", copyId: "a", createdAt: 5).stamped(one.clock))
        try one.store.writePhotoBytes("p", Data([9, 9]))
        await server.set(uploadStatus: 507)
        _ = try await one.engine.sync()
        #expect(one.store.uploadRefusal?.reason == .full)
        #expect(one.store.pendingIds == ["p"])
        await server.set(uploadStatus: nil)
        _ = try await one.engine.sync()
        #expect(one.store.uploadRefusal == nil)
        _ = try await two.engine.sync()
        #expect(try Data(contentsOf: two.store.photoURL("p")) == Data([9, 9]))
        try two.store.put(two.store.photo("p")!.tombstoned(two.clock, now: 6))
        _ = try await two.engine.sync()
        _ = try await one.engine.sync()
        #expect(!one.store.hasPhotoBytes("p"))
    }

    @Test func aPhotoOutlivesItsCopyOnlyForTheUndo() throws {
        let store = try temporaryStore(), clock = testClock()
        try store.put(makeCopy("a", clock).tombstoned(clock, now: 1_000))
        try store.put(Photo(id: "p", copyId: "a", createdAt: 5).stamped(clock))
        #expect(SyncEngine.sweepOrphanPhotos(store, clock, now: 60_000) == 0)
        #expect(SyncEngine.sweepOrphanPhotos(store, clock, now: 1_000 + 120_000) == 1)
        #expect(store.photos().isEmpty)
    }

    @Test func aScanIsNamedLater() async throws {
        let store = try temporaryStore(), clock = testClock()
        try store.put(makeCopy("a", clock) { $0.pendingBarcode = "4001617288320"; $0.releaseId = "local:a"; $0.albumId = "local:a"; $0.manualFormat = .cd })
        var asked = Set<String>()
        let named = await PendingScans.resolve(store, clock, asked: &asked) { _ in [makeRelease("x"), makeRelease("y", format: .cd)] }
        #expect(named == 1)
        #expect(store.copy("a")?.releaseId == "musicbrainz:release-y")
        #expect(store.copy("a")?.pendingBarcode == nil)
        #expect(store.release("musicbrainz:release-y") != nil)
    }

    // MARK: Signing in on a phone that already has a shelf

    /// `same` is on both sides with different ratings, the account's being newer.
    private func apart() async throws -> (FakeServer, Phone) {
        let server = FakeServer()
        let me = try phone(server, "me"), other = testClock("other", at: 9_000)
        let same = makeCopy("same", me.clock) { $0.rating = 2 }
        try me.store.put([same, makeCopy("mine", me.clock)])
        try me.store.put(makeWish("wish", me.clock))
        await server.seed(copies: [same.edited(other) { $0.rating = 5 }, makeCopy("theirs", other)])
        return (server, me)
    }

    @Test func comparingChangesNothing() async throws {
        let (_, me) = try await apart()
        let result = try await me.engine.compare()
        #expect(result.outcome == .conflict)
        #expect(result.onlyLocal.map(\.id).sorted() == ["mine", "wish"])
        #expect(result.onlyAccount.map(\.id) == ["theirs"])
        #expect(result.values.map(\.key) == ["same:rating"])
        #expect(result.values.first?.winner == .account)
        #expect((result.mergedCopies, result.mergedWishes, result.differences) == (3, 1, 4))
        #expect(me.store.syncCursor == 0 && me.store.copies().count == 2)
    }

    @Test func keepBoth() async throws {
        let (server, me) = try await apart()
        _ = try await me.engine.firstSync(.merge)
        #expect(me.store.copies().map(\.id).sorted() == ["mine", "same", "theirs"])
        #expect(me.store.copy("same")?.rating == 5)
        #expect(await server.copies["mine"] != nil)
        #expect(await server.wishes["wish"] != nil)
    }

    @Test func keepTheAccountDropsOnlyWhatItSaysItDrops() async throws {
        let (server, me) = try await apart()
        _ = try await me.engine.firstSync(.keepAccount)
        #expect(me.store.copies().map(\.id).sorted() == ["same", "theirs"])
        #expect(me.store.copy("same")?.rating == 5)
        #expect(me.store.wishes().isEmpty)
        #expect(await server.copies.values.allSatisfy { $0.deletedAt == nil })
        #expect(await server.copies["mine"] == nil)
    }

    @Test func keepThisPhoneReplacesTheAccount() async throws {
        let (server, me) = try await apart()
        _ = try await me.engine.firstSync(.keepLocal)
        #expect(me.store.copies().map(\.id).sorted() == ["mine", "same"])
        #expect(me.store.copy("same")?.rating == 2)
        #expect(await server.copies["same"]?.rating == 2)
        #expect(await server.copies["theirs"]?.deletedAt != nil)
        #expect(await server.copies["mine"]?.deletedAt == nil)
    }

    @Test func aFailedChoiceChangesNothing() async throws {
        let (server, me) = try await apart()
        await server.set(offline: true)
        for strategy in [FirstSyncStrategy.keepAccount, .keepLocal] {
            await #expect(throws: (any Error).self) { try await me.engine.firstSync(strategy) }
            #expect(me.store.copies().count == 2 && me.store.wishes().count == 1)
        }
    }

    @Test func decidingEach() async throws {
        let (server, me) = try await apart()
        let comparison = try await me.engine.compare()
        let plan = ReviewPlan(picks: ["same:rating": .local], dropped: ["theirs"])
        #expect(comparison.decided(plan) == 2)
        #expect(comparison.reviewed(plan, wishes: false) == 2)
        _ = try await me.engine.firstSync(reviewed: plan, of: comparison)
        #expect(await server.copies["same"]?.rating == 2)
        #expect(await server.copies["theirs"]?.deletedAt != nil)
        #expect(await server.copies["mine"] != nil)
    }
}
