import Foundation

enum CSV {
    static func write(_ rows: [[String]]) -> String {
        rows.map { $0.map(quote).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
    private static func quote(_ value: String) -> String {
        value.contains { $0 == "\"" || $0 == "," || $0.isNewline } ? "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"" : value
    }

    static let columns = ["releaseId", "albumId", "title", "artist", "year", "format", "label", "catalogNumber", "country", "mediaCondition",
                          "sleeveCondition", "pricePaid", "currency", "purchasedOn", "purchasedAt", "rating", "notes"]

    static func library(_ copies: [Copy], _ releases: [String: Release]) -> String {
        write([columns] + copies.map { c in
            let r = c.isManual ? c.manualRelease : c.catalogueKey.flatMap { releases[$0] }
            return [c.releaseId ?? "", c.albumId ?? "", r?.title ?? "", r?.artistName ?? "", r?.year.map(String.init) ?? "", c.format(in: r).rawValue,
                    r?.label ?? "", r?.catalogNumber ?? "", r?.country ?? "", c.condition?.rawValue ?? "", c.sleeveCondition?.rawValue ?? "",
                    Money.input(c.pricePaidCents), c.currency, c.purchasedOn ?? "", c.purchasedAt ?? "", c.rating.map(Rating.plain) ?? "", c.notes ?? ""]
        })
    }

    static func wishlist(_ wishes: [Wish]) -> String {
        let ordered = Ordering.wishes(wishes, wishes.contains { $0.sortIndex != nil } ? .manual : .newest)
        return write([["albumId", "title", "artist", "year", "desiredFormat", "note", "addedAt"]] + ordered.map {
            [$0.albumId, $0.title, $0.artistName, $0.year.map(String.init) ?? "", $0.desiredFormat?.rawValue ?? "ANY", $0.note ?? "",
             Date(ms: $0.createdAt).formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))]
        })
    }
}

enum Ordering {
    /// Best first, unrated last. Equal ratings stay in the order they came in, so nothing moves that need not.
    static func byRating(_ copies: [Copy]) -> [Copy] {
        copies.enumerated().sorted { a, b in
            let x = a.element.rating ?? 0, y = b.element.rating ?? 0
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }

    static func copies(_ copies: [Copy], _ sort: LibrarySort, release: (Copy) -> Release?) -> [Copy] {
        func byAge(_ a: Copy, _ b: Copy) -> Bool { a.createdAt > b.createdAt }
        switch sort {
        case .added: return copies.sorted(by: byAge)
        case .rating: return byRating(copies.sorted(by: byAge))
        case .manual:
            return copies.sorted { a, b in
                switch (a.sortIndex, b.sortIndex) {
                case (nil, nil): byAge(a, b)
                case (nil, _): false
                case (_, nil): true
                case (let x?, let y?): x == y ? byAge(a, b) : x < y
                }
            }
        case .artist:
            let names = Dictionary(uniqueKeysWithValues: copies.map { ($0.id, release($0)?.artistName ?? "") })
            return copies.sorted { a, b in
                let order = names[a.id]!.localizedStandardCompare(names[b.id]!)
                return order == .orderedSame ? byAge(a, b) : order == .orderedAscending
            }
        case .year:
            let years = Dictionary(uniqueKeysWithValues: copies.map { ($0.id, release($0)?.year) })
            return copies.sorted { a, b in
                switch (years[a.id]!, years[b.id]!) {
                case (nil, nil): byAge(a, b)
                case (nil, _): false
                case (_, nil): true
                case (let x?, let y?): x == y ? byAge(a, b) : x > y
                }
            }
        }
    }

    static func wishes(_ wishes: [Wish], _ sort: WishSort) -> [Wish] {
        func byTitle(_ a: Wish, _ b: Wish) -> Bool {
            let order = a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? a.createdAt < b.createdAt : order == .orderedAscending
        }
        switch sort {
        case .newest: return wishes.sorted { $0.createdAt > $1.createdAt }
        case .oldest: return wishes.sorted { $0.createdAt < $1.createdAt }
        case .title: return wishes.sorted(by: byTitle)
        case .artist:
            return wishes.sorted { a, b in
                let order = a.artistName.localizedStandardCompare(b.artistName)
                return order == .orderedSame ? byTitle(a, b) : order == .orderedAscending
            }
        case .manual:
            // A wish nobody has placed yet goes on top, where a new one is expected.
            return wishes.sorted { a, b in
                switch (a.sortIndex, b.sortIndex) {
                case (nil, nil): a.createdAt > b.createdAt
                case (nil, _): true
                case (_, nil): false
                case (let x?, let y?): x == y ? a.createdAt > b.createdAt : x < y
                }
            }
        }
    }
}

/// A `.mc` file: a plain ZIP holding everything, readable by the web app's import.
enum McArchive {
    static func build(store: LocalStore, exportedAt: Date = .now, albumCovers: [String: String]) throws -> URL {
        let copies = store.copies(), wishes = store.wishes(), photos = store.photos()
        let releases = store.releases(copies.compactMap(\.catalogueKey))
        let manifest: JSONObject = [
            "formatVersion": 1, "app": "music-collector",
            "exportedAt": exportedAt.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)),
            "copies": copies.map(\.json), "releases": releases.values.sorted { $0.id < $1.id }.map(\.json), "wishes": wishes.map(\.json),
            "photos": photos.map(\.json), "albumCovers": albumCovers,
        ]
        let url = FileManager.default.temporaryDirectory.appending(path: fileName("rekordo", "mc", exportedAt))
        let zip = try ZipWriter(url: url, date: exportedAt)
        try zip.add("collection.json", JSON.data(manifest, pretty: true) + Data("\n".utf8))
        try zip.add("collection.csv", Data(CSV.library(copies, releases).utf8))
        try zip.add("wishlist.csv", Data(CSV.wishlist(wishes).utf8))
        for photo in photos {
            guard let bytes = try? Data(contentsOf: store.photoURL(photo.id)) else { continue }
            try zip.add("photos/\(photo.id).\(fileExtension(photo.contentType))", bytes)
        }
        try zip.finish()
        return url
    }

    static func fileName(_ stem: String, _ ext: String, _ date: Date = .now) -> String { "\(stem)-\(date.formatted(.iso8601.year().month().day())).\(ext)" }

    private static func fileExtension(_ type: String) -> String {
        let kind = type.split(separator: ";").first.map { String($0).trimmed.lowercased() } ?? ""
        return ["image/jpeg": "jpg", "image/jpg": "jpg", "image/png": "png", "image/webp": "webp", "image/heic": "heic",
                "image/heif": "heif", "image/avif": "avif", "image/gif": "gif"][kind] ?? "bin"
    }
}

/// Stored entries only, written straight to disk so a shelf full of photos does not sit in memory.
final class ZipWriter {
    private let handle: FileHandle
    private let dosDate: UInt16
    private let dosTime: UInt16
    private var directory = Data()
    private var offset: UInt32 = 0
    private var entries: UInt16 = 0

    init(url: URL, date: Date) throws {
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        dosDate = UInt16(max(0, c.year! - 1980) << 9 | c.month! << 5 | c.day!)
        dosTime = UInt16(c.hour! << 11 | c.minute! << 5 | c.second! / 2)
    }

    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    static func crc(_ data: Data) -> UInt32 { ~data.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xff)] ^ ($0 >> 8) } }

    func add(_ path: String, _ bytes: Data) throws {
        let name = Data(path.utf8), size = UInt32(bytes.count)
        // Version 2.0, UTF-8 names, method 0 (stored).
        var shared = Data()
        shared.le(UInt16(20)); shared.le(UInt16(0x0800)); shared.le(UInt16(0)); shared.le(dosTime); shared.le(dosDate)
        shared.le(Self.crc(bytes)); shared.le(size); shared.le(size); shared.le(UInt16(name.count)); shared.le(UInt16(0))
        var local = Data()
        local.le(UInt32(0x0403_4b50)); local.append(shared); local.append(name)
        directory.le(UInt32(0x0201_4b50)); directory.le(UInt16(20)); directory.append(shared)
        directory.le(UInt16(0)); directory.le(UInt16(0)); directory.le(UInt16(0)); directory.le(UInt32(0)); directory.le(offset)
        directory.append(name)
        try handle.write(contentsOf: local)
        try handle.write(contentsOf: bytes)
        offset += UInt32(local.count) + size
        entries += 1
    }

    func finish() throws {
        var end = directory
        end.le(UInt32(0x0605_4b50)); end.le(UInt16(0)); end.le(UInt16(0)); end.le(entries); end.le(entries)
        end.le(UInt32(directory.count)); end.le(offset); end.le(UInt16(0))
        try handle.write(contentsOf: end)
        try handle.close()
    }
}

private extension Data {
    mutating func le<T: FixedWidthInteger>(_ value: T) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}
