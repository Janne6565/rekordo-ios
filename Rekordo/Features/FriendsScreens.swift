import SwiftUI

@MainActor @Observable
final class FriendsModel {
    var overview: FriendsOverview?
    var activity: [ActivityEntry]?
    var handle: String??
    var unreachable = false
    var results: [Person] = []
    var searched = false

    func load() async {
        do {
            let sharing = try await FriendsAPI.sharing()
            handle = .some(sharing.handle)
            guard sharing.handle != nil else { return }
            async let people = FriendsAPI.overview()
            async let feed = FriendsAPI.activity()
            let (a, b) = try await (people, feed)
            withAnimation { (overview, activity, unreachable) = (a, b, false) }
        } catch { if !Task.isCancelled { unreachable = overview == nil } }
    }

    func search(_ text: String) async {
        let term = text.trimmed.replacingOccurrences(of: "@", with: "")
        guard term.count >= 3 else { (results, searched) = ([], false); return }
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        if let found = try? await FriendsAPI.search(term), !Task.isCancelled { (results, searched) = (found, true) }
    }

    func ask(_ person: Person) async {
        guard let handle = person.handle, (try? await FriendsAPI.ask(handle)) != nil else { return }
        if let at = results.firstIndex(of: person) { results[at].relationship = .sent }
        await load()
    }

    func answer(_ request: FriendRequest, accept: Bool, _ model: AppModel) async {
        guard (try? await FriendsAPI.answer(request.id, accept: accept)) != nil else { return }
        withAnimation { overview?.incoming.removeAll { $0.id == request.id } }
        if accept { await Priming.offer(model, friend: request.from.name) }
        await load()
    }
}

/// Asks about notifications once, at the moment one would have been useful.
@MainActor
enum Priming {
    static func offer(_ model: AppModel, friend: String?) async {
        guard model.cover == nil, model.record == nil, !model.firstSyncPending, await PushRegistration.permission() == .askable, model.store.claimOnce("pushPrimingSeen") else { return }
        model.cover = .priming(friend: friend)
    }
}

struct FriendsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var friends = FriendsModel()
    @State private var people = false
    @State private var query = ""
    @State private var searching = false
    @State private var recent: [RecentCollector] = []
    @State private var opened: ActivityEntry?

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.friendsPath) {
            ScrollView { content.padding(.top, 8).padding(.bottom, 30) }
                .scrollDismissesKeyboard(.immediately)
                .refreshable { await friends.load() }
                .page()
                .tabTitle(L("nav.friends"), friends.overview.map { L("friends.countLine", count: $0.friends.count) } ?? "")
                .searchable(text: $query, isPresented: $searching, prompt: L("friends.searchPlaceholder")).textInputAutocapitalization(.never).autocorrectionDisabled()
                .navigationDestination(for: FriendRoute.self) { ProfileScreen(route: $0) }
        }
        .task(id: query) { await friends.search(query) }
        .task(id: model.user?.id) {
            guard model.user != nil else { friends.overview = nil; friends.activity = nil; friends.handle = nil; return }
            await friends.load()
            if let count = friends.overview?.friends.count, count > 0 { await Priming.offer(model, friend: nil) }
        }
        .onChange(of: searching, initial: true) { recent = model.store.recentCollectors }
        .onChange(of: model.tab) { _, tab in if tab == .friends, model.user != nil { Task { await friends.load() } } }
        .sheet(item: $opened) { entry in ActivitySheet(entry: entry) { route in opened = nil; model.friendsPath.append(route) }.modifier(CoverChild()) }
        .badgeCount(friends.overview?.incoming.count ?? 0)
    }

    @ViewBuilder private var content: some View {
        if searching || !query.isEmpty { search } else {
            switch model.session {
            case .restoring: ProgressView(L("session.checking")).padding(.top, 120).frame(maxWidth: .infinity)
            case .unreachable: OfflineSession()
            case .signedOut: guest
            case .signedIn:
                switch friends.handle {
                case .none:
                    if friends.unreachable { EmptyState(symbol: "wifi.slash", title: L("artists.unreachable"), message: L("add.failed")) { BigButton(title: L("common.tryAgain"), role: .quiet) { Task { await friends.load() } } }.padding(.top, 90) }
                    else { ProgressView().padding(.top, 120).frame(maxWidth: .infinity) }
                case .some(.none): ClaimHandle { Task { await friends.load() } }.padding(.top, 30)
                case .some(.some): signedIn
                }
            }
        }
    }

    private var guest: some View {
        EmptyState(symbol: "person.2", title: L("friends.signedOut.title"), message: L("friends.signedOut.body")) {
            BigButton(title: L("friends.search"), symbol: "magnifyingglass") { searching = true }
            BigButton(title: L("friends.signedOut.action"), role: .plain) { model.tab = .you }
            Text(L("friends.signedOut.invitation")).font(.footnote).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center).padding(.top, 14)
        }
        .padding(.top, 70)
    }

    private var signedIn: some View {
        VStack(spacing: 0) {
            Picker(L("friends.title"), selection: $people.animation()) { Text(L("friends.activity")).tag(false); Text(L("friends.people")).tag(true) }.pickerStyle(.segmented).controlSize(.large).padding(.horizontal, 16)
            ForEach(friends.overview?.incoming ?? []) { request in RequestCard(request: request) { accept in await friends.answer(request, accept: accept, model) }.padding(.horizontal, 16).padding(.top, 16) }
            if people { list } else { feed }
        }
    }

    @ViewBuilder private var list: some View {
        let all = friends.overview?.friends ?? []
        if all.isEmpty { EmptyState(symbol: "person.2", title: L("friends.noneYet.title"), message: L("friends.noneYet.body")) { BigButton(title: L("friends.search"), role: .quiet) { searching = true } }.padding(.top, 70) }
        ForEach(all) { row($0) }.padding(.top, 8)
        if let sent = friends.overview?.outgoing, !sent.isEmpty {
            Heading(L("friends.state.requested")).padding(.top, 24)
            ForEach(sent) { row($0) }
        }
    }

    @ViewBuilder private var search: some View {
        if query.trimmed.isEmpty {
            if recent.isEmpty { EmptyState(symbol: "at", title: L("friends.recentEmpty.title"), message: L("friends.recentEmpty.body")) {}.padding(.top, 70) } else {
                HStack {
                    Text(L("friends.recent")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted)
                    Spacer()
                    Button(L("friends.recentClear")) { model.store.forgetCollectors(); withAnimation { recent = [] } }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .padding(.horizontal, 20)
                ForEach(recent) { entry in
                    HStack {
                        Button { model.friendsPath.append(FriendRoute(handle: entry.handle)) } label: {
                            PersonLine(name: entry.displayName ?? entry.handle, avatar: entry.avatarUrl, detail: ["@\(entry.handle)", entry.copyCount.map { L("friends.copies", count: $0) }, entry.seenAt.map { L("friends.recentSeen", ["when": Dates.ago(ms: $0)]) }].compactMap { $0 }.joined(separator: " · "))
                        }
                        .buttonStyle(PressStyle())
                        Button { model.store.forgetCollector(entry.handle); withAnimation { recent = model.store.recentCollectors } } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Color.inkSubtle).frame(width: 44, height: 44).contentShape(.rect) }
                            .buttonStyle(.plain).accessibilityLabel(L("friends.recentForget", ["name": entry.displayName ?? entry.handle]))
                    }
                    .padding(.horizontal, 20).padding(.vertical, 6)
                }
            }
        } else if friends.results.isEmpty, friends.searched { Text(L("friends.signedOut.noMatches")).foregroundStyle(Color.inkMuted).padding(.top, 90).frame(maxWidth: .infinity) }
        else { ForEach(friends.results) { row($0) } }
    }

    private func row(_ person: Person) -> some View {
        HStack {
            Button { model.friendsPath.append(FriendRoute(handle: person.handle ?? "")) } label: {
                PersonLine(name: person.name, avatar: person.avatarUrl, detail: [person.handle.map { "@\($0)" }, person.copyCount.map { L("friends.copies", count: $0) }].compactMap { $0 }.joined(separator: " · "), locked: person.collectionPrivate)
            }
            .buttonStyle(PressStyle()).disabled(person.handle == nil)
            if model.user != nil {
                switch person.relationship {
                case .sent?: Text(L("friends.state.requested")).font(.footnote).foregroundStyle(Color.inkMuted)
                case .me?: Text(L("friends.state.you")).font(.footnote).foregroundStyle(Color.inkMuted)
                case .friends?, .received?: Chevron()
                default: if person.relationship != nil { Button(L("friends.state.add")) { Task { await friends.ask(person) } }.buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold)) }
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    @ViewBuilder private var feed: some View {
        if let entries = friends.activity {
            if entries.isEmpty { EmptyState(title: L("friends.feedEmpty.title"), message: L("friends.feedEmpty.body")) { BigButton(title: L("friends.search"), role: .quiet) { searching = true } }.padding(.top, 70) }
            let days = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.occurredAt) }.sorted { $0.key > $1.key }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(days, id: \.key) { day, rows in
                    Text(Dates.day(day)).font(.title3.weight(.semibold)).padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                    ForEach(rows) { entry in FeedRow(entry: entry) { opened = entry } profile: { if let handle = entry.actor.handle { model.friendsPath.append(FriendRoute(handle: handle)) } } }
                }
            }
        } else { ProgressView().padding(.top, 90).frame(maxWidth: .infinity) }
    }
}

private struct BadgeCount: ViewModifier {
    var count: Int
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View { content.onChange(of: count, initial: true) { model.requests = count } }
}
private extension View { func badgeCount(_ count: Int) -> some View { modifier(BadgeCount(count: count)) } }

struct OfflineSession: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        EmptyState(symbol: "wifi.slash", title: L("session.offline.title"), message: L("session.offline.body")) { BigButton(title: L("common.tryAgain"), role: .quiet) { model.restore() } }.padding(.top, 80)
    }
}

private struct PersonLine: View {
    var name: String, avatar: String?, detail: String
    var locked = false
    var body: some View {
        HStack(spacing: 14) {
            Avatar(name: name, url: avatar, size: 48)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.body.weight(.semibold)).lineLimit(1)
                HStack(spacing: 4) { if locked { Image(systemName: "lock.fill").font(.caption2) }; Text(detail).lineLimit(1) }.font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}

private struct RequestCard: View {
    var request: FriendRequest
    var answer: (Bool) async -> Void
    @Environment(AppModel.self) private var model
    @State private var busy = false
    var body: some View {
        VStack(spacing: 14) {
            Button { if let handle = request.from.handle { model.friendsPath.append(FriendRoute(handle: handle)) } } label: {
                HStack(spacing: 14) {
                    Avatar(name: request.from.name, url: request.from.avatarUrl, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(request.from.name) \(L("friends.wants"))").font(.callout.weight(.semibold))
                        Text([request.from.handle.map { "@\($0)" }, request.from.copyCount.map { L("friends.copies", count: $0) }, request.mutualFriends > 0 ? L("friends.mutual", count: request.mutualFriends) : nil].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkMuted)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(PressStyle())
            HStack(spacing: 10) {
                BigButton(title: L("friends.decline"), role: .quiet) { run(false) }
                BigButton(title: L("friends.accept"), busy: busy) { run(true) }
            }
            .disabled(busy)
        }
        .padding(16).background(Color(light: 0xf1ede6, dark: 0x211f1b), in: .rect(cornerRadius: 28))
    }
    private func run(_ accept: Bool) { busy = true; Task { await answer(accept); busy = false } }
}

extension ActivityEntry {
    var count: Int { max(1, copyCount, items.count + hiddenCount) }
    var opens: Bool { !items.isEmpty || count > 1 && kind != .accepted }
    var line: AttributedString {
        let name = actor.name, title = items.first?.title ?? ""
        return switch kind {
        case .copyAdded where count > 1: LRich("friends.line.addedMany", ["name": name, "count": count])
        case .copyAdded: LRich("friends.line.added", ["name": name, "title": title])
        case .wishAdded: LRich("friends.line.wishAdded", ["name": name, "title": title])
        case .wishFulfilled: LRich("friends.line.wishFulfilled", ["name": name, "title": title])
        case .accepted: LRich(byViewer ? "friends.line.acceptedByYou" : "friends.line.accepted", ["name": name])
        }
    }
}

private struct FeedRow: View {
    var entry: ActivityEntry
    var open: () -> Void
    var profile: () -> Void
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { entry.opens ? open() : profile() } label: {
                HStack(alignment: .top, spacing: 14) {
                    Avatar(name: entry.actor.name, url: entry.actor.avatarUrl, size: 44)
                    VStack(alignment: .leading, spacing: 2) { Text(entry.line).font(.callout); Text(Dates.time(entry.occurredAt)).font(.footnote).foregroundStyle(Color.inkMuted) }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            if !entry.items.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(entry.items.prefix(8)) { item in
                            Button { if let handle = entry.actor.handle { model.friendsPath.append(FriendRoute(handle: handle, wishlist: item.isWish, open: item.id)) } } label: {
                                SleeveMark(format: item.format ?? .vinyl, sources: item.art, title: item.title, wished: item.isWish, anyFormat: item.format == nil).frame(width: 112)
                            }
                            .buttonStyle(PressStyle()).accessibilityLabel("\(item.title), \(item.artistName)")
                        }
                    }
                    .padding(.leading, 58).padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}

extension SharedItem {
    var art: [ArtSource] { [previewPhotoId.map(ArtSource.shared), coverArtUrl.flatMap(ArtSource.init)].compactMap { $0 } }
    /// The record itself, without anything the friend said about their copy.
    var release: Release? {
        guard let album = albumId, !ManualID.isManual(album) else { return nil }
        return Release(id: releaseId ?? album, albumId: album, title: title, artistName: artistName, year: year, format: format ?? .other, coverArtUrl: coverArtUrl, cachedAt: nowMs())
    }
}

private struct ActivitySheet: View {
    var entry: ActivityEntry
    var go: (FriendRoute) -> Void
    @Environment(\.dismiss) private var dismiss
    /// What a single record needs, bar included. The first value is a guess until it has been laid out.
    @State private var fitted: CGFloat = 530
    var body: some View {
        let handle = entry.actor.handle, name = entry.actor.name, formats = Dictionary(grouping: entry.items.compactMap(\.format)) { $0 }.mapValues(\.count).sorted { $0.value > $1.value }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        Avatar(name: name, url: entry.actor.avatarUrl, size: 44)
                        VStack(alignment: .leading, spacing: 2) { Text(entry.line).font(.callout); Text(when).font(.footnote).foregroundStyle(Color.inkMuted) }
                    }
                    if entry.count > 1 {
                        if formats.count > 1 { Flow { ForEach(formats, id: \.key) { ChipLabel(text: $0.key.label, count: $0.value) } } }
                        Card {
                            ForEach(entry.items) { item in
                                Button { if let handle { go(FriendRoute(handle: handle, wishlist: item.isWish, open: item.id)) } } label: {
                                    HStack(spacing: 14) {
                                        SleeveMark(format: item.format ?? .vinyl, sources: item.art, title: item.title, wished: item.isWish).frame(width: 62)
                                        VStack(alignment: .leading, spacing: 1) { Text(item.title).font(.body.weight(.semibold)).lineLimit(1); Text([item.artistName, item.format?.label, item.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1) }
                                        Spacer(minLength: 0)
                                        if let at = item.occurredAt { Text(Dates.time(at)).font(.footnote).foregroundStyle(Color.inkMuted) }
                                    }
                                    .padding(14).contentShape(.rect)
                                }
                                .buttonStyle(PressStyle()).disabled(handle == nil)
                            }
                            if entry.hiddenCount > 0 { CardRow(title: L("friends.sheet.hidden", count: entry.hiddenCount), symbol: "eye.slash", tint: .inkMuted) }
                        }
                        if let handle { BigButton(title: L("friends.sheet.openShelf", ["name": name]), role: .quiet) { go(FriendRoute(handle: handle)) } }
                    } else if let item = entry.items.first {
                        VStack(spacing: 4) {
                            SleeveMark(format: item.format ?? .vinyl, sources: item.art, title: item.title, wished: item.isWish, anyFormat: item.format == nil, large: true).frame(maxWidth: 230)
                            Text(item.title).font(.record(26)).multilineTextAlignment(.center).padding(.top, 18)
                            Text([item.artistName, item.year.map(String.init), item.isWish ? nil : item.format?.label].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.inkMuted)
                            if item.isWish { Text(item.format.map { L("friends.sheet.wantedOn", ["format": $0.label]) } ?? L("friends.sheet.anyFormat")).font(.footnote).foregroundStyle(Color.inkMuted) }
                            if entry.kind == .wishFulfilled { Text([L("friends.sheet.wasWished"), entry.wishedSince.flatMap(ISO.date).map { L("friends.sheet.wishedSince", ["date": Dates.medium($0)]) }].compactMap { $0 }.joined(separator: " ")).font(.footnote).foregroundStyle(Color.accent) }
                        }
                        .frame(maxWidth: .infinity)
                        if let handle {
                            BigButton(title: L(item.isWish ? "friends.sheet.viewWishlist" : "friends.sheet.viewShelf", ["name": name])) { go(FriendRoute(handle: handle, wishlist: item.isWish, open: item.id)) }
                            BigButton(title: L("friends.sheet.openProfile", ["name": name]), role: .plain) { go(FriendRoute(handle: handle)) }
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self) { ($0.contentSize.height + $0.contentInsets.top).rounded(.up) } action: { _, next in fitted = next }
            .page(.canvas)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("friends.sheet.close"), systemImage: "xmark") { dismiss() } } }
        }
        // Half the screen cuts a single record off at its button; a list may scroll.
        .presentationDetents([entry.count > 1 ? .medium : .height(fitted), .large])
    }
    private var when: String {
        let times = entry.items.compactMap(\.occurredAt), day = Dates.day(entry.occurredAt)
        if let first = times.min(), let last = times.max(), Dates.time(first) != Dates.time(last) { return L("friends.sheet.span", ["day": day, "from": Dates.time(first), "to": Dates.time(last)]) }
        return L("friends.sheet.at", ["day": day, "time": Dates.time(entry.occurredAt)])
    }
}

struct ClaimHandle: View {
    var done: () -> Void
    @State private var value = ""
    @State private var verdict: HandleVerdict?
    @State private var busy = false
    private var clean: String { value.trimmed.lowercased().replacingOccurrences(of: "@", with: "") }
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "at").font(.system(size: 30, weight: .light)).foregroundStyle(Color.accent)
            Text(L("friends.claim.title")).font(.record(28)).accessibilityAddTraits(.isHeader)
            Text(L("friends.claim.body")).font(.callout).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
            HStack(spacing: 4) {
                Text(verbatim: "@").foregroundStyle(Color.inkMuted)
                TextField(L("friends.handlePlaceholder"), text: $value).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(claim).accessibilityLabel(L("friends.claim.label"))
                if verdict == .ok { Image(systemName: "checkmark").foregroundStyle(Color.accent) }
            }
            .padding(.horizontal, 18).frame(height: 54).background(Color.surface, in: .rect(cornerRadius: 26)).padding(.top, 8)
            Text(L(verdict.map { "friends.claim.reason.\($0.rawValue.lowercased())" } ?? "friends.claim.rules")).font(.footnote).foregroundStyle(verdict == nil || verdict == .ok ? Color.inkMuted : .remove).multilineTextAlignment(.center)
            BigButton(title: L("friends.claim.action", ["handle": clean.isEmpty ? "…" : clean]), busy: busy, action: claim).disabled(verdict != .ok)
        }
        .padding(.horizontal, 20).frame(maxWidth: 480).frame(maxWidth: .infinity)
        .task(id: clean) {
            verdict = nil
            guard !clean.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            let answer = try? await FriendsAPI.availability(clean)
            if !Task.isCancelled { verdict = answer }
        }
    }
    private func claim() {
        guard verdict == .ok, !busy else { return }
        busy = true
        Task { do { _ = try await FriendsAPI.claim(clean); done() } catch { verdict = (try? await FriendsAPI.availability(clean)) ?? verdict }; busy = false }
    }
}

struct ProfileScreen: View {
    var route: FriendRoute
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var profile: Profile?
    @State private var missing = false
    @State private var unreachable = false
    @State private var shelf: [SharedItem]?
    @State private var wishes: [SharedItem]?
    @State private var truncated = false
    @State private var wishlist: Bool
    @State private var onlyMine = false
    @State private var opened: Opened?
    @State private var consumed = false
    @State private var busy = false
    @State private var leaving = false

    struct Opened: Identifiable { var id: String; var items: [SharedItem] }

    init(route: FriendRoute) { self.route = route; _wishlist = State(initialValue: route.wishlist) }

    var body: some View {
        ScrollView {
            if let profile { page(profile) }
            else if missing { EmptyState(symbol: "person.slash", title: L("friendProfile.notFound.title"), message: L("friendProfile.notFound.body", ["handle": route.handle])) {}.padding(.top, 120) }
            else if unreachable { EmptyState(symbol: "wifi.slash", title: L("artists.unreachable"), message: L("add.failed")) { BigButton(title: L("common.tryAgain"), role: .quiet) { Task { await load() } } }.padding(.top, 120) }
            else { ProgressView().padding(.top, 200).frame(maxWidth: .infinity) }
        }
        .refreshable { await load() }
        .page()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let person = profile?.person, let handle = person.handle {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ShareLink(item: URL(string: "\(APIClient.web)/@\(handle)")!) { Label(L("friendProfile.share"), systemImage: "square.and.arrow.up") }
                        if person.relationship == .friends { Button(L("friendProfile.unfriend"), systemImage: "person.badge.minus", role: .destructive) { leaving = true } }
                    } label: { Label(L("record.more"), systemImage: "ellipsis") }
                    .confirmationDialog(L("friendProfile.unfriendTitle", ["name": person.name]), isPresented: $leaving, titleVisibility: .visible) {
                        Button(L("friendProfile.unfriend"), role: .destructive) { act { if let id = person.userId { try await FriendsAPI.unfriend(id) } } }
                    } message: { Text(L("friendProfile.unfriendBody")) }
                }
            }
        }
        .task(id: model.user?.id) { await load() }
        .fullScreenCover(item: $opened) { open in SharedPager(items: open.items, prices: profile?.pricesVisible ?? false, current: open.id).modifier(CoverChild()) }
    }

    private func load() async {
        do {
            let found = try await FriendsAPI.profile(route.handle)
            withAnimation { (profile, missing, unreachable) = (found, false, false) }
            if let handle = found.person.handle { model.store.rememberCollector(RecentCollector(handle: handle, displayName: found.person.displayName, seenAt: nowMs(), copyCount: found.copyCount, avatarUrl: found.person.avatarUrl)) }
            if found.canSeeCollection, let answer = try? await FriendsAPI.collection(route.handle) { withAnimation { (shelf, truncated) = (answer.items, answer.truncated) } }
            if found.canSeeWishlist, var list = try? await FriendsAPI.wishlist(route.handle) {
                let bare = list.filter { $0.coverArtUrl == nil }.compactMap(\.albumId).uniqued
                if !bare.isEmpty, let covers = try? await Catalogue.albumCovers(bare) { for i in list.indices where list[i].coverArtUrl == nil { list[i].coverArtUrl = list[i].albumId.flatMap { covers[$0] } } }
                withAnimation { wishes = list }
            }
            if let id = route.open, !consumed, let items = route.wishlist ? wishes : shelf, items.contains(where: { $0.id == id }) { consumed = true; opened = Opened(id: id, items: items) }
        } catch let error as HTTPError where error.status == 404 { missing = true } catch { if !Task.isCancelled, profile == nil { unreachable = true } }
    }

    private func act(_ work: @escaping () async throws -> Void) { busy = true; Task { try? await work(); await load(); busy = false } }

    private func page(_ profile: Profile) -> some View {
        let person = profile.person, visible = wishlist ? profile.canSeeWishlist : profile.canSeeCollection
        let wanted = Set(model.wishes.map(\.albumId).filter { !$0.isEmpty })
        let matches = person.relationship == .me ? [] : (shelf ?? []).filter { $0.albumId.map(wanted.contains) ?? false }
        return VStack(spacing: 0) {
            Avatar(name: person.name, url: person.avatarUrl, size: 84)
            Text(person.name).font(.record(29)).multilineTextAlignment(.center).padding(.top, 12).accessibilityAddTraits(.isHeader)
            Text([person.handle.map { "@\($0)" }, profile.collectingSince.map { L("friendProfile.collectingSince", ["year": String($0.prefix(4))]) }].compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(Color.inkMuted)
            relationship(profile).padding(.horizontal, 20).padding(.top, 16)
            Picker(L("artists.show"), selection: $wishlist.animation()) {
                Text(verbatim: "\(L("friendProfile.tab.collection")) \(profile.copyCount)").tag(false)
                Text(verbatim: "\(L("friendProfile.tab.wishlist")) \(profile.wishlistCount)").tag(true)
            }
            .pickerStyle(.segmented).controlSize(.large).padding(.horizontal, 16).padding(.top, 16)
            if !visible {
                EmptyState(symbol: "lock", title: L("friendProfile.locked.title"), message: L("friendProfile.locked.body", ["name": person.name, "count": profile.copyCount])) {}.padding(.top, 56)
            } else if let items = wishlist ? wishes : shelf {
                if !wishlist, !matches.isEmpty {
                    Button { withAnimation { onlyMine.toggle() } } label: { Label(onlyMine ? L("friendProfile.showAll") : L("friendProfile.matches", count: matches.count), systemImage: "heart.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent).frame(minHeight: 44) }.buttonStyle(PressStyle()).padding(.top, 8)
                }
                if !wishlist, !items.isEmpty { summary(items) }
                if items.isEmpty { Text(L(wishlist ? "friendProfile.emptyWishlist" : "friendProfile.emptyShelf")).foregroundStyle(Color.inkMuted).padding(.top, 60) }
                grid(onlyMine && !wishlist ? matches : items, wanted, profile.pricesVisible)
            } else { ProgressView().padding(.top, 60) }
        }
        .padding(.top, 8).padding(.bottom, 40)
    }

    private func summary(_ items: [SharedItem]) -> some View {
        let mix = Dictionary(grouping: items.compactMap(\.format)) { $0 }.sorted { $0.value.count > $1.value.count }.map { "\($0.key.label) \($0.value.count)" }.joined(separator: " · ")
        return Text([L("friendProfile.newestFirst"), mix, truncated ? L("friendProfile.countsPartial", ["count": items.count]) : nil].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.top, 10)
    }

    private func grid(_ items: [SharedItem], _ wanted: Set<String>, _ prices: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 16, alignment: .top)], spacing: 21) {
            ForEach(items) { item in
                Button { opened = Opened(id: item.id, items: items) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        SleeveMark(format: item.format ?? .vinyl, sources: item.art, title: item.title, wished: item.isWish, anyFormat: item.format == nil)
                            .overlay(alignment: .bottomLeading) { if !item.isWish, item.albumId.map(wanted.contains) ?? false { Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(Color.accent).frame(width: 24, height: 24).background(.regularMaterial, in: .circle).padding(5) } }
                            .padding(.bottom, 6)
                        Text(item.title).font(.footnote.weight(.semibold))
                        Text(item.artistName).font(.caption).foregroundStyle(Color.inkMuted)
                        StarLine(rating: item.rating)
                        if prices, let paid = item.pricePaidCents { Text(Money.display(paid, item.currency ?? "EUR")).font(.caption).foregroundStyle(Color.inkMuted) }
                    }
                    .lineLimit(1)
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 20).padding(.top, 20)
    }

    @ViewBuilder private func relationship(_ profile: Profile) -> some View {
        if model.user == nil {
            VStack(spacing: 4) { Button(L("friendProfile.askSignedOut")) { model.tab = .you }.font(.subheadline.weight(.semibold)).multilineTextAlignment(.center) }
        } else {
            switch profile.person.relationship {
            case .me?, nil: EmptyView()
            case .friends?: Label(L("friends.state.friends"), systemImage: "person.fill.checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted)
            case .sent?: Label(L("friends.state.requested"), systemImage: "clock").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted)
            case .received?:
                HStack(spacing: 10) {
                    BigButton(title: L("friends.decline"), role: .quiet) { answer(profile, false) }
                    BigButton(title: L("friends.accept"), symbol: "person.badge.plus", busy: busy) { answer(profile, true) }
                }
            default: BigButton(title: L("friendProfile.ask"), symbol: "person.badge.plus", busy: busy) { act { try await FriendsAPI.ask(route.handle) } }.frame(maxWidth: 320)
            }
        }
    }
    private func answer(_ profile: Profile, _ accept: Bool) {
        guard let id = profile.pendingRequestId else { return }
        act { try await FriendsAPI.answer(id, accept: accept); if accept { await Priming.offer(model, friend: profile.person.name) } }
    }
}

/// Somebody else's record. Read only, and with nothing they did not share.
private struct SharedPager: View {
    var items: [SharedItem]
    var prices: Bool
    @State var current: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Pager(ids: items.map(\.id), current: $current) { id in if let item = items.first(where: { $0.id == id }) { page(item) } }
                .page()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button(L("common.close"), systemImage: "xmark") { dismiss() } }
                    if let release = items.first(where: { $0.id == current })?.release {
                        let wish = model.wishes.first { $0.albumId == release.albumId }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(L(wish == nil ? "wishlist.addToWishlist" : "wishlist.onWishlist"), systemImage: wish == nil ? "heart" : "heart.fill") {
                                if let wish { model.remove(wish: wish) } else { model.addWish(release, pressingKnown: false, format: nil) }
                            }
                            .tint(.accent).sensoryFeedback(.selection, trigger: wish == nil)
                        }
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    private func page(_ item: SharedItem) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                SleeveMark(format: item.format ?? .vinyl, sources: item.art, title: item.title, wished: item.isWish, anyFormat: item.format == nil, large: true).frame(maxWidth: 300)
                Text(item.title).font(.recordTitle).multilineTextAlignment(.center).padding(.top, 32).padding(.horizontal, 28).accessibilityAddTraits(.isHeader)
                ArtistLink(name: item.artistName).padding(.top, 4)
                Facts(facts: facts(item), chrome: .plain).padding(.top, 16)
                TracklistSection(releaseId: item.releaseId ?? item.albumId, shared: true).padding(.horizontal, 20).padding(.top, 30)
            }
            .frame(maxWidth: 560).frame(maxWidth: .infinity).padding(.top, 12).padding(.bottom, 40)
        }
    }
    private func facts(_ item: SharedItem) -> [Fact] {
        var out: [Fact] = []
        if item.isWish { out.append(.init(L("sharedDetail.wanted"), item.format?.label ?? L("wishlist.anyFormat"), "")) } else if let format = item.format {
            if let grade = item.condition { out.append(.init(format.parts.0, grade.short, grade.label)) }
            if let grade = item.sleeveCondition { out.append(.init(format.parts.1, grade.short, grade.label)) }
            out.append(.init(L("sharedDetail.format"), format.label, ""))
        }
        if let year = item.year { out.append(.init(L("sharedDetail.year"), String(year), "")) }
        if let rating = item.rating { out.append(.init(L("sharedDetail.rating"), Rating.stars(rating), "")) }
        if prices, let paid = item.pricePaidCents { out.append(.init(L("sharedDetail.paid"), Money.display(paid, item.currency ?? "EUR", fraction: true), "")) }
        return out
    }
}
