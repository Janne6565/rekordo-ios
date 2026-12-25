import Foundation

enum ShelfSide: Hashable { case local, account }

enum FieldValue: Equatable, Hashable {
    case text(String?), number(Int?), rating(Double?)
    var isBlank: Bool {
        switch self {
        case .text(let s): s?.trimmed.isEmpty ?? true
        case .number(let n): n == nil
        case .rating(let r): r == nil
        }
    }
    var text: String? { if case .text(let s) = self { s } else { nil } }
    var number: Int? { if case .number(let n) = self { n } else { nil } }
    var rating: Double? { if case .rating(let r) = self { r } else { nil } }
}

/// The fields worth asking somebody about. Everything else follows the later stamp.
enum ReviewField: String, CaseIterable {
    case rating, notes, condition, sleeveCondition, pricePaidCents, purchasedOn, note, desiredFormat
    static let copy: [ReviewField] = [.rating, .notes, .condition, .sleeveCondition, .pricePaidCents, .purchasedOn]
    static let wish: [ReviewField] = [.note, .desiredFormat]

    func value(_ c: Copy) -> FieldValue {
        switch self {
        case .rating: .rating(c.rating)
        case .notes: .text(c.notes)
        case .condition: .text(c.condition?.rawValue)
        case .sleeveCondition: .text(c.sleeveCondition?.rawValue)
        case .pricePaidCents: .number(c.pricePaidCents)
        case .purchasedOn: .text(c.purchasedOn)
        default: .text(nil)
        }
    }
    func value(_ w: Wish) -> FieldValue { self == .note ? .text(w.note) : .text(w.desiredFormat?.rawValue) }

    func apply(_ value: FieldValue, to c: inout Copy) {
        switch self {
        case .rating: c.rating = value.rating
        case .notes: c.notes = value.text
        case .condition: c.condition = value.text.flatMap(Condition.init)
        case .sleeveCondition: c.sleeveCondition = value.text.flatMap(Condition.init)
        case .pricePaidCents: c.pricePaidCents = value.number
        case .purchasedOn: c.purchasedOn = value.text
        default: break
        }
    }
    func apply(_ value: FieldValue, to w: inout Wish) {
        if self == .note { w.note = value.text } else { w.desiredFormat = value.text.flatMap(Format.init) }
    }

    func describe(_ value: FieldValue, currency: String = "EUR") -> String {
        guard !value.isBlank else { return L("conflict.emptyValue") }
        switch self {
        case .rating: return Rating.stars(value.rating ?? 0)
        case .condition, .sleeveCondition: return value.text.flatMap(Condition.init)?.label ?? value.text ?? ""
        case .desiredFormat: return value.text.flatMap(Format.init)?.label ?? ""
        case .pricePaidCents: return Money.display(value.number ?? 0, currency, fraction: true)
        case .purchasedOn: return ISODay.date(value.text).map(Dates.medium) ?? value.text ?? ""
        case .notes, .note: return value.text ?? ""
        }
    }
}

struct EntryLabel: Equatable {
    var title: String
    var artistName: String
    var year: Int?
    var format: Format
    var coverUrl: String?
}

struct OneSidedEntry: Identifiable, Equatable {
    var id: String
    var isWish: Bool
    var side: ShelfSide
    var changedAt: Int
    var label: EntryLabel
}

struct ValueDifference: Identifiable, Equatable {
    var recordId: String
    var isWish: Bool
    var field: ReviewField
    var local: FieldValue
    var account: FieldValue
    var localAt: Int
    var accountAt: Int
    var winner: ShelfSide
    var currency: String
    var label: EntryLabel
    var key: String { "\(recordId):\(field.rawValue)" }
    var id: String { key }
}

struct ReviewPlan: Equatable {
    var picks: [String: ShelfSide] = [:]
    var dropped: Set<String> = []
}

struct ShelfComparison: Equatable {
    enum Outcome { case emptyAccount, noLoss, conflict }
    var localCopies = 0, localWishes = 0, accountCopies = 0, accountWishes = 0
    var identicalCopies = 0, identicalWishes = 0
    var onlyLocal: [OneSidedEntry] = []
    var onlyAccount: [OneSidedEntry] = []
    var values: [ValueDifference] = []
    var localChangedAt: Int?
    var accountChangedAt: Int?
    var photos = 0
    var localCovers: [EntryLabel] = []
    var accountCovers: [EntryLabel] = []

    init(localCopies: [Copy], localWishes: [Wish], accountCopies: [Copy], accountWishes: [Wish], photos: Int, releases: [String: Release]) {
        let accountCopies = accountCopies.filter { $0.deletedAt == nil }, accountWishes = accountWishes.filter { $0.deletedAt == nil }
        func label(_ c: Copy) -> EntryLabel {
            let release = c.isManual ? c.manualRelease : c.catalogueKey.flatMap { releases[$0] }
            return EntryLabel(title: c.manualTitle ?? release?.title.nilIfEmpty ?? L("conflict.untitled"), artistName: c.manualArtist ?? release?.artistName ?? "",
                              year: c.manualYear ?? release?.year, format: c.format(in: release), coverUrl: release?.coverArtUrl)
        }
        func label(_ w: Wish) -> EntryLabel {
            EntryLabel(title: w.title.nilIfEmpty ?? L("conflict.untitled"), artistName: w.artistName, year: w.year, format: w.desiredFormat ?? .other)
        }
        (self.localCopies, self.localWishes, self.photos) = (localCopies.count, localWishes.count, photos)
        (self.accountCopies, self.accountWishes) = (accountCopies.count, accountWishes.count)

        identicalCopies = Self.diff(localCopies, accountCopies, isWish: false, fields: ReviewField.copy, value: { $0.value($1) }, label: label,
                                    currency: \.currency, into: &onlyLocal, &onlyAccount, &values)
        identicalWishes = Self.diff(localWishes, accountWishes, isWish: true, fields: ReviewField.wish, value: { $0.value($1) }, label: label,
                                    currency: { _ in "EUR" }, into: &onlyLocal, &onlyAccount, &values)
        onlyLocal.sort { $0.changedAt > $1.changedAt }
        onlyAccount.sort { $0.changedAt > $1.changedAt }
        localChangedAt = (localCopies.map(\.lastStampedAt) + localWishes.map(\.lastStampedAt)).max()
        accountChangedAt = (accountCopies.map(\.lastStampedAt) + accountWishes.map(\.lastStampedAt)).max()
        localCovers = localCopies.prefix(4).map(label)
        accountCovers = accountCopies.sorted { $0.createdAt > $1.createdAt }.prefix(4).map(label)
    }

    /// Returns how many records are on both sides without a difference worth asking about.
    private static func diff<R: Mergeable>(_ local: [R], _ account: [R], isWish: Bool, fields: [ReviewField], value: (ReviewField, R) -> FieldValue,
                                           label: (R) -> EntryLabel, currency: (R) -> String, into onlyLocal: inout [OneSidedEntry],
                                           _ onlyAccount: inout [OneSidedEntry], _ values: inout [ValueDifference]) -> Int {
        let theirs = Dictionary(account.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let mine = Set(local.map(\.id))
        var identical = 0
        for record in local {
            guard let other = theirs[record.id] else {
                onlyLocal.append(.init(id: record.id, isWish: isWish, side: .local, changedAt: record.lastStampedAt, label: label(record)))
                continue
            }
            var disputed = false
            for field in fields {
                let (a, b) = (value(field, record), value(field, other))
                if a == b || (a.isBlank && b.isBlank) { continue }
                disputed = true
                let (ours, their) = (record.fieldClocks[field.rawValue], other.fieldClocks[field.rawValue])
                let winner: ShelfSide = their == nil ? .local : ours == nil || their! > ours! ? .account : .local
                values.append(.init(recordId: record.id, isWish: isWish, field: field, local: a, account: b, localAt: HLC.wall(of: ours),
                                    accountAt: HLC.wall(of: their), winner: winner, currency: currency(record), label: label(record)))
            }
            if !disputed { identical += 1 }
        }
        for record in account where !mine.contains(record.id) {
            onlyAccount.append(.init(id: record.id, isWish: isWish, side: .account, changedAt: record.lastStampedAt, label: label(record)))
        }
        return identical
    }

    var outcome: Outcome {
        if accountCopies + accountWishes == 0 { return .emptyAccount }
        if !values.isEmpty || (!onlyLocal.isEmpty && !onlyAccount.isEmpty) { return .conflict }
        return .noLoss
    }
    var differences: Int { onlyLocal.count + onlyAccount.count + values.count }
    var mergedCopies: Int { localCopies + onlyAccount.filter { !$0.isWish }.count }
    var mergedWishes: Int { localWishes + onlyAccount.filter(\.isWish).count }
    func dropped(keeping side: ShelfSide) -> [OneSidedEntry] { side == .local ? onlyAccount : onlyLocal }

    func reviewed(_ plan: ReviewPlan, wishes: Bool) -> Int {
        (wishes ? identicalWishes : identicalCopies) + Set(values.filter { $0.isWish == wishes }.map(\.recordId)).count
            + (onlyLocal + onlyAccount).filter { $0.isWish == wishes && !plan.dropped.contains($0.id) }.count
    }
    func decided(_ plan: ReviewPlan) -> Int {
        (onlyLocal + onlyAccount).filter { plan.dropped.contains($0.id) }.count + values.filter { plan.picks[$0.key] != nil }.count
    }

    static func csv(_ entries: [OneSidedEntry]) -> String {
        CSV.write([["title", "artist", "year", "format", "kind", "side"]] + entries.map {
            [$0.label.title, $0.label.artistName, $0.label.year.map(String.init) ?? "", $0.label.format.rawValue,
             $0.isWish ? "WISH" : "COPY", $0.side == .local ? "LOCAL" : "ACCOUNT"]
        })
    }
}
