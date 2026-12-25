import SwiftUI
import UniformTypeIdentifiers

struct LibraryScreen: View {
    var zoom: Namespace.ID
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var width
    @State private var finder = Finder()
    @State private var format: Format?
    @State private var minRating: Int?
    @State private var filtering = false
    @State private var rolling = false
    @State private var typing = false
    @State private var editing: Copy?
    @State private var second: Copy?
    @State private var removing: Copy?
    @State private var showingArrived = false
    /// The order under somebody's finger, until it is let go.
    @State private var carried: String?
    @State private var held: [Copy]?
    @State private var confirmStrip = false

    private var filtered: Bool { format != nil || minRating != nil }
    private var rows: [Copy] {
        if let held { return held }
        var out = model.sortedCopies
        if let format { out = out.filter { $0.format(in: model.release($0)) == format } }
        if let minRating { out = out.filter { ($0.rating ?? 0) >= Double(minRating) } }
        if showingArrived, let ids = model.outcome?.ids { let arrived = Set(ids); out = out.filter { arrived.contains($0.id) } }
        return out
    }
    private var subtitle: String {
        guard filtered else { return model.copies.isEmpty ? "" : L("library.copies", count: model.copies.count) }
        return ([format?.label, minRating.map { L("roll.poolRated", ["count": $0]) }].compactMap { $0 } + [L("library.copies", count: rows.count)]).joined(separator: " · ")
    }
    private var columns: [GridItem] {
        width == .regular ? [GridItem(.adaptive(minimum: 140), spacing: 20, alignment: .top)] : Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 3)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if finder.on { LibraryFinder(finder: finder, open: open) } else { shelf }
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await model.syncNow(); await model.sweepScans() }
            .page()
            .tabTitle(L("nav.library"), subtitle)
            .toolbar { tools }
            .searchable(text: $finder.text, tokens: $finder.tokens, isPresented: $finder.on, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L("library.find")) { Text($0.name) }
            .onSubmit(of: .search) { model.store.rememberFind(finder.text, "library") }
            .autocorrectionDisabled()
        }
        .sheet(isPresented: $rolling) { RollSheet(format: format, minRating: minRating).modifier(CoverChild()) }
        .sheet(isPresented: $typing) { ManualSheet(done: { model.record = RecordRoute(id: $0.id) }).modifier(CoverChild()) }
        .sheet(item: $editing) { CopyEditor(copy: $0).modifier(CoverChild()) }
        .sheet(item: $second) { copy in if let release = model.release(copy) { AddSheet(release: release, pressingKnown: copy.releaseId != nil, prefer: copy.format(in: release)).modifier(CoverChild()) } }
        .removal(of: $removing)
        .onChange(of: model.copies) { if carried == nil { held = nil } }
        .task(id: model.copies.count) { await ImageStore.shared.fetchAhead(model.sortedCopies.flatMap { model.art($0) }) }
        .task(id: model.user?.emailVerified) { if model.user?.emailVerified == false, model.store.claimOnce("confirmStripSeen") { confirmStrip = true } }
    }

    private func open(_ copy: Copy) { model.record = RecordRoute(id: copy.id, order: finder.on ? [] : rows.map(\.id)) }

    @ViewBuilder private var shelf: some View {
        VStack(spacing: 14) {
            notices
            if model.copies.isEmpty { empty } else if rows.isEmpty {
                VStack(spacing: 6) {
                    Text(L("finder.noMatches")).font(.title3.weight(.semibold))
                    Text(L("library.noMatches")).font(.subheadline).foregroundStyle(Color.inkMuted)
                    Button(L("library.clearFilters")) { (format, minRating) = (nil, nil) }.font(.body.weight(.semibold)).frame(minHeight: 44)
                }
                .padding(.top, 110).padding(.horizontal, 30).multilineTextAlignment(.center)
            } else { grid }
        }
        .padding(.top, 6)
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 21) {
            ForEach(rows) { copy in
                CopyTile(copy: copy)
                    .matchedTransitionSource(id: copy.id, in: zoom)
                    .opacity(carried == copy.id ? 0.35 : 1)
                    .onTapGesture { open(copy) }
                    .accessibilityAddTraits(.isButton)
                    .contextMenu { menu(copy) } preview: { TilePreview(copy: copy).environment(model) }
                    .onDrag {
                        if !filtered && !showingArrived { (carried, held) = (copy.id, rows) }
                        return CarriedItem(copy.id) { settle(copy.id) }
                    }
                    .onDrop(of: [.text], delegate: Reorder(target: copy.id, carried: $carried, held: $held) { model.arrange(copies: $0) })
                    .accessibilityActions { arrangeActions(copy) }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 24)
        .animation(.snappy(duration: 0.28), value: rows.map(\.id))
        .sensoryFeedback(.selection, trigger: held?.map(\.id))
    }

    /// Let go between two sleeves or outside the grid there is no drop, and the order still counts.
    private func settle(_ id: String) {
        guard carried == id else { return }
        let order = held
        (carried, held) = (nil, nil)
        if let order, order.map(\.id) != model.sortedCopies.map(\.id) { model.arrange(copies: order) }
    }

    @ViewBuilder private func arrangeActions(_ copy: Copy) -> some View {
        if !filtered, let at = rows.firstIndex(of: copy) {
            if at > 0 { Button(L("library.moveUp")) { var next = rows; next.swapAt(at, at - 1); model.arrange(copies: next) } }
            if at < rows.count - 1 { Button(L("library.moveDown")) { var next = rows; next.swapAt(at, at + 1); model.arrange(copies: next) } }
        }
    }

    @ViewBuilder private func menu(_ copy: Copy) -> some View {
        Button(L("detail.edit"), systemImage: "pencil") { editing = copy }
        if model.release(copy) != nil, !copy.isManual { Button(L("scan.addSecondCopy"), systemImage: "plus.square.on.square") { second = copy } }
        Button(L(copy.hidden ? "record.showToFriends" : "record.hideFromFriends"), systemImage: copy.hidden ? "eye" : "eye.slash") { model.edit(copy.id) { $0.hidden.toggle() } }
        Divider()
        Button(L("wishlist.remove"), systemImage: "trash", role: .destructive) { removing = copy }
    }

    @ViewBuilder private var notices: some View {
        VStack(spacing: 10) {
            if confirmStrip, let user = model.user {
                Notice(symbol: "envelope.badge", title: L("auth.strip.title", ["email": user.email]), message: L("auth.strip.body"), action: L("auth.strip.wrongAddress"),
                       run: { model.tab = .you; model.youPath = [.account, .email] }, dismiss: { confirmStrip = false })
            }
            if let outcome = model.outcome {
                Notice(symbol: "checkmark", message: L("conflict.banner.\(outcome.resolution.rawValue)", ["arrived": outcome.arrived, "edits": outcome.edits]),
                       action: outcome.ids.isEmpty ? nil : L(showingArrived ? "conflict.banner.showAll" : "conflict.banner.show"), run: { showingArrived.toggle() },
                       dismiss: { showingArrived = false; model.outcome = nil })
            }
            if model.gap.missing > 0 {
                Notice(symbol: "questionmark.circle", message: [L(model.gap.unreachable ? "library.catalogue.pending" : "library.catalogue.unknown", count: model.gap.missing),
                                                               model.gap.unreachable ? L("library.catalogue.offline") : nil].compactMap { $0 }.joined(separator: " "))
            }
        }
        .padding(.horizontal, 16)
    }

    private var empty: some View {
        EmptyState(title: L("library.empty.title"), message: L("library.empty.body")) {
            BigButton(title: L("add.scan"), symbol: "barcode.viewfinder") { model.cover = .scanner }
            BigButton(title: L("library.searchInstead"), role: .plain) { model.search() }
        }
        .overlay(alignment: .top) { SleeveMark(format: .vinyl).frame(width: 190).offset(y: -195) }
        .padding(.top, 270)
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        if !model.copies.isEmpty {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(L("roll.openLabel"), systemImage: "dice") { rolling = true }
                Button(L("library.filters.openLabel"), systemImage: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") { filtering = true }
                    .popover(isPresented: $filtering) { FilterMenu(format: $format, minRating: $minRating).presentationCompactAdaptation(.popover) }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button(L("add.scan"), systemImage: "barcode.viewfinder") { model.cover = .scanner }
                Button(L("finder.searchCatalogue"), systemImage: "magnifyingglass") { model.search() }
                Button(L("add.manualCard.title"), systemImage: "square.and.pencil") { typing = true }
            } label: { Label(L("library.addItem"), systemImage: "plus") }
            .menuStyle(.button).buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(.accent)
        }
    }
}

/// The system lets go of this when the drag is over, however it ended. Before iOS 27 nothing else says so.
private final class CarriedItem: NSItemProvider, @unchecked Sendable {
    private let ended: @MainActor () -> Void
    init(_ id: String, ended: @escaping @MainActor () -> Void) {
        self.ended = ended
        super.init()
        registerObject(id as NSString, visibility: .ownProcess)
    }
    deinit { let ended = ended; DispatchQueue.main.async { MainActor.assumeIsolated { ended() } } }
}

/// Moves things out of the way while one is carried over them.
struct Reorder<Item: Identifiable>: DropDelegate where Item.ID == String {
    var target: String
    @Binding var carried: String?
    @Binding var held: [Item]?
    var done: ([Item]) -> Void

    func validateDrop(info: DropInfo) -> Bool { carried != nil }
    func dropEntered(info: DropInfo) {
        guard let carried, carried != target, var next = held, let from = next.firstIndex(where: { $0.id == carried }), let to = next.firstIndex(where: { $0.id == target }) else { return }
        next.insert(next.remove(at: from), at: to)
        held = next
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        let order = held
        carried = nil
        if let order { done(order) }
        held = nil
        return true
    }
}

struct CopyTile: View {
    var copy: Copy
    @Environment(AppModel.self) private var model
    var body: some View {
        let release = model.release(copy)
        VStack(alignment: .leading, spacing: 1) {
            SleeveMark(format: copy.format(in: release), sources: model.art(copy), title: release?.title).padding(.bottom, 6)
            Text(release?.title.nilIfEmpty ?? L("conflict.untitled")).font(.footnote.weight(.semibold))
            Text(release?.artistName ?? "").font(.caption).foregroundStyle(Color.inkMuted)
            StarLine(rating: copy.rating)
        }
        .lineLimit(1).contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([release?.title, release?.artistName, copy.format(in: release).label, copy.rating.map { "\(L("detail.rating")) \(Rating.spoken($0))/5" }].compactMap { $0 }.joined(separator: ", "))
    }
}

private struct TilePreview: View {
    var copy: Copy
    @Environment(AppModel.self) private var model
    var body: some View {
        let release = model.release(copy)
        VStack(alignment: .leading, spacing: 2) {
            SleeveMark(format: copy.format(in: release), sources: model.art(copy), title: release?.title).padding(.bottom, 14)
            Text(release?.title ?? "").font(.record(24))
            Text(release?.artistName ?? "").font(.subheadline).foregroundStyle(Color.inkMuted)
        }
        .padding(20).frame(width: 310).background(Color.surface)
    }
}

private struct FilterMenu: View {
    @Binding var format: Format?
    @Binding var minRating: Int?
    @Environment(AppModel.self) private var model
    var body: some View {
        let counts = Dictionary(grouping: model.copies) { $0.format(in: model.release($0)) }.mapValues(\.count)
        VStack(alignment: .leading, spacing: 0) {
            Text(L("library.filters.format")).font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted).padding(.horizontal, 18).padding(.vertical, 6)
            row(L("format.all"), nil, model.copies.count)
            ForEach(Format.choosable.filter { counts[$0] != nil }) { row($0.label, $0, counts[$0]!) }
            Divider().padding(.horizontal, 18).padding(.vertical, 8)
            HStack {
                Text(L("detail.rating"))
                Spacer()
                Text(minRating.map { L("rating.atLeast", count: $0) } ?? L("rating.any"))
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted).padding(.horizontal, 18)
            StarFloorPicker(floor: $minRating, spacing: 46).padding(.horizontal, 12)
            Divider().padding(.horizontal, 18).padding(.vertical, 8)
            Text(L("library.sort")).font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted).padding(.horizontal, 18)
            Menu {
                Picker(L("library.sort"), selection: .init(get: { model.librarySort }, set: { model.sort(copies: $0) })) {
                    ForEach(LibrarySort.allCases.filter { $0 != .manual || model.copies.contains { $0.sortIndex != nil } }, id: \.self) { Text(L("sort.\($0.rawValue)")).tag($0) }
                }
            } label: {
                HStack {
                    Text(L("sort.\(model.librarySort.rawValue)")).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accent)
                }
                .padding(.horizontal, 18).frame(minHeight: 42).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(L("library.sort")).accessibilityValue(L("sort.\(model.librarySort.rawValue)"))
        }
        // Without its full height the popover cuts the first and last row off at its round corners.
        .fixedSize(horizontal: false, vertical: true).dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.top, 22).padding(.bottom, 12).frame(width: 270)
    }
    private func row(_ name: String, _ value: Format?, _ count: Int) -> some View {
        Button { format = value } label: {
            HStack {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).opacity(format == value ? 1 : 0).frame(width: 24)
                Text(name)
                Spacer()
                Text(count, format: .number).font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            .padding(.horizontal, 16).frame(height: 42).contentShape(.rect)
        }
        .buttonStyle(PressStyle()).accessibilityAddTraits(format == value ? .isSelected : [])
    }
}

private struct LibraryFinder: View {
    var finder: Finder
    var open: (Copy) -> Void
    @Environment(AppModel.self) private var model
    @State private var tracklists: [String: Tracklist] = [:]

    private var groups: [FacetGroup<Copy>] {
        let decades = Set(model.copies.compactMap { model.release($0)?.year }.map { $0 / 10 * 10 }).sorted()
        return [
            .init(title: L("library.filters.format"), facets: Format.choosable.map { format in .init(id: "f:\(format.rawValue)", group: "format", name: format.label) { $0.format(in: model.release($0)) == format } }),
            .init(title: L("finder.decade"), facets: decades.map { decade in .init(id: "d:\(decade)", group: "decade", name: L("finder.decadeName", ["decade": decade < 2000 ? String(decade % 100) : String(decade)])) { model.release($0)?.year.map { $0 / 10 * 10 } == decade } }),
            .init(title: L("detail.rating"), facets: [5, 4, 3].map { stars in .init(id: "r:\(stars)", group: "rating", name: stars == 5 ? L("finder.fiveStars") : L("finder.stars", ["count": stars])) { ($0.rating ?? 0) >= Double(stars) } }),
            .init(title: L("finder.unfinished"), facets: [
                .init(id: "u:grade", group: "u:grade", name: L("finder.notGraded")) { $0.condition == nil && $0.format(in: model.release($0)) != .digital },
                .init(id: "u:price", group: "u:price", name: L("finder.noPrice")) { $0.pricePaidCents == nil },
                .init(id: "u:stars", group: "u:stars", name: L("finder.notRated")) { $0.rating == nil },
            ]),
        ]
    }

    var body: some View {
        let words = finder.words, base = finder.narrowed(model.sortedCopies, groups)
        let records = base.filter { copy in let r = model.release(copy); return Seek.says([r?.title, r?.artistName, r?.label, r?.catalogNumber, r?.year.map(String.init)].compactMap { $0 }.joined(separator: " "), words) }
        let songs: [(copy: Copy, title: String, place: String)] = words.isEmpty ? [] : base.flatMap { copy in
            (copy.releaseId.flatMap { tracklists[$0] }?.media.flatMap(\.tracks) ?? []).filter { Seek.says($0.title, words) }
                .map { (copy, $0.title, "\($0.number) · \(model.release(copy)?.title ?? "")") }
        }
        let notes = words.isEmpty ? [] : base.filter { Seek.says($0.notes ?? "", words) }
        LazyVStack(alignment: .leading, spacing: 0) {
            if !finder.busy {
                FinderIdle(finder: finder, recent: model.store.recentFinds("library"), items: model.copies, groups: groups) { model.store.clearRecentFinds("library"); finder.on = true }
            } else if records.isEmpty && songs.isEmpty && notes.isEmpty {
                VStack(spacing: 6) {
                    Text(L("finder.noMatches")).font(.title3.weight(.semibold))
                    Text(L("library.nothingLike")).font(.subheadline).foregroundStyle(Color.inkMuted)
                    if !words.isEmpty { Button(L("finder.searchCatalogue")) { widen() }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large).padding(.top, 16) }
                }
                .frame(maxWidth: .infinity).padding(.top, 90).padding(.horizontal, 40).multilineTextAlignment(.center)
            } else {
                FinderMore(finder: finder, found: records, groups: groups)
                section(L("finder.records", count: records.count), records) { copy in
                    let r = model.release(copy)
                    row(copy, Seek.paint(r?.title ?? "", words), Seek.paint(r?.artistName ?? "", words),
                        [copy.format(in: r).label, r?.year.map(String.init), copy.condition?.short].compactMap { $0 }.joined(separator: " · "))
                }
                if !songs.isEmpty {
                    Heading(L("finder.songs", count: songs.count)).padding(.top, 24).padding(.bottom, 3)
                    ForEach(songs.indices, id: \.self) { row(songs[$0].copy, Seek.paint(songs[$0].title, words), AttributedString(songs[$0].place), nil) }
                }
                section(L("finder.notes", count: notes.count), notes) { row($0, Seek.paint($0.notes ?? "", words), AttributedString(model.release($0)?.title ?? ""), nil) }
                if !words.isEmpty { SearchCatalogueRow(term: finder.text.trimmed, action: widen) }
            }
        }
        .padding(.bottom, 24)
        .task { tracklists = model.store.tracklists() }
    }

    private func widen() {
        model.store.rememberFind(finder.text, "library")
        model.search(finder.text.trimmed)
    }

    @ViewBuilder private func section<Row: View>(_ title: String, _ items: [Copy], @ViewBuilder row: @escaping (Copy) -> Row) -> some View {
        if !items.isEmpty {
            Heading(title).padding(.top, 24).padding(.bottom, 3)
            ForEach(items) { row($0) }
        }
    }

    private func row(_ copy: Copy, _ title: AttributedString, _ detail: AttributedString, _ meta: String?) -> some View {
        Button {
            model.store.rememberFind(finder.text, "library")
            open(copy)
        } label: {
            HStack(spacing: 14) {
                SleeveMark(format: copy.format(in: model.release(copy)), sources: model.art(copy), title: model.release(copy)?.title).frame(width: 64)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.semibold)).lineLimit(2)
                    Text(detail).font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(1)
                    if let meta { Text(meta).font(.footnote).foregroundStyle(Color.inkMuted) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.vertical, 10).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}
