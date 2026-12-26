import SwiftUI

struct Adding: Identifiable {
    var release: Release
    var pressingKnown: Bool
    var prefer: Format?
    var id: String { release.id }
}

struct SearchScreen: View {
    @Environment(AppModel.self) private var model
    @State private var term = ""
    @State private var path = NavigationPath()
    @State private var results: AlbumResults?
    @State private var scanned: [Release]?
    @State private var artists: [Artist] = []
    @State private var artistsUnreachable = false
    @State private var failed = false
    @State private var busy = false
    @State private var attempt = 0
    @State private var allArtists = false
    @State private var allSingles = false
    @State private var format: Format?
    @State private var adding: Adding?
    @State private var typing = false
    @State private var recent: [String] = []
    @State private var examples: [String: String] = [:]

    private var query: String { term.trimmed }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 26) {
                    if query.count < 2 { idle }
                    else if failed {
                        EmptyState(symbol: "wifi.slash", title: L("add.failedTitle"), message: L("add.failed")) { BigButton(title: L("common.tryAgain"), role: .quiet) { attempt += 1 } }.padding(.top, 60)
                    } else if let scanned { barcodeResults(scanned) }
                    else if let results { textResults(results) }
                    else { waiting }
                }
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.immediately)
            .page(.canvas)
            .tabTitle(L("nav.search"), model.searchScope == .wishlist ? L("addSheet.toYourWishlist") : "", ground: .canvas)
            .searchable(text: $term, prompt: L("add.searchPlaceholder"))
            .onSubmit(of: .search) { model.store.rememberSearch(query) }
            .autocorrectionDisabled()
            .navigationDestination(for: Artist.self) { ArtistScreen(artist: $0) }
        }
        .task(id: "\(query) \(attempt)") { await look() }
        .onAppear { recent = model.store.recentSearches; take(model.searchTerm) }
        .onChange(of: model.searchTerm) { _, next in take(next) }
        .onChange(of: model.tab) { _, tab in if tab != .search { model.searchScope = .shelf } }
        .sheet(item: $adding) { AddSheet(release: $0.release, pressingKnown: $0.pressingKnown, prefer: $0.prefer) { model.store.rememberSearch(query) }.modifier(CoverChild()) }
        .sheet(isPresented: $typing) { ManualSheet(prefersWishlist: model.searchScope == .wishlist, done: { model.record = RecordRoute(id: $0.id) }).modifier(CoverChild()) }
        .task { if model.copies.count < 3, examples.isEmpty { examples = (try? await Catalogue.albumCovers(Example.all.map(\.albumId))) ?? [:] } }
    }

    private func take(_ next: String?) {
        guard let next else { return }
        (term, path) = (next, NavigationPath())
        model.searchTerm = nil
    }

    private func look() async {
        (results, scanned, failed, artists, allArtists, allSingles, format, artistsUnreachable) = (nil, nil, false, [], false, false, nil, false)
        guard query.count >= 2 else { return }
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        let asked = query
        if Barcode.isValid(asked) {
            do { scanned = try await Catalogue.barcode(asked) } catch { if !Task.isCancelled { failed = true } }
            return
        }
        async let people = artists(asked)
        do {
            let albums = try await Catalogue.searchAlbums(asked)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.18)) { results = AlbumResults(albums) } }
        } catch { if !Task.isCancelled { failed = true } }
        let found = await people
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.18)) { artists = found ?? []; artistsUnreachable = found == nil }
    }

    /// Asked again quietly: the records are there already, and a catalogue having a bad moment is not a lost connection.
    private func artists(_ asked: String) async -> [Artist]? {
        for pause in [0, 2, 5] {
            do { try await Task.sleep(for: .seconds(pause)) } catch { return nil }
            if let found = try? await Catalogue.artists(asked, limit: 8) { return found }
        }
        return nil
    }

    // MARK: Before typing

    @ViewBuilder private var idle: some View {
        Card {
            entry("barcode.viewfinder", L("add.scanCard.title"), L("add.scanCard.body"), strong: true) { model.cover = .scanner }
            entry("square.and.pencil", L("add.manualCard.title"), L("add.manualBody")) { typing = true }
        }
        if !recent.isEmpty {
            VStack(spacing: 4) {
                HStack {
                    Text(L("addDialog.recent")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted)
                    Spacer()
                    Button(L("addDialog.clearRecent")) { if model.store.clearRecentSearches() { withAnimation { recent = [] } } }.font(.subheadline.weight(.semibold)).frame(minHeight: 40)
                }
                .padding(.horizontal, 18)
                Card { ForEach(recent, id: \.self) { past in Button { term = past } label: { CardRow(title: past, symbol: "clock", tint: .ink) { Image(systemName: "arrow.up.left").foregroundStyle(Color.inkSubtle) } }.buttonStyle(PressStyle()) } }
            }
        }
        if model.copies.count < 3 { exampleCard } else if !model.wishes.isEmpty {
            VStack(spacing: 8) {
                Heading(L("add.onWishlist"))
                Card { ForEach(model.sortedWishes.filter { !$0.title.isEmpty }.prefix(4)) { wish in Button { term = "\(wish.title) \(wish.artistName)".trimmed } label: { WishRow(wish: wish).padding(14) }.buttonStyle(PressStyle()) } }
            }
            .task { await model.fetchWishCovers() }
        }
    }

    private func entry(_ symbol: String, _ title: String, _ detail: String, strong: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 21, weight: .medium)).frame(width: 46, height: 46).foregroundStyle(strong ? Color.onAccent : .ink).background(strong ? Color.accent : .fill, in: .rect(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 1) { Text(title).font(.body.weight(.semibold)); Text(detail).font(.subheadline).foregroundStyle(Color.inkMuted) }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Chevron()
            }
            .padding(.horizontal, 16).padding(.vertical, 14).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }

    private var exampleCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Heading(L("add.examples.label"), trailing: L("add.examples.tapToSearch"))
            VStack(alignment: .leading, spacing: 14) {
                Text(L("add.examples.lead")).font(.subheadline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3), spacing: 16) {
                    ForEach(Example.all, id: \.albumId) { example in
                        Button {
                            var album = example
                            album.coverArtUrl = examples[example.albumId]
                            adding = Adding(release: album.asRelease, pressingKnown: false, prefer: .vinyl)
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                SleeveMark(format: .vinyl, sources: [examples[example.albumId].flatMap(ArtSource.init)].compactMap { $0 }, title: example.title).padding(.bottom, 5)
                                Text(example.title).font(.footnote.weight(.semibold)).lineLimit(1)
                                Text(example.artistName).font(.caption).foregroundStyle(Color.inkMuted).lineLimit(1)
                            }
                        }
                        .buttonStyle(PressStyle()).accessibilityLabel(L("add.examples.open", ["title": example.title, "artist": example.artistName]))
                    }
                }
                Text(L("add.examples.footnote")).font(.footnote).foregroundStyle(Color.inkMuted)
            }
            .padding(18).background(Color.surface, in: .rect(cornerRadius: 26))
        }
    }

    private var waiting: some View {
        Card {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.fillStrong).frame(width: 58, height: 58)
                    VStack(alignment: .leading) { Text(String(repeating: "x", count: 14 + row * 5 % 11)); Text(String(repeating: "x", count: 10 + row * 3 % 7)).font(.subheadline) }
                    Spacer()
                }
                .padding(14)
            }
        }
        .redacted(reason: .placeholder).foregroundStyle(Color.inkSubtle).accessibilityElement(children: .ignore).accessibilityLabel(L("add.searching"))
    }

    // MARK: Results

    @ViewBuilder private func textResults(_ found: AlbumResults) -> some View {
        if !artists.isEmpty {
            VStack(spacing: 8) {
                Heading(L("artists.heading"))
                Card {
                    ForEach(allArtists ? artists : Array(artists.prefix(3))) { artist in NavigationLink(value: artist) { ArtistRow(artist: artist) }.buttonStyle(PressStyle()) }
                    if !allArtists, artists.count > 3 { Button { withAnimation { allArtists = true } } label: { CardRow(title: L("artists.showMore", ["count": artists.count - 3]), tint: .accent) }.buttonStyle(PressStyle()) }
                }
            }
        }
        if !found.records.isEmpty {
            VStack(spacing: 8) { Heading(L("add.records")); Card { ForEach(found.records) { RecordRow(group: $0) { add($0) } } } }
        }
        if !found.singles.isEmpty {
            VStack(spacing: 8) {
                Heading(L("add.singlesAndEps"), trailing: String(found.singles.count))
                Card {
                    ForEach(allSingles ? found.singles : Array(found.singles.prefix(2))) { RecordRow(group: RecordGroup(album: $0, editions: [])) { add($0) } }
                    if !allSingles, found.singles.count > 2 { Button { withAnimation { allSingles = true } } label: { CardRow(title: L("add.showMoreSingles", count: found.singles.count - 2), tint: .accent) }.buttonStyle(PressStyle()) }
                }
            }
        }
        if found.records.isEmpty && found.singles.isEmpty && artists.isEmpty {
            VStack(spacing: 5) { Text(L("add.nothingFound")).font(.title3.weight(.semibold)); Text(L("add.noResults")).font(.subheadline).foregroundStyle(Color.inkMuted) }.padding(.top, 70)
        }
        if artistsUnreachable { Text(L("add.artistsUnavailable")).font(.footnote).foregroundStyle(Color.inkMuted) }
        Button(L("scan.search.notHere")) { typing = true }.font(.subheadline.weight(.semibold)).frame(minHeight: 48)
    }

    @ViewBuilder private func barcodeResults(_ releases: [Release]) -> some View {
        if releases.isEmpty {
            EmptyState(symbol: "barcode", title: L("add.barcodeMissing.title"), message: "\(Barcode.format(query))\n\(L("add.barcodeMissing.body"))") {
                BigButton(title: L("add.enterManually"), symbol: "square.and.pencil") { typing = true }
                BigButton(title: L("add.searchByTitle"), role: .plain) { term = "" }
                BigButton(title: L("add.rescan"), role: .plain) { model.cover = .scanner }
            }
            .padding(.top, 50)
        } else {
            let formats = Format.allCases.filter { one in releases.contains { $0.format == one } }
            if formats.count > 1 {
                ScrollView(.horizontal) {
                    HStack { ForEach([nil] + formats.map(Optional.some), id: \.self) { one in Button { format = one } label: { ChipLabel(text: one?.label ?? L("addDialog.allFormats"), selected: format == one) }.buttonStyle(PressStyle()) } }
                }
                .scrollIndicators(.hidden)
            }
            VStack(spacing: 8) {
                Heading(L("add.releaseCount", ["count": releases.count]))
                Card {
                    ForEach(releases.filter { format == nil || $0.format == format }) { release in
                        let owned = model.ownedCopy(release: release.id)
                        Button { adding = Adding(release: release, pressingKnown: true) } label: {
                            HStack(spacing: 14) {
                                SleeveMark(format: release.format, sources: [release.coverArtUrl.flatMap(ArtSource.init)].compactMap { $0 }, title: release.title).frame(width: 70)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(release.title).font(.body.weight(.semibold)).lineLimit(2)
                                    Text([release.artistName, release.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(1)
                                    Text(owned.map { $0.condition.map { L("add.owned", ["grade": $0.short]) } ?? L("add.ownedNoGrade") } ?? release.disambiguation).font(.footnote).foregroundStyle(owned == nil ? Color.inkMuted : .accent).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Mark(owned: owned != nil, wished: false)
                            }
                            .padding(14).contentShape(.rect)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        }
    }

    private func add(_ album: Album) { adding = Adding(release: album.asRelease, pressingKnown: false) }
}

enum Example {
    static let all: [Album] = [
        Album(albumId: "discogs:release-37840941", title: "Chapters Left Unread", artistName: "Dust Of Apollon"),
        Album(albumId: "b82f59df-2659-4c23-a3b6-9eb2518b4327", title: "पर्वत (The Mountain)", artistName: "Gorillaz"),
        Album(albumId: "48282ba2-a382-45ff-81bf-670565dd65de", title: "ten days", artistName: "Fred again.."),
        Album(albumId: "ae1ff272-3682-4e39-8f9b-2a9eb30eddc3", title: "THIS MUSIC MAY CONTAIN HOPE.", artistName: "RAYE"),
        Album(albumId: "cc83b4b5-fcf5-4e9c-b360-fc77182574f6", title: "Glanz Null", artistName: "Apsilon"),
        Album(albumId: "c257b3f6-973b-4b27-8ee6-b39c904006ba", title: "So Much Country ’Till We Get There", artistName: "Westside Cowboy"),
    ]
}

/// Yours, wished for, or free to add.
struct Mark: View {
    var owned: Bool, wished: Bool
    var body: some View {
        Image(systemName: owned ? "checkmark" : wished ? "heart.fill" : "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.accent)
            .frame(width: 32, height: 32).background(owned || wished ? Color.clear : .fill, in: .circle).accessibilityHidden(true)
    }
}

private struct RecordRow: View {
    var group: RecordGroup
    var add: (Album) -> Void
    @Environment(AppModel.self) private var model
    @State private var open = false
    var body: some View {
        let album = group.album
        let mine = model.copies(of: album), wish = model.wish(for: album)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if let copy = mine.first { model.record = RecordRoute(id: copy.id, order: mine.map(\.id)) } else if let wish { model.show(wish: wish.id) } else { add(album) }
            } label: {
                HStack(spacing: 14) {
                    SleeveMark(format: mine.first?.format(in: mine.first.flatMap(model.release)) ?? wish?.desiredFormat ?? .other, sources: [album.coverUrl(points: 70).flatMap(ArtSource.init)].compactMap { $0 }, title: album.title, wished: mine.isEmpty && wish != nil).frame(width: 70)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(album.title).font(.body.weight(.semibold)).lineLimit(2)
                        Text([album.artistName, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(1)
                        if !mine.isEmpty { Text(mine.first?.condition.map { L("add.owned", ["grade": $0.short]) } ?? L("add.ownedNoGrade")).font(.footnote).foregroundStyle(Color.accent) }
                        else if wish != nil { Text(L("artists.onWishlist")).font(.footnote).foregroundStyle(Color.accent) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Mark(owned: !mine.isEmpty, wished: wish != nil)
                }
                .padding(.horizontal, 14).padding(.vertical, 12).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .contextMenu { if !mine.isEmpty || wish != nil { Button(L(mine.isEmpty ? "addSheet.addToShelf" : "scan.addSecondCopy"), systemImage: "plus.square.on.square") { add(album) } } }
            if !group.editions.isEmpty {
                Button { withAnimation(.snappy) { open.toggle() } } label: { ChipLabel(text: L("add.otherEditions", count: group.editions.count), symbol: open ? "chevron.up" : "chevron.down") }
                    .buttonStyle(PressStyle()).padding(.leading, 98).padding(.bottom, 12)
                if open {
                    Text(L("add.editionsHint")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.leading, 98).padding(.trailing, 14).padding(.bottom, 4)
                    ForEach(group.editions) { edition in
                        Button { add(edition) } label: {
                            HStack { Text(AlbumResults.editionLabel(edition)).font(.subheadline); Spacer(); if let year = edition.year { Text(String(year)).font(.footnote).foregroundStyle(Color.inkMuted) }; Image(systemName: "plus").font(.footnote.weight(.semibold)).foregroundStyle(Color.accent) }
                                .padding(.leading, 98).padding(.trailing, 24).frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        }
    }
}

private struct ArtistRow: View {
    var artist: Artist
    @Environment(AppModel.self) private var model
    @State private var image: String?
    var body: some View {
        let name = Seek.fold(artist.name)
        let owned = model.copies.filter { model.release($0).map { Seek.fold($0.artistName) == name } ?? false }.count
        let wished = model.wishes.filter { Seek.fold($0.artistName) == name }.count
        HStack(spacing: 14) {
            Avatar(name: artist.name, url: image, size: 50)
            VStack(alignment: .leading, spacing: 1) {
                Text(artist.name).font(.body.weight(.semibold))
                Text(owned + wished > 0 ? L("artists.yourMarks", ["owned": owned, "wished": wished]) : artist.subtitle.nilIfEmpty ?? L("artists.badge")).font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Chevron()
        }
        .padding(.horizontal, 14).padding(.vertical, 11).contentShape(.rect)
        .task { image = try? await Catalogue.artistImage(artist.mbid) }
    }
}

// MARK: - Adding one

struct AddSheet: View {
    var release: Release
    var pressingKnown = true
    var prefer: Format?
    /// The wish this copy answers. It can only go on the shelf then.
    var found: Wish?
    var added: () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Release?
    @State private var format: Format?
    @State private var pressings: [Release]?
    @State private var guessed = false
    @State private var done = 0

    private var shown: Release { picked ?? release }
    private var mine: [Copy] { model.copies.filter { model.album(of: $0) == release.albumId } }
    private var choices: [Release] { Pressings.ordered(pressings ?? [], format) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    SleeveMark(format: format ?? .other, sources: [shown.coverArtUrl.flatMap(ArtSource.init), release.coverArtUrl.flatMap(ArtSource.init)].compactMap { $0 }, title: release.title, large: true).frame(width: 186)
                    Text(shown.title).font(.record(28)).multilineTextAlignment(.center).padding(.top, 20).accessibilityAddTraits(.isHeader)
                    Text([shown.artistName, shown.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")).font(.callout).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center).padding(.top, 2)
                    if !mine.isEmpty {
                        Label(L("addSheet.alreadyOwn", ["formats": Set(mine.map { $0.format(in: model.release($0)).label }).sorted().joined(separator: ", ")]), systemImage: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent).padding(.top, 7)
                    }
                    FormatPicker(format: $format).padding(.top, 22)
                    pressing.padding(.top, 12)
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .page(.canvas)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.close"), systemImage: "xmark") { dismiss() } } }
            .safeAreaBar(edge: .bottom) {
                HStack(spacing: 10) {
                    if found == nil { BigButton(title: L("nav.wishlist"), symbol: "heart", role: model.searchScope == .wishlist ? .primary : .quiet) { save(.wishlist) } }
                    BigButton(title: mine.isEmpty ? L(found == nil ? "scan.shelf" : "addSheet.addToShelf") : L("scan.owned.addSecond"), symbol: "books.vertical", role: found == nil && model.searchScope == .wishlist ? .quiet : .primary) { save(.shelf) }
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
            }
        }
        .presentationDetents([.height(610), .large])
        .sensoryFeedback(.success, trigger: done)
        .onAppear {
            guard format == nil else { return }
            picked = pressingKnown ? release : nil
            format = prefer ?? (release.format == .other ? nil : release.format)
        }
        .task {
            pressings = (try? await Catalogue.pressings(release.albumId)) ?? []
            // A wish from another device names its pressing before this one has heard of it.
            if picked == nil, let wished = found?.releaseId, let same = pressings?.first(where: { $0.id == wished }) { pick(same) }
            if picked == nil, let prefer, let first = Pressings.first(pressings ?? [], prefer) { pick(first); guessed = true }
        }
    }

    private var pressing: some View {
        Card {
            Menu {
                Picker(L("addSheet.pressing"), selection: .init(get: { picked?.id }, set: { id in guessed = false; if let next = choices.first(where: { $0.id == id }) { pick(next) } else { picked = nil } })) {
                    ForEach(choices) { one in
                        Button {} label: { Text([one.country, one.year.map(String.init)].compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? one.format.label); Text([one.label, one.catalogNumber, format == nil ? one.format.label : nil].compactMap { $0 }.joined(separator: " ").nilIfEmpty ?? L("addSheet.noCatalog")) }.tag(String?.some(one.id))
                    }
                    Button {} label: { Text(L("addSheet.noPressing")); Text(L("addSheet.noPressingMeta")) }.tag(String?.none)
                }
            } label: {
                HStack(spacing: 10) {
                    Text(L("addSheet.pressing"))
                    Spacer(minLength: 8)
                    if pressings == nil { ProgressView() } else {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(picked.map { $0.disambiguation.nilIfEmpty ?? L("addSheet.noCatalog") } ?? L(choices.isEmpty ? "addSheet.noneListed" : "addSheet.noPressing")).foregroundStyle(Color.inkMuted).lineLimit(1)
                            if let note = picked == nil ? (choices.isEmpty ? nil : L("addSheet.choosePressing", count: choices.count)) : guessed ? L("addSheet.firstListed") : choices.count > 1 ? L("addSheet.others", count: choices.count - 1) : L("addSheet.onlyPressing") {
                                Text(note).font(.caption).foregroundStyle(Color.inkMuted)
                            }
                        }
                    }
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSubtle)
                }
                .foregroundStyle(Color.ink).padding(.horizontal, 18).padding(.vertical, 8).frame(minHeight: 54).contentShape(.rect)
            }
            .disabled(choices.isEmpty)
        }
    }

    private func pick(_ next: Release) {
        picked = next
        if next.format != .other { format = next.format }
    }

    private func save(_ destination: AddDestination) {
        // An album's own cover stays with it when the pressing has none.
        var chosen = shown
        if chosen.coverArtUrl == nil { chosen.coverArtUrl = release.coverArtUrl }
        if destination == .shelf { model.addCopy(chosen, pressingKnown: picked != nil, format: format, found: found) }
        else { model.addWish(chosen, pressingKnown: picked != nil, format: format.flatMap { Format.wishable.contains($0) ? $0 : nil }) }
        done += 1
        added()
        dismiss()
    }
}

struct ManualSheet: View {
    var barcode: String?
    var prefersWishlist = false
    /// The wish this copy answers. It fills in the form, and the copy can only go on the shelf.
    var found: Wish?
    var keep: ((KeptScan) -> Void)?
    var done: (Copy) -> Void = { _ in }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var fields = ManualFields(format: .vinyl)
    @State private var year = ""
    @State private var picture: PickedPicture?
    @FocusState private var focus: Int?

    private var ready: Bool { fields.title?.trimmed.nilIfEmpty != nil && fields.artist?.trimmed.nilIfEmpty != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 6) {
                        ZStack(alignment: .leading) {
                            SleeveMark(format: fields.format ?? .vinyl, title: " ")
                            Group {
                                if let picture, let image = UIImage(data: picture.data) { Image(uiImage: image).resizable().scaledToFill() }
                                else {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(fields.title?.nilIfEmpty ?? L("manual.title")).font(.custom("Newsreader-Regular", fixedSize: 20)).lineLimit(4)
                                        Text(fields.artist?.nilIfEmpty ?? L("manual.artist")).font(.system(size: 11)).lineLimit(1)
                                    }
                                    .opacity(fields.title?.nilIfEmpty == nil ? 0.45 : 1).padding(11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                }
                            }
                            .frame(width: 140, height: 140).clipShape(.rect(cornerRadius: 3))
                        }
                        .frame(width: 168, height: 140)
                        PictureMenu(remove: picture == nil ? nil : (L("manual.coverRemove"), { picture = nil })) { picture = $0 } label: {
                            Label(L(picture == nil ? "manual.addCover" : "wishlist.coverImageReplace"), systemImage: "camera").font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent).frame(minHeight: 44)
                        }
                    }
                    FormatPicker(format: $fields.format)
                    VStack(alignment: .leading, spacing: 8) {
                        Card {
                            row(L("manual.title"), L("manual.titlePlaceholder"), text(\.title), 0)
                            row(L("manual.artist"), L("manual.artistPlaceholder"), text(\.artist), 1)
                        }
                        if let hint { Text(hint).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18) }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Heading(L("manual.optional"))
                        Card {
                            row(L("manual.year"), "", $year, 2).keyboardType(.numberPad)
                            row(L("manual.label"), L("manual.labelPlaceholder"), text(\.label), 3)
                            row(L("manual.catalogNumber"), L("manual.catalogPlaceholder"), text(\.catalogNumber), 4)
                            if let barcode { CardRow(title: Barcode.format(barcode), detail: L("manual.keptFromScan"), symbol: "barcode") }
                        }
                        Text(L("manual.nothingLookedUp")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .page(.canvas)
            .navigationTitle(L("manual.heading")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel"), systemImage: "xmark") { dismiss() } } }
            .safeAreaBar(edge: .bottom) {
                // On a small phone the keyboard leaves room for the field or the buttons, not both.
                if focus == nil || UIScreen.main.bounds.height > 750 {
                    HStack(spacing: 10) {
                        if found == nil { BigButton(title: L("nav.wishlist"), symbol: "heart", role: prefersWishlist ? .primary : .quiet) { save(.wishlist) } }
                        BigButton(title: L(found == nil ? "scan.shelf" : "addSheet.addToShelf"), symbol: "books.vertical", role: prefersWishlist ? .quiet : .primary) { save(.shelf) }
                    }
                    .disabled(!ready).padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
        }
        .interactiveDismissDisabled(ready && found == nil)
        .onAppear(perform: fill)
    }

    private func fill() {
        guard let found, fields.title == nil else { return }
        (fields.title, fields.artist, fields.format) = (found.title, found.artistName, found.desiredFormat ?? .vinyl)
        year = found.year.map(String.init) ?? ""
        picture = model.wishPhotos[found.id].flatMap { try? Data(contentsOf: model.store.photoURL($0.id)) }.map { PickedPicture(data: $0) }
    }

    /// Says how many of this artist are already there, which also shows whether the name is spelled the same.
    private var hint: String? {
        guard let typed = fields.artist?.trimmed, typed.count > 1 else { return nil }
        let name = Seek.fold(typed)
        let same = model.copies.compactMap(model.release).filter { Seek.fold($0.artistName) == name }
        return same.first.map { L("manual.onShelf", ["artist": $0.artistName, "count": same.count]) }
    }

    private func text(_ path: WritableKeyPath<ManualFields, String?>) -> Binding<String> { .init(get: { fields[keyPath: path] ?? "" }, set: { fields[keyPath: path] = $0 }) }
    private func row(_ name: String, _ placeholder: String, _ value: Binding<String>, _ index: Int) -> some View {
        HStack(spacing: 12) {
            Text(name)
            TextField(placeholder, text: value).multilineTextAlignment(.trailing).focused($focus, equals: index).submitLabel(index < 4 ? .next : .done).onSubmit { focus = index < 4 ? index + 1 : nil }
        }
        .padding(.horizontal, 18).frame(minHeight: 54).contentShape(.rect).onTapGesture { focus = index }
    }

    private func save(_ destination: AddDestination) {
        fields.year = Int(year.trimmed)
        if let keep { keep(KeptScan(barcode: barcode ?? "", manual: fields, picture: picture, format: fields.format, destination: destination)); dismiss(); return }
        if destination == .shelf { let copy = model.addManual(fields, picture: picture, found: found); dismiss(); done(copy) }
        else {
            model.addManualWish(title: fields.title ?? "", artist: fields.artist ?? "", year: fields.year, format: fields.format.flatMap { Format.wishable.contains($0) ? $0 : nil }, note: nil, picture: picture)
            dismiss()
        }
    }
}
