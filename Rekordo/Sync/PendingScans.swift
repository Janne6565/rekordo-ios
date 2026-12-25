import Foundation

/// A barcode scanned without a connection keeps its digits until the catalogue can name it.
enum PendingScans {
    static func pick(_ releases: [Release], _ format: Format?) -> Release? {
        guard let format else { return releases.first }
        return releases.first { $0.format == format } ?? releases.first
    }

    /// `asked` remembers barcodes the catalogue has already answered, so they are not asked again this session.
    @discardableResult
    static func resolve(_ store: LocalStore, _ clock: DeviceClock, asked: inout Set<String>, lookup: (String) async throws -> [Release]) async -> Int {
        let pending = store.pendingScans()
        let barcodes = (pending.copies.compactMap(\.pendingBarcode) + pending.wishes.compactMap(\.pendingBarcode)).uniqued.filter { !asked.contains($0) }
        var found: [String: [Release]] = [:]
        for barcode in barcodes {
            guard let releases = try? await lookup(barcode) else { continue }
            asked.insert(barcode)
            if !releases.isEmpty { found[barcode] = releases }
        }
        guard !found.isEmpty else { return 0 }
        try? store.cache(found.values.flatMap { $0 })
        var named = 0
        // Read again after the wait: a copy may have been named by hand or removed meanwhile.
        for copy in store.pendingScans().copies {
            guard let release = copy.pendingBarcode.flatMap({ found[$0] }).flatMap({ pick($0, copy.manualFormat) }) else { continue }
            try? store.put(copy.edited(clock) { $0.albumId = release.albumId; $0.releaseId = release.id; $0.pendingBarcode = nil })
            named += 1
        }
        for wish in store.pendingScans().wishes {
            guard let release = wish.pendingBarcode.flatMap({ found[$0] }).flatMap({ pick($0, wish.desiredFormat) }) else { continue }
            try? store.put(wish.patched(clock) {
                $0.albumId = release.albumId; $0.releaseId = release.id; $0.pendingBarcode = nil
                $0.title = release.title; $0.artistName = release.artistName; $0.year = release.year
            })
            named += 1
        }
        return named
    }
}
