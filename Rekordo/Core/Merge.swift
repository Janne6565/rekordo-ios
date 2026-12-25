import Foundation

/// One field that merges on its own clock.
struct MergeField<Record> {
    let name: String
    let copy: (_ from: Record, _ into: inout Record) -> Void
    let same: (Record, Record) -> Bool

    init<Value: Equatable>(_ name: String, _ path: WritableKeyPath<Record, Value>) {
        self.name = name
        copy = { from, into in into[keyPath: path] = from[keyPath: path] }
        same = { $0[keyPath: path] == $1[keyPath: path] }
    }
}

protocol Mergeable: Identifiable where ID == String {
    static var fields: [MergeField<Self>] { get }
    var createdAt: Int { get set }
    var deletedAt: Int? { get set }
    var fieldClocks: FieldClocks { get set }
    /// Runs after the fields are settled, for anything derived from both sides.
    static func finish(_ merged: inout Self, local: Self, remote: Self)
}

extension Mergeable {
    static func finish(_ merged: inout Self, local: Self, remote: Self) {}

    /// Field by field, the later stamp wins. Commutative and idempotent.
    static func merge(local: Self?, remote: Self) -> Self {
        guard let local else { return remote }
        precondition(local.id == remote.id)
        var merged = local
        var clocks: FieldClocks = [:]
        for field in fields {
            let mine = local.fieldClocks[field.name], theirs = remote.fieldClocks[field.name]
            let remoteWins = theirs != nil && (mine == nil || theirs! > mine!)
            if remoteWins { field.copy(remote, &merged) }
            if let clock = remoteWins ? theirs : mine { clocks[field.name] = clock }
        }
        merged.createdAt = min(local.createdAt, remote.createdAt)
        merged.fieldClocks = clocks
        finish(&merged, local: local, remote: remote)
        return merged
    }

    /// Applies an edit and stamps exactly the fields it changed.
    func patched(_ clock: DeviceClock, stamp: String? = nil, _ change: (inout Self) -> Void) -> Self {
        var next = self
        change(&next)
        let changed = Self.fields.filter { !$0.same(self, next) }
        guard !changed.isEmpty else { return self }
        let stamp = stamp ?? clock.next()
        for field in changed { next.fieldClocks[field.name] = stamp }
        return next
    }

    /// Every field stamped at once: a record that has just been made.
    func stamped(_ clock: DeviceClock) -> Self {
        var next = self
        let stamp = clock.next()
        for field in Self.fields { next.fieldClocks[field.name] = stamp }
        return next
    }

    func tombstoned(_ clock: DeviceClock, now: Int = nowMs()) -> Self {
        var next = self
        next.deletedAt = now
        next.fieldClocks["deletedAt"] = clock.next()
        return next
    }

    func restored(_ clock: DeviceClock) -> Self {
        var next = self
        next.deletedAt = nil
        next.fieldClocks["deletedAt"] = clock.next()
        return next
    }

    var lastStampedAt: Int { fieldClocks.values.map { HLC.wall(of: $0) }.max() ?? 0 }
}

extension Copy: Mergeable {
    static let fields: [MergeField<Copy>] = [
        .init("albumId", \.albumId), .init("releaseId", \.releaseId),
        .init("manualTitle", \.manualTitle), .init("manualArtist", \.manualArtist),
        .init("manualYear", \.manualYear), .init("manualLabel", \.manualLabel),
        .init("manualCatalogNumber", \.manualCatalogNumber), .init("manualFormat", \.manualFormat),
        .init("pendingBarcode", \.pendingBarcode), .init("condition", \.condition),
        .init("sleeveCondition", \.sleeveCondition), .init("catalogArt", \.catalogArt),
        .init("pricePaidCents", \.pricePaidCents), .init("currency", \.currency),
        .init("purchasedOn", \.purchasedOn), .init("purchasedAt", \.purchasedAt),
        .init("notes", \.notes), .init("rating", \.rating), .init("hidden", \.hidden),
        .init("sortIndex", \.sortIndex), .init("deletedAt", \.deletedAt),
    ]

    /// Notes are the one field somebody writes prose into, so the losing text is kept beside it.
    static func finish(_ merged: inout Copy, local: Copy, remote: Copy) {
        func meaningful(_ s: String?) -> String? { s?.trimmed.isEmpty == false ? s : nil }
        guard let winning = meaningful(merged.notes) else { merged.notesConflict = nil; return }
        if let loser = [local.notes, remote.notes].compactMap(meaningful).first(where: { $0 != winning }) {
            merged.notesConflict = loser
            return
        }
        // UTF-16 order, so every implementation settles on the same leftover.
        merged.notesConflict = [local.notesConflict, remote.notesConflict].compactMap(meaningful)
            .filter { $0 != winning }.min { $0.utf16.lexicographicallyPrecedes($1.utf16) }
    }

    /// An ordinary edit. Writing new notes settles a pending notes conflict.
    func edited(_ clock: DeviceClock, stamp: String? = nil, _ change: (inout Copy) -> Void) -> Copy {
        var next = patched(clock, stamp: stamp, change)
        if next.notes != notes { next.notesConflict = nil }
        return next
    }
}

extension Wish: Mergeable {
    static let fields: [MergeField<Wish>] = [
        .init("albumId", \.albumId), .init("releaseId", \.releaseId),
        .init("pendingBarcode", \.pendingBarcode), .init("title", \.title),
        .init("artistName", \.artistName), .init("year", \.year),
        .init("desiredFormat", \.desiredFormat), .init("note", \.note),
        .init("sortIndex", \.sortIndex), .init("deletedAt", \.deletedAt),
    ]
}

extension Photo: Mergeable {
    static let fields: [MergeField<Photo>] = [
        .init("copyId", \.copyId), .init("wishId", \.wishId), .init("storageKey", \.storageKey),
        .init("contentType", \.contentType), .init("byteSize", \.byteSize),
        .init("sortIndex", \.sortIndex), .init("deletedAt", \.deletedAt),
    ]
}
