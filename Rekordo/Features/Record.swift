import SwiftUI

/// One record, with its neighbours on the shelf a swipe away.
struct RecordPager: View {
    var route: RecordRoute
    /// Set when the camera brought somebody here.
    var scanned: String?
    var addSecond: ((KeptScan) -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var current: String
    @State private var editing: Copy?
    @State private var second: Copy?
    @State private var removing: Copy?
    @State private var whereTo = false

    init(route: RecordRoute, scanned: String? = nil, addSecond: ((KeptScan) -> Void)? = nil) {
        (self.route, self.scanned, self.addSecond) = (route, scanned, addSecond)
        _current = State(initialValue: route.id)
    }

    private var pages: [String] {
        let live = Set(model.copies.map(\.id))
        let order = route.order.filter(live.contains)
        return order.contains(current) ? order : [current]
    }
    private var copy: Copy? { model.copy(current) }
    private var chrome: CoverChrome { .of(copy.flatMap(model.release)?.coverTheme, night: scheme == .dark) }

    var body: some View {
        NavigationStack {
            Pager(ids: pages, current: $current) { id in
                if let copy = model.copy(id) { RecordPage(copy: copy, night: scheme == .dark) { current = $0 } }
            }
            .background { chrome.background.ignoresSafeArea().animation(.easeInOut(duration: 0.35), value: chrome) }
            .overlay { if copy == nil { ContentUnavailableView(L("detail.notFound"), systemImage: "square.stack") } }
            .toolbar { tools }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationDestination(for: Artist.self) { ArtistScreen(artist: $0) }
            .safeAreaInset(edge: .bottom) { if let scanned { scanBar(scanned) } }
        }
        .environment(\.colorScheme, chrome.scheme ?? scheme)
        .sheet(item: $editing) { CopyEditor(copy: $0).modifier(CoverChild()) }
        .sheet(item: $second) { copy in if let release = model.release(copy) { AddSheet(release: release, pressingKnown: copy.releaseId != nil, prefer: copy.format(in: release)).modifier(CoverChild()) } }
        .onAppear { if route.editing { editing = copy } }
        .onChange(of: current, initial: true) { _, id in warm(id) }
    }

    /// The neighbours' colours are asked for early, so a swipe does not land on paper first.
    private func warm(_ id: String) {
        let at = pages.firstIndex(of: id) ?? 0
        for near in [at, at + 1, at - 1] { if let id = pages[safe: near], let copy = model.copy(id), let key = copy.catalogueKey { model.enrich(key) } }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { Button(L("detail.back"), systemImage: "xmark") { dismiss() } }
        if let copy {
            ToolbarItem(placement: .topBarTrailing) { Button(L("detail.edit")) { editing = copy }.fontWeight(.semibold).accessibilityLabel(L("detail.editLabel")) }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if !copy.isManual, scanned == nil { Button(L("scan.addSecondCopy"), systemImage: "plus.square.on.square") { second = copy } }
                    Button(L("record.changePicture"), systemImage: "photo") { editing = copy }
                    Button(L(copy.hidden ? "record.showToFriends" : "record.hideFromFriends"), systemImage: copy.hidden ? "eye" : "eye.slash") { model.edit(copy.id) { $0.hidden.toggle() } }
                    Divider()
                    Button(L("detail.remove"), systemImage: "trash", role: .destructive) { removing = copy }
                } label: { Label(L("record.more"), systemImage: "ellipsis") }
                .removal(of: $removing) { dismiss() }
            }
        }
    }

    private func scanBar(_ barcode: String) -> some View {
        VStack(spacing: 10) {
            Text(L("scan.owned.scannedThis", ["barcode": Barcode.format(barcode)])).font(.footnote).foregroundStyle(Color.inkMuted)
            HStack(spacing: 10) {
                BigButton(title: L("scan.backToCamera"), role: .quiet) { dismiss() }
                BigButton(title: L("scan.owned.addSecond"), symbol: "plus.square.on.square") { whereTo = true }
                    .sheet(isPresented: $whereTo) { if let copy { SecondCopySheet(copy: copy) { scan in var scan = scan; scan.barcode = barcode; whereTo = false; dismiss(); addSecond?(scan) }.modifier(CoverChild()) } }
            }
        }
        .padding(16).background(.bar)
    }
}

extension View {
    /// Asks before a copy goes, naming what goes with it.
    func removal(of copy: Binding<Copy?>, done: @escaping () -> Void = {}) -> some View { modifier(Removal(copy: copy, done: done)) }
}

private struct Removal: ViewModifier {
    @Binding var copy: Copy?
    var done: () -> Void
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        content.confirmationDialog(L("remove.copyTitle"), isPresented: .init(get: { copy != nil }, set: { if !$0 { copy = nil } }), titleVisibility: .visible, presenting: copy) { copy in
            Button(L("remove.removeCopy"), role: .destructive) { done(); model.remove(copy: copy) }
            Button(L("remove.keep"), role: .cancel) {}
        } message: { Text(what($0)) }
    }
    private func what(_ copy: Copy) -> String {
        var goes: [String] = []
        if copy.condition != nil || copy.sleeveCondition != nil { goes.append(L("remove.condition")) }
        if let paid = copy.pricePaidCents { goes.append("\(L("remove.paid")) \(Money.display(paid, copy.currency, fraction: true))") }
        if let rating = copy.rating { goes.append("\(L("remove.rating")) \(Rating.stars(rating).replacingOccurrences(of: "☆", with: ""))") }
        if copy.notes?.trimmed.nilIfEmpty != nil { goes.append(L("remove.note")) }
        if let count = model.photos[copy.id]?.count { goes.append(L("remove.photos", count: count)) }
        let others = model.siblings(of: copy).count
        let name = [model.release(copy)?.title, copy.format(in: model.release(copy)).label].compactMap { $0 }.joined(separator: " · ")
        return [name, goes.isEmpty ? nil : "\(L("remove.goesWithIt")): \(goes.joined(separator: ", "))", others > 0 ? L("remove.othersStay", count: others) : nil].compactMap { $0 }.joined(separator: "\n")
    }
}

struct RecordPage: View {
    var copy: Copy
    var night: Bool
    var go: (String) -> Void
    @Environment(AppModel.self) private var model
    @State private var enlarged = false

    private var release: Release? { model.release(copy) }
    private var chrome: CoverChrome { .of(release?.coverTheme, night: night) }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Button { enlarged = true } label: { SleeveMark(format: copy.format(in: release), sources: model.art(copy), title: release?.title, large: true) }
                    .buttonStyle(.plain).disabled(model.art(copy).isEmpty).frame(maxWidth: 300).accessibilityLabel(L("wishlist.viewCover")).accessibilityHidden(false)
                VStack(spacing: 4) {
                    Text(release?.title.nilIfEmpty ?? L("conflict.untitled")).font(.recordTitle).tracking(-0.4).accessibilityAddTraits(.isHeader)
                    if let name = release?.artistName, !name.isEmpty { ArtistLink(name: name, color: chrome.accent) }
                }
                .multilineTextAlignment(.center).padding(.horizontal, 28).padding(.top, 32)
                StarPicker(rating: .init(get: { copy.rating }, set: { value in model.edit(copy.id) { $0.rating = value } }), size: 21, color: chrome.accent, empty: chrome.muted.opacity(0.6), spacing: 36)
                    .padding(.top, 8)
                Facts(facts: facts, chrome: chrome).padding(.top, 14)
                notes.padding(.horizontal, 20).padding(.top, 26)
                TracklistSection(releaseId: copy.releaseId ?? release?.id, chrome: chrome, trackCount: release?.trackCount, discCount: release?.discCount).padding(.horizontal, 20).padding(.top, 30)
                also
                Text(L("record.added", ["date": Dates.medium(ms: copy.createdAt)])).font(.footnote).foregroundStyle(chrome.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 30)
            }
            .frame(maxWidth: 560).frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 40)
        }
        .foregroundStyle(chrome.ink)

        .environment(\.colorScheme, chrome.scheme ?? (night ? .dark : .light))
        .fullScreenCover(isPresented: $enlarged) { CoverFullScreen(source: model.art(copy).first) }
    }

    private var facts: [Fact] {
        let format = copy.format(in: release), parts = format.parts
        var out: [Fact] = []
        if let grade = copy.condition { out.append(.init(parts.0, grade.short, grade.label)) }
        if let grade = copy.sleeveCondition { out.append(.init(parts.1, grade.short, grade.label)) }
        if let paid = copy.pricePaidCents { out.append(.init(L("detail.paid"), Money.display(paid, copy.currency, fraction: true), ISODay.date(copy.purchasedOn).map(Dates.medium) ?? "")) }
        else if let day = ISODay.date(copy.purchasedOn) { out.append(.init(L("detail.bought"), String(copy.purchasedOn!.prefix(4)), Dates.medium(day))) }
        out.append(.init(L("manual.format"), format.label, release?.country ?? ""))
        if let year = release?.year { out.append(.init(L("manual.year"), String(year), release?.label ?? "")) } else if let label = release?.label { out.append(.init(L("manual.label"), label, "")) }
        if let number = release?.catalogNumber { out.append(.init(L("manual.catalogNumber"), number, "")) }
        if let shop = copy.purchasedAt { out.append(.init(L("detail.where"), shop, "")) }
        return out
    }

    @ViewBuilder private var notes: some View {
        VStack(spacing: 12) {
            if let note = copy.notes?.nilIfEmpty {
                Text(note).font(.callout).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    .padding(.horizontal, 18).padding(.vertical, 15).background(chrome.surface, in: .rect(cornerRadius: 24))
            }
            if let other = copy.notesConflict {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("detail.conflict.title")).font(.footnote.weight(.semibold)).foregroundStyle(chrome.accent)
                    Text(other).font(.callout)
                    HStack {
                        Button(L("detail.conflict.keepThis")) { model.settleNotes(copy.id, other) }
                        Button(L("detail.conflict.keepMine")) { model.settleNotes(copy.id, copy.notes) }
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(18).background(chrome.surface, in: .rect(cornerRadius: 24))
                .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(chrome.accent, lineWidth: 1) }
            }
        }
    }

    @ViewBuilder private var also: some View {
        let siblings = model.siblings(of: copy)
        if !siblings.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("detail.otherCopies")).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Card(fill: chrome.surface) {
                    ForEach(siblings) { other in
                        let r = model.release(other)
                        Button { go(other.id) } label: {
                            HStack(spacing: 14) {
                                SleeveMark(format: other.format(in: r), sources: model.art(other), title: r?.title).frame(width: 58)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(other.format(in: r).label).font(.body.weight(.semibold))
                                    Text([r?.year.map(String.init), r?.label, other.condition?.label].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(chrome.muted).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Chevron()
                            }
                            .padding(.horizontal, 16).padding(.vertical, 11).contentShape(.rect)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 30)
        }
    }
}

struct Fact: Identifiable {
    var key: String, value: String, note: String
    var id: String { key }
    init(_ key: String, _ value: String, _ note: String) { (self.key, self.value, self.note) = (key, value, note) }
}

struct Facts: View {
    var facts: [Fact]
    var chrome: CoverChrome
    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) { row.padding(.horizontal, 12) }.scrollIndicators(.hidden)
        }
    }
    private var row: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(facts) { fact in
                if fact.id != facts.first?.id { Rectangle().fill(chrome.ink.opacity(0.13)).frame(width: 0.5, height: 50).padding(.top, 5) }
                VStack(spacing: 3) {
                    Text(fact.key).font(.caption).foregroundStyle(chrome.muted)
                    Text(fact.value).font(.title3.weight(.semibold))
                    Text(fact.note.nilIfEmpty ?? " ").font(.caption).foregroundStyle(chrome.muted)
                }
                .lineLimit(1).padding(.horizontal, 15).frame(maxWidth: 190).fixedSize()
                .accessibilityElement(children: .combine)
            }
        }
    }
}

extension Format {
    /// What is graded: the thing that plays, and what it comes in.
    var parts: (String, String) {
        switch self {
        case .cd: (L("record.part.disc"), L("record.part.case"))
        case .cassette: (L("record.part.tape"), L("record.part.card"))
        default: (L("record.part.record"), L("record.part.sleeve"))
        }
    }
}

/// Finds the artist by name and opens their records.
struct ArtistLink: View {
    var name: String
    var color: Color = .accent
    @State private var found: Artist?
    @State private var looking = false
    @State private var failed = false
    var body: some View {
        Button {
            guard !looking else { return }
            looking = true
            Task {
                let all = try? await Catalogue.artists(name, limit: 8)
                found = all?.first { Seek.fold($0.name) == Seek.fold(name) } ?? all?.first
                (failed, looking) = (found == nil, false)
            }
        } label: {
            HStack(spacing: 6) { Text(name); if looking { ProgressView().controlSize(.small) } }.font(.body.weight(.semibold)).foregroundStyle(color).padding(.horizontal, 8).frame(minHeight: 32).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .navigationDestination(item: $found) { ArtistScreen(artist: $0) }
        .alert(L("artists.unreachable"), isPresented: $failed) { Button(L("photos.refusal.ok"), role: .cancel) {} }
    }
}

struct CoverFullScreen: View {
    var source: ArtSource?
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = 1.0
    @GestureState private var pinch = 1.0
    @State private var pull = CGSize.zero
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(1 - min(0.7, abs(pull.height) / 500)).ignoresSafeArea().onTapGesture { dismiss() }
            GeometryReader { proxy in
                Artwork(sources: [source].compactMap { $0 }, points: 800) { _ in Color.clear }
                    .frame(width: proxy.size.width, height: proxy.size.width).clipped().scaleEffect(max(1, zoom * pinch)).offset(pull).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }.onEnded { value in withAnimation(.snappy) { zoom = min(5, max(1, zoom * value.magnification)) } })
                    .simultaneousGesture(DragGesture().onChanged { pull = $0.translation }.onEnded { value in
                        if zoom == 1, abs(value.translation.height) > 120 { dismiss() } else { withAnimation(.snappy) { pull = .zero } }
                    })
                    .onTapGesture(count: 2) { withAnimation(.snappy) { zoom = zoom > 1 ? 1 : 2.5 } }
            }
            GlassButton(symbol: "xmark", label: L("common.close")) { dismiss() }.padding(16)
        }
        .environment(\.colorScheme, .dark).presentationBackground(.clear).statusBarHidden()
    }
}
