import SwiftUI

struct WishlistScreen: View {
    @Environment(AppModel.self) private var model
    @State private var finder = Finder()
    @State private var typing = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.wishPath) {
            Group {
                if finder.on { WishFinder(finder: finder) { model.wishPath = [$0.id] } }
                else if model.wishes.isEmpty { ScrollView { empty } }
                else { list }
            }
            .page()
            .tabTitle(L("nav.wishlist"), model.wishes.isEmpty ? "" : L("wishlist.count", count: model.wishes.count))
            .navigationDestination(for: String.self) { WishPage(id: $0) }
            .toolbar {
                if !model.wishes.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker(L("library.sort"), selection: .init(get: { model.wishSort }, set: { model.sort(wishes: $0) })) {
                                ForEach(WishSort.allCases.filter { $0 != .manual || model.wishes.contains { $0.sortIndex != nil } }, id: \.self) { Text(L("wishSort.\($0.rawValue)")).tag($0) }
                            }
                        } label: { Label(L("library.sort"), systemImage: "arrow.up.arrow.down") }
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(L("finder.searchCatalogue"), systemImage: "magnifyingglass") { model.search(for: .wishlist) }
                        Button(L("add.manualCard.title"), systemImage: "square.and.pencil") { typing = true }
                    } label: { Label(L("wishlist.addToWishlist"), systemImage: "plus") }
                    .buttonStyle(.glassProminent).tint(.accent)
                }
            }
            .searchable(text: $finder.text, tokens: $finder.tokens, isPresented: $finder.on, placement: .navigationBarDrawer(displayMode: .automatic), prompt: L("wishlist.find")) { Text($0.name) }
            .onSubmit(of: .search) { model.store.rememberFind(finder.text, "wishlist") }
            .autocorrectionDisabled()
        }
        .task(id: model.wishes.map(\.albumId)) { await model.fetchWishCovers() }
        .sheet(isPresented: $typing) { ManualSheet(prefersWishlist: true).modifier(CoverChild()) }
        .sheet(item: $model.found) { FoundSheet(wish: $0).modifier(CoverChild()) }
    }

    private var list: some View {
        List {
            ForEach(model.sortedWishes) { wish in
                NavigationLink(value: wish.id) { WishRow(wish: wish) }.navigationLinkIndicatorVisibility(.hidden)
                    .swipeActions(edge: .leading) {
                        Button(L("wishlist.foundIt"), systemImage: "checkmark") { model.find(wish) }.tint(.accent)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(L("wishlist.remove"), systemImage: "trash", role: .destructive) { model.remove(wish: wish) }.tint(.remove)
                    }
                    .contextMenu {
                        Button(L("wishlist.foundACopy"), systemImage: "checkmark") { model.find(wish) }
                        Button(L("wishlist.remove"), systemImage: "trash", role: .destructive) { model.remove(wish: wish) }
                    }
            }
            .onMove { from, to in
                var next = model.sortedWishes
                next.move(fromOffsets: from, toOffset: to)
                model.arrange(wishes: next)
            }
            .listRowBackground(Color.clear).listRowInsets(.init(top: 14, leading: 20, bottom: 14, trailing: 20)).listRowSeparatorTint(.hairline)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 122 }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .refreshable { await model.syncNow(); await model.fetchWishCovers() }
    }

    private var empty: some View {
        VStack(spacing: 26) {
            SleeveMark(format: .vinyl, wished: true).frame(width: 180).padding(.top, 50)
            EmptyState(title: L("wishlist.emptyTitle"), message: L("wishlist.emptyLede")) {
                Card {
                    way("magnifyingglass", "wishlist.way.search") { model.search(for: .wishlist) }
                    way("music.microphone", "wishlist.way.artist") { model.search(for: .wishlist) }
                    way("person.2", "wishlist.way.friend") { model.tab = .friends }
                    way("square.and.pencil", "wishlist.way.manual") { typing = true }
                }
            }
            .padding(.horizontal, -18)
        }
        .padding(.bottom, 40)
    }
    private func way(_ symbol: String, _ key: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { CardRow(title: L(key), symbol: symbol) { Chevron() } }.buttonStyle(PressStyle())
    }
}

/// Adding the copy that was found. What was written by hand is in no catalogue, so it is filled in instead of looked up.
private struct FoundSheet: View {
    var wish: Wish
    @Environment(AppModel.self) private var model
    var body: some View {
        if wish.albumId.isEmpty || ManualID.isManual(wish.albumId) {
            ManualSheet(found: wish, done: { _ in model.wishPath = [] })
        } else {
            let wanted = model.wanted(wish)
            AddSheet(release: wanted.release, pressingKnown: wanted.pressingKnown, prefer: wish.desiredFormat, found: wish) { model.wishPath = [] }
        }
    }
}

struct WishRow: View {
    var wish: Wish
    var words: [String] = []
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 18) {
            SleeveMark(format: wish.desiredFormat ?? .vinyl, sources: model.art(wish), title: wish.title, wished: true, anyFormat: wish.desiredFormat == nil).frame(width: 104)
            VStack(alignment: .leading, spacing: 2) {
                Text(Seek.paint(wish.heading, words)).font(.body.weight(.semibold)).lineLimit(2)
                if let artist = wish.artistName.nilIfEmpty { Text(Seek.paint(artist, words)).font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(1) }
                if let note = wish.note?.nilIfEmpty { Text(Seek.paint(note, words)).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(2).padding(.top, 2) }
                Text([wish.desiredFormat?.label ?? L("wishlist.anyFormat"), Dates.ago(ms: wish.createdAt)].joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect).accessibilityElement(children: .combine)
    }
}

extension Wish {
    var heading: String { title.nilIfEmpty ?? pendingBarcode.map(Barcode.format) ?? L("conflict.untitled") }
}

private struct WishFinder: View {
    var finder: Finder
    var open: (Wish) -> Void
    @Environment(AppModel.self) private var model
    private var groups: [FacetGroup<Wish>] {
        let decades = Set(model.wishes.compactMap(\.year).map { $0 / 10 * 10 }).sorted()
        return [
            .init(title: L("library.filters.format"), facets: Format.wishable.map { format in .init(id: "f:\(format.rawValue)", group: "format", name: format.label) { $0.desiredFormat == format } }
                  + [.init(id: "f:any", group: "format", name: L("wishlist.anyFormat")) { $0.desiredFormat == nil }]),
            .init(title: L("finder.decade"), facets: decades.map { decade in .init(id: "d:\(decade)", group: "decade", name: L("finder.decadeName", ["decade": decade < 2000 ? String(decade % 100) : String(decade)])) { $0.year.map { $0 / 10 * 10 } == decade } }),
        ]
    }
    var body: some View {
        let words = finder.words
        let found = finder.narrowed(model.sortedWishes, groups).filter { Seek.says([$0.title, $0.artistName, $0.note, $0.year.map(String.init)].compactMap { $0 }.joined(separator: " "), words) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !finder.busy {
                    FinderIdle(finder: finder, recent: model.store.recentFinds("wishlist"), items: model.wishes, groups: groups) { model.store.clearRecentFinds("wishlist") }
                } else {
                    if found.isEmpty {
                        VStack(spacing: 6) {
                            Text(L("finder.noMatches")).font(.title3.weight(.semibold))
                            Text(L("wishlist.filterNoMatches")).font(.subheadline).foregroundStyle(Color.inkMuted)
                        }
                        .frame(maxWidth: .infinity).padding(.top, 90).padding(.bottom, 20)
                    } else { FinderMore(finder: finder, found: found, groups: groups) }
                    ForEach(found) { wish in
                        Button { model.store.rememberFind(finder.text, "wishlist"); open(wish) } label: { WishRow(wish: wish, words: words) }.buttonStyle(PressStyle()).padding(.horizontal, 20).padding(.vertical, 13)
                    }
                    if !words.isEmpty { SearchCatalogueRow(term: finder.text.trimmed) { model.store.rememberFind(finder.text, "wishlist"); model.search(finder.text.trimmed, for: .wishlist) } }
                }
            }
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

struct WishPage: View {
    var id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var enlarged = false
    @FocusState private var writing: Bool

    var body: some View {
        if let wish = model.wish(id) { page(wish) } else {
            ContentUnavailableView(L("wishlist.entryGone"), systemImage: "heart.slash").page()
        }
    }

    private func page(_ wish: Wish) -> some View {
        let owned = wish.artistName.isEmpty ? [] : model.copies.filter { model.release($0).map { Seek.fold($0.artistName) == Seek.fold(wish.artistName) } ?? false }
        return ScrollView {
            VStack(spacing: 0) {
                Button { enlarged = true } label: { SleeveMark(format: wish.desiredFormat ?? .vinyl, sources: model.art(wish), title: wish.title, wished: true, anyFormat: wish.desiredFormat == nil, large: true) }
                    .buttonStyle(.plain).disabled(model.art(wish).isEmpty).frame(maxWidth: 300).accessibilityLabel(L("wishlist.viewCover"))
                PictureMenu(remove: model.wishPhotos[id] == nil ? nil : (L("wishlist.coverImageRemove"), { model.setWishPicture(nil, wish: id) })) { model.setWishPicture($0, wish: id) } label: {
                    Label(L(model.wishPhotos[id] == nil ? "manual.addCover" : "wishlist.coverImageReplace"), systemImage: "camera").font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent).frame(minHeight: 44)
                }
                .padding(.top, 10)
                Text(wish.heading).font(.recordTitle).multilineTextAlignment(.center).padding(.top, 6).accessibilityAddTraits(.isHeader)
                if !wish.artistName.isEmpty { ArtistLink(name: wish.artistName) }
                Text([wish.year.map(String.init), L("wishlist.huntingSince", ["date": Dates.monthYear(Date(ms: wish.createdAt))])].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Color.inkMuted).padding(.top, 2)
                VStack(alignment: .leading, spacing: 8) {
                    Heading(L("wishlist.wantedFormat"))
                    FormatPicker(format: .init(get: { wish.desiredFormat }, set: { value in model.edit(wish: id) { $0.desiredFormat = value } }), choices: Format.wishable, any: true)
                    Heading(L("wishlist.note")).padding(.top, 18)
                    TextField(L("wishlist.notePlaceholder"), text: $note, axis: .vertical).lineLimit(2...8).focused($writing)
                        .padding(18).background(Color.surface, in: .rect(cornerRadius: 24))
                }
                .padding(.top, 26)
                Button { dismiss(); model.remove(wish: wish) } label: {
                    Label(L("remove.removeWish"), systemImage: "trash").font(.body.weight(.semibold)).foregroundStyle(Color.remove)
                        .frame(maxWidth: .infinity, minHeight: 54).background(Color.surface, in: .rect(cornerRadius: 26)).contentShape(.rect)
                }
                .buttonStyle(PressStyle()).padding(.top, 18)
                if !owned.isEmpty { also(owned, wish) }
                TracklistSection(releaseId: wish.releaseId ?? (wish.albumId.isEmpty ? nil : wish.albumId)).padding(.top, 30).padding(.horizontal, 4)
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 30).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .page()
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) {
            if !writing { BigButton(title: L("wishlist.foundACopy"), symbol: "checkmark") { model.find(wish) }.padding(.horizontal, 16).padding(.vertical, 10) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: [wish.title, wish.artistName].filter { !$0.isEmpty }.joined(separator: " – "))
                Button(L("remove.removeWish"), systemImage: "heart.fill") { dismiss(); model.remove(wish: wish) }.tint(.accent)
            }
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button(L("scan.done")) { writing = false } }
        }
        .onAppear { note = wish.note ?? "" }
        .onChange(of: writing) { _, on in if !on { saveNote() } }
        .onDisappear(perform: saveNote)
        .fullScreenCover(isPresented: $enlarged) { CoverFullScreen(source: model.art(wish).first) }
    }

    private func saveNote() { if model.wish(id) != nil { model.edit(wish: id) { $0.note = note.trimmed.nilIfEmpty } } }

    private func also(_ owned: [Copy], _ wish: Wish) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("wishlist.alsoOwn", count: owned.count, ["artist": wish.artistName])).font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted).padding(.horizontal, 18)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(owned) { copy in Button { model.record = RecordRoute(id: copy.id, order: owned.map(\.id)) } label: { CopyTile(copy: copy).frame(width: 108) }.buttonStyle(PressStyle()) }
                }
                .padding(.horizontal, 18)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, -16).padding(.leading, 16).padding(.top, 28)
    }
}
