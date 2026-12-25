import Foundation

enum Format: String, CaseIterable, Codable, Identifiable {
    case vinyl = "VINYL", cd = "CD", cassette = "CASSETTE", digital = "DIGITAL", other = "OTHER"
    var id: String { rawValue }
    /// What somebody can pick. `other` only ever arrives from the catalogue.
    static let choosable: [Format] = [.vinyl, .cd, .cassette, .digital]
    static let wishable: [Format] = [.vinyl, .cd, .cassette]
    init(lenient raw: String?) { self = Format(rawValue: raw ?? "") ?? .other }
    var label: String { L("format.\(rawValue.lowercased())") }
}

enum Condition: String, CaseIterable, Identifiable {
    case m = "M", nm = "NM", vgPlus = "VG_PLUS", vg = "VG", gPlus = "G_PLUS", g = "G", f = "F", p = "P"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .m: "Mint"
        case .nm: "Near Mint"
        case .vgPlus: "Very Good Plus"
        case .vg: "Very Good"
        case .gPlus: "Good Plus"
        case .g: "Good"
        case .f: "Fair"
        case .p: "Poor"
        }
    }
    var short: String { rawValue.replacingOccurrences(of: "_PLUS", with: "+") }
}

/// Which image stands for a copy when both a photo and catalogue art exist.
enum CatalogArt: String { case auto = "AUTO", preferred = "PREFERRED", hidden = "HIDDEN" }

struct CoverTheme: Equatable, Hashable {
    var dominantColor: String
    var accentColor: String
    var lightness: Double
    var dark: Bool
}

struct Release: Identifiable, Equatable, Hashable {
    var id: String
    var albumId: String
    var title: String
    var artistName: String
    var year: Int?
    var format: Format
    var label: String?
    var catalogNumber: String?
    var country: String?
    var barcode: String?
    var releaseDate: String?
    var trackCount: Int?
    var discCount: Int?
    var coverArtUrl: String?
    var coverTheme: CoverTheme?
    var cachedAt: Int

    /// Label, number and country: what tells two pressings apart.
    var disambiguation: String {
        [label, catalogNumber, country].compactMap { $0?.trimmed.nilIfEmpty }.joined(separator: " · ")
    }
}

struct Artist: Identifiable, Equatable, Hashable {
    var mbid: String
    var name: String
    var disambiguation: String = ""
    var type: String?
    var country: String?
    var beganIn: String?
    var endedIn: String?
    var id: String { mbid }
    var subtitle: String {
        let years = beganIn.map { "\($0.prefix(4))–\(endedIn.map { String($0.prefix(4)) } ?? "")" }
        let known = [type, country, years].compactMap { $0?.trimmed.nilIfEmpty }.joined(separator: " · ")
        return known.nilIfEmpty ?? disambiguation
    }
}

struct Album: Identifiable, Equatable, Hashable {
    var albumId: String
    var title: String
    var artistName: String
    var year: Int?
    var primaryType: String?
    var coverArtUrl: String?
    var coverArtTemplate: String?
    var id: String { albumId }

    func coverUrl(points: Double, scale: Double = 3) -> String? {
        guard let template = coverArtTemplate?.nilIfEmpty else { return coverArtUrl }
        let size = String(Int((points * scale).rounded()))
        return template.replacingOccurrences(of: "{w}", with: size).replacingOccurrences(of: "{h}", with: size)
    }
}

typealias FieldClocks = [String: String]

struct Copy: Identifiable, Equatable, Hashable {
    var id: String
    var albumId: String?
    var releaseId: String?
    var manualTitle: String?
    var manualArtist: String?
    var manualYear: Int?
    var manualLabel: String?
    var manualCatalogNumber: String?
    var manualFormat: Format?
    var pendingBarcode: String?
    var condition: Condition?
    var sleeveCondition: Condition?
    var catalogArt: CatalogArt = .auto
    var pricePaidCents: Int?
    var currency: String = "EUR"
    var purchasedOn: String?
    var purchasedAt: String?
    var notes: String?
    var notesConflict: String?
    /// Half a star to five, in halves.
    var rating: Double?
    var hidden: Bool = false
    var sortIndex: Int?
    var createdAt: Int
    var deletedAt: Int?
    var fieldClocks: FieldClocks = [:]

    /// The id this copy is looked up by in the local catalogue: its pressing, or its album.
    var catalogueKey: String? { releaseId ?? albumId }
    var isManual: Bool { releaseId.map(ManualID.isManual) ?? false }
    func format(in release: Release?) -> Format { manualFormat ?? release?.format ?? .other }
}

struct Wish: Identifiable, Equatable, Hashable {
    var id: String
    var albumId: String
    var releaseId: String?
    var pendingBarcode: String?
    var title: String
    var artistName: String
    var year: Int?
    var desiredFormat: Format?
    var note: String?
    var sortIndex: Int?
    var createdAt: Int
    var deletedAt: Int?
    var fieldClocks: FieldClocks = [:]
}

struct Photo: Identifiable, Equatable, Hashable {
    var id: String
    var copyId: String?
    var wishId: String?
    var storageKey: String?
    var contentType: String = "image/jpeg"
    var byteSize: Int = 0
    var sortIndex: Int = 0
    var createdAt: Int
    var deletedAt: Int?
    var fieldClocks: FieldClocks = [:]
}

/// A hand-entered copy is its own release: `local:<copy id>`.
enum ManualID {
    static let prefix = "local:"
    static func make(_ copyId: String) -> String { prefix + copyId }
    static func isManual(_ id: String) -> Bool { id.hasPrefix(prefix) }
    static func copyId(_ id: String) -> String? { isManual(id) ? String(id.dropFirst(prefix.count)) : nil }
}

struct ManualFields: Equatable, Hashable {
    var title: String?
    var artist: String?
    var year: Int?
    var label: String?
    var catalogNumber: String?
    var format: Format?
}

extension Copy {
    /// The release a hand-entered (or not yet identified) copy describes by itself.
    var manualRelease: Release {
        Release(id: ManualID.make(id), albumId: ManualID.make(id),
                title: manualTitle ?? pendingBarcode.map(Barcode.format) ?? "",
                artistName: manualArtist ?? "", year: manualYear, format: manualFormat ?? .other,
                label: manualLabel, catalogNumber: manualCatalogNumber,
                releaseDate: manualYear.map(String.init), cachedAt: createdAt)
    }
}

enum Barcode {
    static func isValid(_ value: String) -> Bool {
        let digits = value.trimmed
        return (8...14).contains(digits.count) && digits.allSatisfy { $0.isASCII && $0.isNumber }
    }
    static func format(_ barcode: String) -> String {
        let d = Array(barcode.trimmed)
        func part(_ a: Int, _ b: Int) -> String { String(d[a..<b]) }
        if d.count == 13 { return "\(part(0, 1)) \(part(1, 7)) \(part(7, 13))" }
        if d.count == 12 { return "\(part(0, 1)) \(part(1, 6)) \(part(6, 11)) \(part(11, 12))" }
        return String(d)
    }
}

enum Rating {
    /// The first press on a star gives all of it, the second half, and the third takes the rating off.
    /// Only a star that was also pressed just before is cleared: a stored 4.5 goes to 5 first.
    static func pressed(_ star: Int, _ rating: Double?, last: Int?) -> Double? {
        let whole = Double(star), half = whole - 0.5
        if rating == whole { return half }
        return rating == half && last == star ? nil : whole
    }
    /// How much of a star is lit: 0, 0.5 or 1.
    static func fill(_ star: Int, _ rating: Double?) -> Double {
        let given = (min(5, max(0, rating ?? 0)) * 2).rounded() / 2
        return min(1, max(0, given - Double(star - 1)))
    }
    /// "4,5" where that is how it is written.
    static func spoken(_ rating: Double) -> String { rating.formatted(.number.precision(.fractionLength(0...1)).locale(L10n.locale)) }
    /// "★★★★½", the half written out, so that 4.5 cannot be mistaken for 4 or 5.
    static func stars(_ rating: Double) -> String {
        let halves = Int((min(5, max(0, rating)) * 2).rounded())
        return String(repeating: "★", count: halves / 2) + (halves.isMultiple(of: 2) ? "" : "½") + String(repeating: "☆", count: (10 - halves) / 2)
    }
    /// "4" or "4.5", the way the web app writes it into a file.
    static func plain(_ rating: Double) -> String { Int(exactly: rating).map(String.init) ?? String(rating) }
}

enum Money {
    static func parse(_ input: String) -> Int? {
        var cleaned = input.trimmed.filter { ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," || $0 == "-" }
        if let comma = cleaned.firstIndex(of: ",") { cleaned.replaceSubrange(comma...comma, with: ".") }
        // parseFloat semantics: read the longest numeric prefix.
        var prefix = "", dot = false
        for (i, c) in cleaned.enumerated() {
            if c == "-" { if i == 0 { prefix.append(c); continue } else { break } }
            if c == "." { if dot { break }; dot = true }
            if c == "," { break }
            prefix.append(c)
        }
        guard let value = Double(prefix.hasSuffix(".") ? String(prefix.dropLast()) : prefix), value >= 0 else { return nil }
        return Int((value * 100).rounded())
    }
    static func input(_ cents: Int?) -> String {
        cents.map { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), Double($0) / 100) } ?? ""
    }
    static func display(_ cents: Int, _ currency: String, fraction: Bool = false) -> String {
        (Double(cents) / 100).formatted(.currency(code: currency)
            .precision(.fractionLength(fraction && cents % 100 != 0 ? 2 : 0)).locale(L10n.locale))
    }
}

enum Currency: String, CaseIterable, Identifiable {
    case eur = "EUR", usd = "USD", gbp = "GBP", chf = "CHF", jpy = "JPY"
    var id: String { rawValue }
    var symbol: String { ["EUR": "€", "USD": "$", "GBP": "£", "CHF": "CHF", "JPY": "¥"][rawValue]! }
    static func chip(_ code: String) -> String {
        guard let c = Currency(rawValue: code), c.symbol != code else { return code }
        return "\(code) \(c.symbol)"
    }
}

struct CurrencySpend: Equatable, Identifiable {
    var currency: String
    var totalCents: Int
    var copies: Int
    var id: String { currency }
    /// Totals are never converted: one line for each currency anything was paid in.
    static func of(_ copies: [Copy]) -> [CurrencySpend] {
        var totals: [String: CurrencySpend] = [:]
        for copy in copies {
            guard let paid = copy.pricePaidCents else { continue }
            let code = copy.currency.isEmpty ? "EUR" : copy.currency
            totals[code, default: .init(currency: code, totalCents: 0, copies: 0)].totalCents += paid
            totals[code]!.copies += 1
        }
        return totals.values.sorted { $0.totalCents != $1.totalCents ? $0.totalCents > $1.totalCents : $0.currency < $1.currency }
    }
}

enum ISODay {
    private static let calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }()
    static func date(_ day: String?) -> Date? {
        guard let parts = day?.split(separator: "-").compactMap({ Int($0) }), parts.count == 3 else { return nil }
        let wanted = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let date = Calendar.current.date(from: wanted) else { return nil }
        return Calendar.current.dateComponents([.year, .month, .day], from: date) == wanted ? date : nil
    }
    static func string(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

func nowMs() -> Int { Int(Date().timeIntervalSince1970 * 1000) }
func newID() -> String { UUID().uuidString.lowercased() }

extension Date { init(ms: Int) { self.init(timeIntervalSince1970: Double(ms) / 1000) } }

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension Sequence where Element: Hashable {
    var uniqued: [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}
