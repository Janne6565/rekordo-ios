import SwiftUI

/// Everything an artist has put out, with what is already on the shelf marked.
struct ArtistScreen: View {
    var artist: Artist
    @Environment(AppModel.self) private var model
    @State private var albums: [String: [Album]] = [:]
    @State private var total: Int?
    @State private var failed: Set<String> = []
    @State private var restOpen = false
    @State private var show = Ownership.all
    @State private var finder = Finder()
    @State private var adding: Adding?
    @State private var attempt = 0

    enum Ownership: String, CaseIterable { case all = "ALL", owned = "OWNED", wished = "WISHED", neither = "NEITHER" }
    private static let main = ["Album", "EP"], rest = ["Single", "Broadcast", "Other"]

    private var owned: Set<String> { model.ownedAlbums }
    private var wished: Set<String> { Set(model.wishes.map(\.albumId)) }
    private func mark(_ album: Album, _ owned: Set<String>, _ wished: Set<String>) -> Ownership { owned.contains(album.albumId) ? .owned : wished.contains(album.albumId) ? .wished : .neither }
    private var loaded: [Album] { (Self.main + (restOpen || finder.on ? Self.rest : [])).flatMap { albums[$0] ?? [] } }

    private func groups(_ owned: Set<String>, _ wished: Set<String>) -> [FacetGroup<Album>] {
        let decades = Set(loaded.compactMap(\.year).map { $0 / 10 * 10 }).sorted()
        return [
            .init(title: L("finder.onShelf"), facets: [Ownership.owned, .wished, .neither].map { which in .init(id: "o:\(which.rawValue)", group: "own", name: L("artists.own.\(which.rawValue)")) { mark($0, owned, wished) == which } }),
            .init(title: L("finder.type"), facets: (Self.main + Self.rest).map { type in .init(id: "t:\(type)", group: "type", name: L("artists.type.\(type)")) { $0.primaryType == type } }),
            .init(title: L("finder.decade"), facets: decades.map { decade in .init(id: "d:\(decade)", group: "decade", name: L("finder.decadeName", ["decade": decade < 2000 ? String(decade % 100) : String(decade)])) { $0.year.map { $0 / 10 * 10 } == decade } }),
        ]
    }

    var body: some View {
        let owned = owned, wished = wished
        ScrollView {
            if finder.on { finding(owned, wished) } else { discography(owned, wished) }
        }
        .scrollDismissesKeyboard(.immediately)
        .page()
        .navigationTitle(artist.name)
        .navigationSubtitle([artist.subtitle.nilIfEmpty, total.map { L("artists.releaseCount", ["count": $0]) }].compactMap { $0 }.joined(separator: " · "))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker(L("artists.show"), selection: $show) { ForEach(Ownership.allCases, id: \.self) { which in Text(verbatim: "\(L("artists.own.\(which.rawValue)")) (\(which == .all ? loaded.count : loaded.filter { mark($0, owned, wished) == which }.count))").tag(which) } }
                } label: { Label(L("library.filters.openLabel"), systemImage: show == .all ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") }
            }
        }
        .searchable(text: $finder.text, tokens: $finder.tokens, isPresented: $finder.on, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L("artists.find")) { Text($0.name) }
        .autocorrectionDisabled()
        .task(id: attempt) { await load(Self.main) }
        .task(id: "\(restOpen || finder.on) \(attempt)") { if restOpen || finder.on { await load(Self.rest) } }
        .task(id: attempt) { if total == nil { total = try? await Catalogue.discography(artist.mbid, type: nil, limit: 1).total } }
        .sheet(item: $adding) { AddSheet(release: $0.release, pressingKnown: false).modifier(CoverChild()) }
    }

    private func load(_ types: [String]) async {
        for type in types where albums[type] == nil {
            do {
                let found = try await Catalogue.discography(artist.mbid, type: type, limit: 100)
                withAnimation { albums[type] = found.albums.map { var album = $0; album.primaryType = album.primaryType ?? type; return album }; _ = failed.remove(type) }
            } catch { if Task.isCancelled { return }; failed.insert(type) }
        }
    }

    @ViewBuilder private func discography(_ owned: Set<String>, _ wished: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(Self.main + (restOpen ? Self.rest : []), id: \.self) { type in
                let listed = albums[type]?.filter { show == .all || mark($0, owned, wished) == show }
                if let listed, !listed.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(L("artists.type.\(type)")).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 20, alignment: .top)], spacing: 26) { ForEach(listed) { tile($0, mark($0, owned, wished)) } }
                    }
                }
            }
            if Self.main.contains(where: { albums[$0] == nil && !failed.contains($0) }) {
                HStack { Spacer(); ProgressView(L("artists.paced")).font(.footnote).foregroundStyle(Color.inkMuted); Spacer() }.padding(.vertical, 30)
            } else if !failed.isEmpty {
                EmptyState(symbol: "wifi.slash", title: L("artists.unreachable"), message: L("add.failed")) { BigButton(title: L("common.tryAgain"), role: .quiet) { failed = []; attempt += 1 } }.padding(.vertical, 20)
            } else if show != .all, !loaded.contains(where: { mark($0, owned, wished) == show }) {
                Text(L("artists.noneMatchFilter")).foregroundStyle(Color.inkMuted).frame(maxWidth: .infinity).padding(.vertical, 60)
            }
            Button { withAnimation { restOpen.toggle() } } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("artists.rest.title")).font(.body.weight(.semibold))
                        Text(restCount.map { L("artists.rest.body", ["count": $0]) } ?? L("artists.rest.bodyUncounted")).font(.footnote).foregroundStyle(Color.inkMuted)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer()
                    if restOpen, Self.rest.contains(where: { albums[$0] == nil && !failed.contains($0) }) { ProgressView() } else { Image(systemName: restOpen ? "chevron.up" : "chevron.down").foregroundStyle(Color.inkSubtle) }
                }
                .padding(18).background(Color.fill, in: .rect(cornerRadius: 26)).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            Text(L("artists.pickLater")).font(.footnote).foregroundStyle(Color.inkMuted)
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 40)
    }

    private var restCount: Int? {
        guard let total, let a = albums["Album"], let b = albums["EP"], a.count < 100, b.count < 100 else { return nil }
        return max(0, total - a.count - b.count)
    }

    private func tap(_ album: Album, _ mark: Ownership) {
        switch mark {
        case .owned:
            let mine = model.copies.filter { model.album(of: $0) == album.albumId }
            if let first = mine.first { model.record = nil; Task { model.record = RecordRoute(id: first.id, order: mine.map(\.id)) } }
        case .wished: if let wish = model.wishes.first(where: { $0.albumId == album.albumId }) { model.record = nil; model.show(wish: wish.id) }
        default: adding = Adding(release: album.asRelease, pressingKnown: false)
        }
    }

    private func subtitle(_ album: Album, _ mark: Ownership) -> String {
        let grade = mark == .owned ? model.copies.first { model.album(of: $0) == album.albumId }?.condition : nil
        let state: String? = switch mark {
        case .owned: grade.map { L("artists.yoursGraded", ["grade": $0.short]) } ?? L("artists.yours")
        case .wished: L("artists.onWishlist")
        default: nil
        }
        return [album.year.map(String.init), state].compactMap { $0 }.joined(separator: " · ")
    }

    private func tile(_ album: Album, _ mark: Ownership) -> some View {
        Button { tap(album, mark) } label: {
            VStack(alignment: .leading, spacing: 1) {
                sleeve(album, mark, 170).overlay(alignment: .bottomTrailing) {
                    if mark != .owned { Image(systemName: mark == .wished ? "heart.fill" : "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accent).frame(width: 34, height: 34).glassEffect(.regular, in: .circle).offset(x: mark == .wished ? 0 : -24).padding(6) }
                }
                .padding(.bottom, 7)
                Text(album.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(subtitle(album, mark)).font(.footnote).foregroundStyle(mark == .neither ? Color.inkMuted : .accent)
            }
        }
        .buttonStyle(PressStyle())
        .contextMenu { if mark != .neither { Button(L(mark == .owned ? "scan.addSecondCopy" : "addSheet.addToShelf"), systemImage: "plus.square.on.square") { adding = Adding(release: album.asRelease, pressingKnown: false) } } }
        .accessibilityElement(children: .combine)
    }

    private func sleeve(_ album: Album, _ mark: Ownership, _ points: Double) -> some View {
        let copy = mark == .owned ? model.copies.first { model.album(of: $0) == album.albumId } : nil
        let wish = mark == .wished ? model.wishes.first { $0.albumId == album.albumId } : nil
        return SleeveMark(format: copy.map { $0.format(in: model.release($0)) } ?? wish?.desiredFormat ?? .other,
                          sources: (copy.map { model.art($0) } ?? []) + [album.coverUrl(points: points).flatMap(ArtSource.init)].compactMap { $0 }, title: album.title, wished: wish != nil, anyFormat: wish?.desiredFormat == nil)
    }

    @ViewBuilder private func finding(_ owned: Set<String>, _ wished: Set<String>) -> some View {
        let groups = groups(owned, wished), words = finder.words
        let found = finder.narrowed(loaded, groups).filter { Seek.says("\($0.title) \($0.year.map(String.init) ?? "")", words) }
        LazyVStack(alignment: .leading, spacing: 0) {
            if !finder.busy { FinderIdle(finder: finder, recent: [], items: loaded, groups: groups) {} } else {
                if found.isEmpty { Text(L("artists.noneMatchFilter")).foregroundStyle(Color.inkMuted).frame(maxWidth: .infinity).padding(.vertical, 90) } else { FinderMore(finder: finder, found: found, groups: groups) }
                ForEach(found) { album in
                    let mark = mark(album, owned, wished)
                    Button { tap(album, mark) } label: {
                        HStack(spacing: 14) {
                            sleeve(album, mark, 64).frame(width: 64)
                            VStack(alignment: .leading, spacing: 1) { Text(Seek.paint(album.title, words)).font(.body.weight(.semibold)).lineLimit(2); Text(subtitle(album, mark)).font(.subheadline).foregroundStyle(Color.inkMuted) }.multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Mark(owned: mark == .owned, wished: mark == .wished)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 10).contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                }
                if !words.isEmpty { SearchCatalogueRow(term: finder.text.trimmed) { model.record = nil; model.search(finder.text.trimmed) } }
            }
        }
        .padding(.bottom, 24)
    }
}
