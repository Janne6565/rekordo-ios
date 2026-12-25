import Foundation

struct RecordGroup: Identifiable, Equatable { var album: Album; var editions: [Album]; var id: String { album.albumId } }

/// Search answers with deluxe editions folded under their record, and singles kept apart.
struct AlbumResults: Equatable {
    var records: [RecordGroup] = []
    var singles: [Album] = []

    init() {}
    init(_ albums: [Album]) {
        singles = albums.filter { Self.isSingleOrEp($0.title) }
        records = Self.fold(albums.filter { !Self.isSingleOrEp($0.title) })
    }

    private static func fold(_ albums: [Album]) -> [RecordGroup] {
        func key(_ album: Album, _ title: String) -> String { normal(album.artistName) + "\0" + title }
        var byTitle: [String: Album] = [:]
        for album in albums where byTitle[key(album, normal(album.title))] == nil { byTitle[key(album, normal(album.title))] = album }
        var groups: [String: RecordGroup] = [:], order: [String] = []
        for album in albums {
            let parent = byTitle[key(album, normal(withoutSuffix(album.title)))]
            let head = parent ?? album, at = key(head, normal(head.title))
            if groups[at] == nil { groups[at] = RecordGroup(album: head, editions: []); order.append(at) }
            if let parent, parent != album { groups[at]?.editions.append(album) }
        }
        return order.compactMap { groups[$0] }
    }

    private static let suffix = /[(\[]([^)\]]+)[)\]]\s*$/
    static func isSingleOrEp(_ title: String) -> Bool { title.contains(/\s[-–]\s(single|ep)\s*$/.ignoresCase()) || title.trimmed.contains(/\sEP$/) }
    static func editionLabel(_ album: Album) -> String { album.title.firstMatch(of: suffix).map { String($0.1).trimmed }?.nilIfEmpty ?? album.title }
    private static func withoutSuffix(_ title: String) -> String { title.replacing(suffix, with: "") }
    /// The record whatever the catalogue calls it: "USB - EP" and "USB" are one, "Daughter (2)" is Discogs counting.
    static func name(_ title: String, _ artist: String) -> String {
        normal(artist.replacing(/\s\(\d+\)$/, with: "")) + "\0" + normal(title.replacing(/\s[-–]\s(single|ep)\s*$/.ignoresCase(), with: ""))
    }
    private static func normal(_ text: String) -> String {
        // Letters of every alphabet count, so two records in the same script are not taken for one.
        let quotes: Set<Character> = ["‘", "’", "“", "”"]
        return String(text.lowercased().map { quotes.contains($0) ? "'" : $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " }).split(separator: " ").joined(separator: " ")
    }
}

extension Album {
    var name: String { AlbumResults.name(title, artistName) }
    /// An album nobody has chosen a pressing of yet.
    var asRelease: Release {
        Release(id: albumId, albumId: albumId, title: title, artistName: artistName, year: year, format: .other, coverArtUrl: coverUrl(points: 300), cachedAt: nowMs())
    }
}

struct Shelf: Equatable {
    var ids: Set<String>, names: Set<String>
    func has(_ album: Album) -> Bool { ids.contains(album.albumId) || names.contains(album.name) }
}

enum Pressings {
    static func first(_ list: [Release], _ format: Format?) -> Release? { list.first { format != nil && $0.format == format } ?? list.first }
    /// Oldest first, undated last.
    static func ordered(_ list: [Release], _ format: Format?) -> [Release] {
        list.filter { format == nil || format == .other || $0.format == format }.enumerated().sorted { a, b in
            let (x, y) = (a.element.year ?? .max, b.element.year ?? .max)
            if x != y { return x < y }
            let (c, d) = (a.element.country ?? "", b.element.country ?? "")
            return c == d ? a.offset < b.offset : c.localizedCompare(d) == .orderedAscending
        }.map(\.element)
    }
}
