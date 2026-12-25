import SwiftUI

/// Words, looked up by the keys the web and the earlier app use.
///
/// `_one`, `_other` and `_zero` suffixes pick a plural, `{{name}}` is filled in, and
/// `<person>`/`<title>` mark the parts of a sentence that carry emphasis.
enum L10n {
    static private(set) var language = "en"
    static private(set) var locale = Locale(identifier: "en")
    private static var bundle = Bundle.main

    /// The language iOS picked for the app, unless the earlier app was told otherwise. That
    /// choice moves into the system's own per-app setting, which is where it is changed now.
    static func start(legacyChoice: String?) {
        if let legacyChoice, ["en", "de"].contains(legacyChoice) {
            UserDefaults.standard.set([legacyChoice], forKey: "AppleLanguages")
            use(legacyChoice)
        } else {
            use(Bundle.main.preferredLocalizations.first?.hasPrefix("de") == true ? "de" : "en")
        }
    }

    static func use(_ code: String) {
        language = code
        let region = Locale.current.region?.identifier
        locale = Locale(identifier: region.map { "\(code)_\($0)" } ?? code)
        bundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init) ?? .main
    }

    private static let missing = "\u{0}"
    static func find(_ key: String) -> String? {
        let value = bundle.localizedString(forKey: key, value: missing, table: nil)
        return value == missing ? nil : value
    }

    static func string(_ key: String, count: Int? = nil, _ args: [String: Any] = [:]) -> String {
        var text: String?
        if let count {
            if count == 0 { text = find("\(key)_zero") }
            text = text ?? find("\(key)_\(count == 1 ? "one" : "other")")
        }
        guard var text = text ?? find(key) else { assertionFailure("No text for \(key)"); return key }
        if let count { text = text.replacingOccurrences(of: "{{count}}", with: count.formatted(.number.locale(locale))) }
        for (name, value) in args { text = text.replacingOccurrences(of: "{{\(name)}}", with: "\(value)") }
        return text
    }
}

func L(_ key: String, count: Int? = nil, _ args: [String: Any] = [:]) -> String { L10n.string(key, count: count, args) }

/// The same, with `<person>` in semibold and `<title>` in the record face.
func LRich(_ key: String, count: Int? = nil, _ args: [String: Any] = [:]) -> AttributedString {
    var out = AttributedString()
    var rest = Substring(L(key, count: count, args))
    while let open = rest.range(of: #"<(person|title)>"#, options: .regularExpression) {
        out += AttributedString(String(rest[..<open.lowerBound]))
        let tag = rest[open].dropFirst().dropLast()
        rest = rest[open.upperBound...]
        guard let close = rest.range(of: "</\(tag)>") else { break }
        var piece = AttributedString(String(rest[..<close.lowerBound]))
        piece.font = tag == "person" ? .body.weight(.semibold) : .record(18.5)
        out += piece
        rest = rest[close.upperBound...]
    }
    return out + AttributedString(String(rest))
}

enum Dates {
    static func medium(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.locale)) }
    static func medium(ms: Int) -> String { medium(Date(ms: ms)) }
    static func monthYear(_ date: Date) -> String { date.formatted(.dateTime.month(.wide).year().locale(L10n.locale)) }
    static func time(_ date: Date) -> String { date.formatted(.dateTime.hour().minute().locale(L10n.locale)) }

    static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return L("time.today") }
        if Calendar.current.isDateInYesterday(date) { return L("time.yesterday") }
        let sameYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted((sameYear ? Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide) : .dateTime.day().month(.wide).year()).locale(L10n.locale))
    }

    static func ago(_ date: Date, now: Date = .now) -> String {
        let elapsed = now.timeIntervalSince(date)
        guard elapsed >= 60 else { return L("time.now") }
        let units: [(String, Double)] = [("year", 31_536_000), ("month", 2_592_000), ("day", 86_400), ("hour", 3600), ("minute", 60)]
        let (unit, seconds) = units.first { elapsed >= $0.1 }!
        return L("time.\(unit)", count: Int((elapsed / seconds).rounded()))
    }
    static func ago(ms: Int) -> String { ago(Date(ms: ms)) }
}
