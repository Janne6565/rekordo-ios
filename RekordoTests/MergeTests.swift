import Foundation
import Testing
@testable import Rekordo

struct MergeTests {
    /// The contract the web, the earlier app and the server are all held to.
    @Test func everySharedCase() throws {
        let url = try #require(Bundle(for: Counter.self).url(forResource: "merge-fixture", withExtension: "json"))
        let fixture = try #require(JSON.parse(try Data(contentsOf: url)) as? JSONObject)
        let cases = fixture.list("cases")
        #expect(cases.count > 5)
        for entry in cases {
            let name = Comment(rawValue: entry.str("name") ?? "?")
            let local = entry.obj("local").flatMap(Copy.init), remote = entry.obj("remote").flatMap(Copy.init)
            let expected = try #require(entry.obj("expected").flatMap(Copy.init), name)
            func merge(_ a: Copy?, _ b: Copy?) -> Copy { b.map { Copy.merge(local: a, remote: $0) } ?? a! }
            let merged = merge(local, remote)
            #expect(merged == expected, name)
            #expect(merge(remote, local) == expected, name)
            for side in [local, remote].compactMap({ $0 }) { #expect(merge(merged, side) == expected, name) }
        }
    }

    @Test func clockEncodingSortsAsText() throws {
        let a = HLC(wall: 999, counter: 0xf, node: "z"), b = HLC(wall: 1000, counter: 0, node: "a")
        #expect(a.encoded == "000000000000999:000f:z")
        #expect(a.encoded < b.encoded)
        #expect(HLC("000000000000999:000f:no:de")?.node == "no:de")
        #expect(b.ticked(now: 5) == HLC(wall: 1000, counter: 1, node: "a"))
        #expect(HLC(wall: 7, counter: 0xffff, node: "a").ticked(now: 5).encoded > HLC(wall: 7, counter: 0xffff, node: "a").encoded)
    }

    @Test func anEditStampsOnlyWhatChanged() {
        let clock = testClock()
        let copy = makeCopy("a", clock) { $0.notes = "one"; $0.notesConflict = "other" }
        let edited = copy.edited(clock) { $0.rating = 4 }
        #expect(edited.fieldClocks["rating"]! > copy.fieldClocks["rating"]!)
        #expect(edited.fieldClocks["notes"] == copy.fieldClocks["notes"])
        #expect(edited.notesConflict == "other")
        #expect(edited.edited(clock) { $0.notes = "two" }.notesConflict == nil)
        #expect(edited.edited(clock) { $0.rating = 4 } == edited)
    }

    /// On the wire, in the export and beside the other side's answer: a half must never read as a whole.
    @Test func aHalfStarStaysAHalf() throws {
        let copy = makeCopy("a", testClock()) { $0.rating = 4.5 }
        #expect(Copy(json: try #require(JSON.parse(JSON.data(copy.json)) as? JSONObject)) == copy)
        #expect(CSV.library([copy], [:]).contains(",4.5,"))
        #expect(CSV.library([makeCopy("b", testClock()) { $0.rating = 4 }], [:]).contains(",4,"))
        #expect([4, 4.5, 5, 0.5].map(Rating.stars) == ["★★★★☆", "★★★★½", "★★★★★", "½☆☆☆☆"])
    }

    @Test func explicitNullsReachTheServer() throws {
        let json = makeCopy("a", testClock()).json
        #expect(json["rating"] is NSNull)
        #expect(Set(json.keys).isSuperset(of: Copy.fields.map(\.name)))
        #expect(Copy(json: try #require(JSON.parse(JSON.data(json)) as? JSONObject)) == makeCopy("a", testClock()))
    }
}
