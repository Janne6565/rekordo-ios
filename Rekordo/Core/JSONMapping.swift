import Foundation

/// The wire and archive shape of every record. Written by hand because the server reads an
/// explicit `null` as "cleared", which synthesized Codable would leave out.
typealias JSONObject = [String: Any]

enum JSON {
    static func null(_ value: Any?) -> Any { value ?? NSNull() }
    static func data(_ value: Any, pretty: Bool = false) -> Data {
        let options: JSONSerialization.WritingOptions = pretty
            ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed] : [.withoutEscapingSlashes, .fragmentsAllowed]
        return (try? JSONSerialization.data(withJSONObject: value, options: options)) ?? Data("null".utf8)
    }
    static func string(_ value: Any) -> String { String(decoding: data(value), as: UTF8.self) }
    static func parse(_ data: Data) -> Any? { try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) }
    static func parse(_ string: String) -> Any? { parse(Data(string.utf8)) }
}

extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) -> String? { self[key] as? String }
    func int(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
    func double(_ key: String) -> Double? { (self[key] as? NSNumber)?.doubleValue }
    func bool(_ key: String) -> Bool? { (self[key] as? NSNumber)?.boolValue }
    func obj(_ key: String) -> JSONObject? { self[key] as? JSONObject }
    func list(_ key: String) -> [JSONObject] { self[key] as? [JSONObject] ?? [] }
    /// Fields nobody has touched may carry an explicit null here, which is the same as no stamp.
    var clocks: FieldClocks? { (self["fieldClocks"] as? JSONObject)?.compactMapValues { $0 as? String } }
}

extension Copy {
    init?(json d: JSONObject) {
        guard let id = d.str("id"), let currency = d.str("currency"), let createdAt = d.int("createdAt"),
              let clocks = d.clocks else { return nil }
        self.init(id: id, albumId: d.str("albumId"), releaseId: d.str("releaseId"),
                  manualTitle: d.str("manualTitle"), manualArtist: d.str("manualArtist"), manualYear: d.int("manualYear"),
                  manualLabel: d.str("manualLabel"), manualCatalogNumber: d.str("manualCatalogNumber"),
                  manualFormat: d.str("manualFormat").flatMap(Format.init), pendingBarcode: d.str("pendingBarcode"),
                  condition: d.str("condition").flatMap(Condition.init), sleeveCondition: d.str("sleeveCondition").flatMap(Condition.init),
                  catalogArt: d.str("catalogArt").flatMap(CatalogArt.init) ?? .auto, pricePaidCents: d.int("pricePaidCents"),
                  currency: currency, purchasedOn: d.str("purchasedOn"), purchasedAt: d.str("purchasedAt"),
                  notes: d.str("notes"), notesConflict: d.str("notesConflict"), rating: d.double("rating"),
                  hidden: d.bool("hidden") ?? false, sortIndex: d.int("sortIndex"), createdAt: createdAt,
                  deletedAt: d.int("deletedAt"), fieldClocks: clocks)
    }
    var json: JSONObject {
        ["id": id, "albumId": JSON.null(albumId), "releaseId": JSON.null(releaseId),
         "manualTitle": JSON.null(manualTitle), "manualArtist": JSON.null(manualArtist), "manualYear": JSON.null(manualYear),
         "manualLabel": JSON.null(manualLabel), "manualCatalogNumber": JSON.null(manualCatalogNumber),
         "manualFormat": JSON.null(manualFormat?.rawValue), "pendingBarcode": JSON.null(pendingBarcode),
         "condition": JSON.null(condition?.rawValue), "sleeveCondition": JSON.null(sleeveCondition?.rawValue),
         "catalogArt": catalogArt.rawValue, "pricePaidCents": JSON.null(pricePaidCents), "currency": currency,
         "purchasedOn": JSON.null(purchasedOn), "purchasedAt": JSON.null(purchasedAt), "notes": JSON.null(notes),
         "notesConflict": JSON.null(notesConflict), "rating": JSON.null(rating), "hidden": hidden,
         "sortIndex": JSON.null(sortIndex), "createdAt": createdAt, "deletedAt": JSON.null(deletedAt), "fieldClocks": fieldClocks]
    }
}

extension Wish {
    init?(json d: JSONObject) {
        guard let id = d.str("id"), let albumId = d.str("albumId"), let title = d.str("title"),
              let artist = d.str("artistName"), let createdAt = d.int("createdAt"), let clocks = d.clocks else { return nil }
        self.init(id: id, albumId: albumId, releaseId: d.str("releaseId"), pendingBarcode: d.str("pendingBarcode"),
                  title: title, artistName: artist, year: d.int("year"), desiredFormat: d.str("desiredFormat").flatMap(Format.init),
                  note: d.str("note"), sortIndex: d.int("sortIndex"), createdAt: createdAt, deletedAt: d.int("deletedAt"), fieldClocks: clocks)
    }
    var json: JSONObject {
        ["id": id, "albumId": albumId, "releaseId": JSON.null(releaseId), "pendingBarcode": JSON.null(pendingBarcode),
         "title": title, "artistName": artistName, "year": JSON.null(year), "desiredFormat": JSON.null(desiredFormat?.rawValue),
         "note": JSON.null(note), "sortIndex": JSON.null(sortIndex), "createdAt": createdAt,
         "deletedAt": JSON.null(deletedAt), "fieldClocks": fieldClocks]
    }
}

extension Photo {
    init?(json d: JSONObject) {
        guard let id = d.str("id"), d.str("copyId") != nil || d.str("wishId") != nil,
              let createdAt = d.int("createdAt"), let clocks = d.clocks else { return nil }
        self.init(id: id, copyId: d.str("copyId"), wishId: d.str("wishId"), storageKey: d.str("storageKey"),
                  contentType: d.str("contentType") ?? "image/jpeg", byteSize: d.int("byteSize") ?? 0,
                  sortIndex: d.int("sortIndex") ?? 0, createdAt: createdAt, deletedAt: d.int("deletedAt"), fieldClocks: clocks)
    }
    var json: JSONObject {
        ["id": id, "copyId": JSON.null(copyId), "wishId": JSON.null(wishId), "storageKey": JSON.null(storageKey),
         "contentType": contentType, "byteSize": byteSize, "sortIndex": sortIndex, "createdAt": createdAt,
         "deletedAt": JSON.null(deletedAt), "fieldClocks": fieldClocks]
    }
}

extension CoverTheme {
    init?(json d: JSONObject?) {
        guard let d, let dominant = d.str("dominantColor"), let accent = d.str("accentColor"),
              let lightness = d.double("lightness"), let dark = d.bool("dark") else { return nil }
        self.init(dominantColor: dominant, accentColor: accent, lightness: lightness, dark: dark)
    }
    var json: JSONObject { ["dominantColor": dominantColor, "accentColor": accentColor, "lightness": lightness, "dark": dark] }
}

extension Release {
    init?(json d: JSONObject, now: Int = nowMs()) {
        guard let id = d.str("id"), let albumId = d.str("albumId"), let title = d.str("title"), let artist = d.str("artistName") else { return nil }
        self.init(id: id, albumId: albumId, title: title, artistName: artist, year: d.int("year"),
                  format: Format(lenient: d.str("format")), label: d.str("label"), catalogNumber: d.str("catalogNumber"),
                  country: d.str("country"), barcode: d.str("barcode"), releaseDate: d.str("releaseDate"),
                  trackCount: d.int("trackCount"), discCount: d.int("discCount"), coverArtUrl: d.str("coverArtUrl"),
                  coverTheme: CoverTheme(json: d.obj("coverTheme")), cachedAt: d.int("cachedAt") ?? now)
    }
    var json: JSONObject {
        ["id": id, "albumId": albumId, "title": title, "artistName": artistName, "year": JSON.null(year), "format": format.rawValue,
         "label": JSON.null(label), "catalogNumber": JSON.null(catalogNumber), "country": JSON.null(country), "barcode": JSON.null(barcode),
         "releaseDate": JSON.null(releaseDate), "trackCount": JSON.null(trackCount), "discCount": JSON.null(discCount),
         "coverArtUrl": JSON.null(coverArtUrl), "coverTheme": JSON.null(coverTheme?.json), "cachedAt": cachedAt]
    }
}

extension Album {
    init?(json d: JSONObject) {
        guard let id = d.str("albumId"), let title = d.str("title") else { return nil }
        self.init(albumId: id, title: title, artistName: d.str("artistName") ?? "", year: d.int("year"),
                  primaryType: d.str("primaryType"), coverArtUrl: d.str("coverArtUrl"), coverArtTemplate: d.str("coverArtTemplate"))
    }
}

extension Artist {
    init?(json d: JSONObject) {
        guard let id = d.str("mbid"), let name = d.str("name") else { return nil }
        self.init(mbid: id, name: name, disambiguation: d.str("disambiguation") ?? "", type: d.str("type"),
                  country: d.str("country"), beganIn: d.str("beganIn"), endedIn: d.str("endedIn"))
    }
}
