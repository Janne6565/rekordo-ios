import SwiftUI

enum YouRoute: Hashable { case account, email, sharing, notifications, storage, exports, legal, document(String) }

struct YouScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = "system"
    @State private var currency = "EUR"
    @State private var syncOn = true
    @State private var searches = 0
    @State private var sharing: SharingSettings?
    @State private var storage: StorageUsage?
    @State private var leaving = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.youPath) {
            ScrollView {
                VStack(spacing: 18) {
                    switch model.session {
                    case .signedIn(let user): profile(user)
                    case .signedOut: SignInCard()
                    case .restoring: Notice(symbol: "ellipsis", message: L("session.checking"))
                    case .unreachable: Notice(symbol: "wifi.slash", title: L("session.offline.title"), message: L("session.offline.body"), action: L("common.tryAgain")) { model.restore() }
                    }
                    if !model.copies.isEmpty { ShelfSummary() }
                    if model.user != nil {
                        Card {
                            link(.sharing, L("sharing.title"), "person.2", value: sharing.map { L("you.visibility.\($0.collection.rawValue)") })
                            link(.notifications, L("notifications.title"), "bell")
                        }
                    }
                    records
                    preferences
                    if model.user != nil {
                        VStack(spacing: 8) {
                            Button { leaving = true } label: { Text(L("auth.signOut")).font(.body.weight(.semibold)).foregroundStyle(Color.remove).frame(maxWidth: .infinity, minHeight: 54).background(Color.surface, in: .rect(cornerRadius: 26)).contentShape(.rect) }
                                .buttonStyle(PressStyle())
                                .confirmationDialog(L("auth.signOut"), isPresented: $leaving) { Button(L("auth.signOut"), role: .destructive) { Task { await model.signOut() } } } message: { Text(L("auth.signOutKeepsData")) }
                            Text(L("auth.signOutKeepsData")).font(.footnote).foregroundStyle(Color.inkMuted)
                        }
                    }
                    Text(verbatim: "Rekordo \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))").font(.footnote).foregroundStyle(Color.inkMuted).padding(.top, 8)
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 40).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .page(.canvas)
            .tabTitle(model.user == nil ? L("nav.you") : "", ground: .canvas)
            .refreshable { await model.refreshAccount(); await model.syncNow(); await load() }
            .navigationDestination(for: YouRoute.self) { route in
                switch route {
                case .account: AccountScreen()
                case .email: ChangeEmailScreen()
                case .sharing: SharingScreen()
                case .notifications: NotificationsScreen()
                case .storage: StorageScreen()
                case .exports: ExportsScreen()
                case .legal: LegalScreen()
                case .document(let id): if let document = LegalDocument.all.first(where: { $0.id == id }) { LegalText(document: document) } else { Text(L("legal.unknownDocument")) }
                }
            }
        }
        .onChange(of: model.tab, initial: true) { read() }
        .onChange(of: model.youPath) { _, path in if path.isEmpty { read(); Task { await load() } } }
        .task(id: model.user?.id) { await load() }
        // A sync can have taken photos up, which moves the storage line.
        .onChange(of: model.lastSyncedAt) { Task { await load() } }
    }

    private func read() { (currency, syncOn, searches) = (model.store.defaultCurrency, model.store.syncEnabled, model.store.recentSearches.count) }
    private func load() async {
        guard model.user != nil else { (sharing, storage) = (nil, nil); return }
        sharing = (try? await FriendsAPI.sharing()) ?? sharing
        storage = (try? await AuthAPI.storage()) ?? storage
    }

    private func profile(_ user: AccountUser) -> some View {
        NavigationLink(value: YouRoute.account) {
            HStack(spacing: 16) {
                Avatar(name: user.name, url: user.avatarUrl, size: 72)
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.name).font(.record(29)).lineLimit(1).minimumScaleFactor(0.7)
                    Text([sharing?.handle.map { "@\($0)" }, L("profile.collectingSince", ["year": String(user.createdAt.prefix(4))])].compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(Color.inkMuted)
                    if user.emailVerified == false { Text(L("account.confirmEmail.notYet")).font(.footnote).foregroundStyle(Color.accent) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Chevron()
            }
            .padding(.horizontal, 4).padding(.vertical, 6).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }

    private func link(_ route: YouRoute, _ title: String, _ symbol: String, detail: String? = nil, value: String? = nil) -> some View {
        NavigationLink(value: route) {
            CardRow(title: title, detail: detail, symbol: symbol) { HStack(spacing: 8) { if let value { Text(value).foregroundStyle(Color.inkMuted) }; Chevron() } }
        }
        .buttonStyle(PressStyle())
    }

    private var records: some View {
        Card {
            if model.user != nil {
                CardRow(title: L("you.sync"), detail: syncLine, symbol: "arrow.triangle.2.circlepath") {
                    Toggle(L("settings.sync.title"), isOn: .init(get: { syncOn }, set: { on in if model.store.set("syncEnabled", on ? "true" : "false") { syncOn = on; if on { Task { await model.syncNow() } } } })).labelsHidden().tint(.accent)
                }
                link(.storage, L("account.storage.photosLabel"), "photo", value: storage.map { L("account.storage.ofQuota", ["used": Megabytes.text($0.usedBytes), "quota": Megabytes.text($0.quotaBytes)]) })
            } else {
                CardRow(title: L("you.onlyHere"), detail: L("settings.sync.anonymous", count: model.copies.count), symbol: "iphone")
            }
            link(.exports, L("export.title"), "square.and.arrow.up", detail: L("export.body"))
        }
    }
    private var syncLine: String {
        if model.firstSyncPending { return L("settings.sync.waiting") }
        return model.lastSyncedAt.map { L("settings.sync.lastSynced", ["when": Dates.ago(ms: $0)]) } ?? L("settings.sync.never")
    }

    private var preferences: some View {
        Card {
            menu(L("legal.appearance.title"), "circle.lefthalf.filled", value: L("you.appearance.\(appearance)")) {
                Picker(L("legal.appearance.title"), selection: $appearance) { ForEach(["system", "light", "dark"], id: \.self) { Text(L("you.appearance.\($0)")).tag($0) } }
            }
            menu(L("settings.currency.title"), "eurosign.circle", value: Currency.chip(currency)) {
                Section(L("settings.currency.sheetFootnote")) {
                    Picker(L("settings.currency.title"), selection: .init(get: { currency }, set: { if model.store.set("defaultCurrency", $0) { currency = $0 } })) { ForEach(Currency.allCases) { Text(Currency.chip($0.rawValue)).tag($0.rawValue) } }
                }
            }
            // The language is the system's own per-app setting.
            Button { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } } label: {
                CardRow(title: L("settings.appLanguage.title"), symbol: "globe") { HStack(spacing: 8) { Text(L("settings.language.\(L10n.language)")).foregroundStyle(Color.inkMuted); Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSubtle) } }
            }
            .buttonStyle(PressStyle())
            if searches > 0 {
                CardRow(title: L("settings.searches.title"), detail: L("settings.searches.bodyPhone", count: searches), symbol: "clock.arrow.circlepath") {
                    Button(L("settings.searches.clear")) { if model.store.clearRecentSearches() { withAnimation { searches = 0 } } }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent).frame(minHeight: 44)
                }
            }
            link(.legal, L("legal.title"), "doc.text")
        }
    }
    private func menu(_ title: String, _ symbol: String, value: String, @ViewBuilder _ content: () -> some View) -> some View {
        Menu(content: content) {
            CardRow(title: title, symbol: symbol) { HStack(spacing: 8) { Text(value).foregroundStyle(Color.inkMuted); Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkSubtle) } }
        }
        .buttonStyle(PressStyle())
    }
}

enum Megabytes {
    static func text(_ bytes: Int) -> String { (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(0...1)).locale(L10n.locale)) }
}

/// What the shelf adds up to.
private struct ShelfSummary: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let formats = Dictionary(grouping: model.copies) { $0.format(in: model.release($0)) }.mapValues(\.count).sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }
        let spend = CurrencySpend.of(model.copies)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("profile.copies", count: model.copies.count)).font(.title3.weight(.semibold))
                Spacer()
                Text(L("you.releases", count: Set(model.copies.map { model.album(of: $0) ?? $0.id }).count)).font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            GeometryReader { proxy in
                let room = proxy.size.width - CGFloat(max(0, formats.count - 1)) * 2
                HStack(spacing: 2) { ForEach(formats, id: \.key) { Rectangle().fill(Self.color($0.key)).frame(width: max(3, room * CGFloat($0.value) / CGFloat(model.copies.count))) } }
            }
            .frame(height: 18).clipShape(.rect(cornerRadius: 6)).padding(.top, 14).accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 0) {
                ForEach(formats, id: \.key) { format, count in
                    HStack(spacing: 9) {
                        RoundedRectangle(cornerRadius: 3.5).fill(Self.color(format)).frame(width: 11, height: 11)
                        Text(format.label).lineLimit(1)
                        Text(count, format: .number).foregroundStyle(Color.inkMuted)
                    }
                    .font(.callout).frame(minHeight: 40).accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 8)
            ForEach(spend) { line in
                HStack(alignment: .top) {
                    figure(Money.display(line.totalCents, line.currency), spend.count > 1 ? L("profile.totalSpentIn", ["currency": line.currency]) : L("you.spentOn", count: line.copies))
                    figure(Money.display(line.totalCents / max(1, line.copies), line.currency), spend.count > 1 ? L("profile.averageIn", ["currency": line.currency]) : L("profile.averagePerCopy"))
                }
                .padding(.vertical, 12).overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 0.5) }
            }
        }
        .padding(EdgeInsets(top: 18, leading: 18, bottom: 8, trailing: 18)).background(Color.surface, in: .rect(cornerRadius: 26))
    }
    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(value).font(.body.weight(.semibold)); Text(label).font(.footnote).foregroundStyle(Color.inkMuted) }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
    static func color(_ format: Format) -> Color {
        switch format {
        case .vinyl: .accent
        case .cd: Color(light: 0xc98f6f, dark: 0xa8714f)
        case .cassette: Color(light: 0x6f665a, dark: 0x8d8478)
        default: Color(light: 0xc4bbae, dark: 0x5b554c)
        }
    }
}

struct StorageScreen: View {
    @Environment(AppModel.self) private var model
    @State private var usage: StorageUsage?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let usage, usage.quotaBytes > 0 { meter(usage) }
                else if loaded { Notice(symbol: "wifi.slash", title: L("account.storage.offlineFigure"), message: L("account.storage.offline.body")) }
                else { ProgressView().frame(maxWidth: .infinity).padding(.top, 60) }
            }
            .padding(.horizontal, 16).padding(.top, 14)
        }
        .page(.canvas).navigationTitle(L("account.storage.photosLabel")).refreshable { await load() }.task { await load() }
    }
    private func load() async { usage = (try? await AuthAPI.storage()) ?? usage; loaded = true }

    private func meter(_ u: StorageUsage) -> some View {
        let quota = Megabytes.text(u.quotaBytes), left = u.quotaBytes - u.usedBytes, room = max(0, left) / 320_000, over = left < 0
        let words = u.photoCount == 0 ? L("account.storage.empty.body")
            : over ? L("account.storage.over.body", ["over": Megabytes.text(-left), "quota": quota])
            : room == 0 ? L("account.storage.full.body")
            : left < 3 * 1_048_576 ? L("account.storage.nearlyFull.body", count: room) : L("account.storage.sharedShort.body", ["quota": quota])
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(u.photoCount == 0 ? L("account.storage.empty.title") : L("account.storage.photos", count: u.photoCount)).font(.title3.weight(.semibold))
                Spacer()
                Text(u.photoCount == 0 ? L("account.storage.free", ["mb": Megabytes.text(max(0, left))]) : L("account.storage.ofQuota", ["used": Megabytes.text(u.usedBytes), "quota": quota])).font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.fillStrong)
                    Rectangle().fill(over || room == 0 ? Color.remove : .accent).frame(width: proxy.size.width * min(1, CGFloat(u.usedBytes) / CGFloat(u.quotaBytes)))
                    if over { Rectangle().fill(Color.surface).frame(width: 2).offset(x: proxy.size.width * CGFloat(u.quotaBytes) / CGFloat(u.usedBytes)) }
                }
            }
            .frame(height: 12).clipShape(.capsule).accessibilityHidden(true)
            Text(words).font(.footnote).foregroundStyle(Color.inkMuted)
        }
        .padding(18).background(Color.surface, in: .rect(cornerRadius: 26))
    }
}

struct SharingScreen: View {
    @Environment(AppModel.self) private var model
    @State private var settings: SharingSettings?
    @State private var unreachable = false
    @State private var failed = false
    @State private var copied: String?

    var body: some View {
        ScrollView {
            if let settings {
                VStack(alignment: .leading, spacing: 8) {
                    if let handle = settings.handle {
                        Heading(L("sharing.link.heading"))
                        Card {
                            linkRow(L("sharing.link.collection"), "@\(handle)", settings.collection)
                            if settings.wishlist == .everyone { linkRow(L("sharing.link.wishlist"), "@\(handle)/wishlist", settings.wishlist) }
                            toggle(L("sharing.findable.title"), L("sharing.findable.body"), \.findable)
                        }
                        note(L("sharing.link.who.\(settings.collection.rawValue.lowercased())"))
                    } else {
                        ClaimHandle { Task { await load() } }.padding(.bottom, 12)
                    }
                    choice(L("sharing.collection.legend"), \.collection)
                    choice(L("sharing.wishlist.legend"), \.wishlist)
                    note(L("sharing.wishlist.note"))
                    Heading(L("sharing.travels")).padding(.top, 18)
                    Card {
                        toggle(L("sharing.ratings.title"), L(settings.ratings ? "sharing.ratings.on" : "sharing.ratings.off"), \.ratings)
                        toggle(L("sharing.prices.title"), L(settings.prices ? "sharing.prices.on" : "sharing.prices.off"), \.prices)
                    }
                    note(L("sharing.perCopyNote"))
                    if failed { Text(L("auth.error.generic")).font(.footnote).foregroundStyle(Color.remove).padding(.horizontal, 18) }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 40)
            } else if unreachable {
                EmptyState(symbol: "wifi.slash", title: L("artists.unreachable"), message: L("add.failed")) { BigButton(title: L("common.tryAgain"), role: .quiet) { Task { await load() } } }.padding(.top, 90)
            } else { ProgressView().padding(.top, 90).frame(maxWidth: .infinity) }
        }
        .page(.canvas).navigationTitle(L("sharing.title")).task { await load() }
    }
    private func load() async { do { settings = try await FriendsAPI.sharing(); unreachable = false } catch { if !Task.isCancelled { unreachable = settings == nil } } }
    private func set<V>(_ path: WritableKeyPath<SharingSettings, V>, _ value: V) {
        guard let before = settings else { return }
        var next = before
        next[keyPath: path] = value
        withAnimation(.snappy) { settings = next }
        failed = false
        Task { do { let answer = try await FriendsAPI.update(next); if settings == next { settings = answer } } catch { if settings == next { withAnimation { settings = before } }; failed = true } }
    }
    private func note(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18) }
    private func toggle(_ title: String, _ detail: String, _ path: WritableKeyPath<SharingSettings, Bool>) -> some View {
        Toggle(isOn: .init(get: { settings?[keyPath: path] ?? false }, set: { set(path, $0) })) { VStack(alignment: .leading, spacing: 2) { Text(title); Text(detail).font(.footnote).foregroundStyle(Color.inkMuted) } }.tint(.accent).padding(.horizontal, 18).padding(.vertical, 11)
    }
    private func choice(_ title: String, _ path: WritableKeyPath<SharingSettings, Visibility>) -> some View {
        let now = settings?[keyPath: path] ?? .onlyMe
        return VStack(alignment: .leading, spacing: 8) {
            Heading(title).padding(.top, 18)
            Card {
                ForEach(Visibility.allCases, id: \.self) { value in
                    Button { set(path, value) } label: { CardRow(title: L("sharing.choice.\(value.rawValue.lowercased()).title")) { if value == now { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.accent) } } }
                        .buttonStyle(PressStyle()).accessibilityAddTraits(value == now ? .isSelected : [])
                }
            }
            .sensoryFeedback(.selection, trigger: now)
            note(L("sharing.choice.\(now.rawValue.lowercased()).body"))
        }
    }
    private func linkRow(_ label: String, _ path: String, _ seen: Visibility) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) { Text(label).font(.footnote).foregroundStyle(Color.inkMuted); Text(verbatim: "\(URL(string: APIClient.web)?.host() ?? "")/\(path)").lineLimit(1).truncationMode(.middle) }
            Spacer(minLength: 4)
            Button(L(copied == path ? "sharing.copied" : "sharing.copy")) {
                UIPasteboard.general.url = URL(string: "\(APIClient.web)/\(path)")
                withAnimation { copied = path }
                Task { try? await Task.sleep(for: .seconds(2)); withAnimation { if copied == path { copied = nil } } }
            }
            .font(.callout.weight(.semibold)).foregroundStyle(Color.accent).frame(minHeight: 44).sensoryFeedback(.success, trigger: copied) { _, now in now == path }
            ShareLink(item: URL(string: "\(APIClient.web)/\(path)")!) { Image(systemName: "square.and.arrow.up").frame(width: 40, height: 44) }.foregroundStyle(Color.accent).accessibilityLabel(L("friendProfile.share"))
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 6)
    }
}

struct NotificationsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var grid: NotificationPreferences?
    @State private var devices: [NotificationDevice] = []
    @State private var permission: PushPermission?
    @State private var unreachable = false
    @State private var asking = false
    @State private var failed = false

    var body: some View {
        ScrollView {
            if let grid {
                VStack(alignment: .leading, spacing: 8) {
                    if permission == .blocked { Notice(symbol: "bell.slash", title: L("notifications.pushBlocked.title"), message: L("notifications.pushBlocked.body"), action: L("notifications.pushBlocked.open")) { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) } }.padding(.bottom, 12) }
                    if grid.entries.allSatisfy({ $0.mailLocked || !$0.mail && !$0.push }) { Notice(symbol: "moon.zzz", title: L("notifications.allQuiet.title"), message: L("notifications.allQuiet.body")).padding(.bottom, 12) }
                    Heading(L("notifications.onThisPhone"))
                    Card {
                        // Only what is worth interrupting somebody for can reach the phone.
                        ForEach([NotificationCategory.friendRequest, .security], id: \.self) { row($0, push: true) }
                    }
                    .disabled(asking || permission == .blocked)
                    Heading(L("notifications.byMail")).padding(.top, 18)
                    Card { ForEach(NotificationCategory.allCases, id: \.self) { row($0, push: false) } }
                    note(model.user?.emailVerified == false ? L("notifications.noConfirmedAddress") : L("notifications.lockFootnote"))
                    Heading(L("notifications.devices.heading")).padding(.top, 18)
                    if devices.isEmpty { note(L(permission == .blocked ? "notifications.devices.noneBlocked" : permission == .askable ? "notifications.devices.noneAskable" : "notifications.devices.none")) } else {
                        Card {
                            ForEach(devices) { device in
                                Toggle(isOn: .init(get: { !device.muted }, set: { mute(device, !$0) })) {
                                    VStack(alignment: .leading, spacing: 2) { Text(device.current ? L("push.devices.thisPhone") : device.label ?? device.platform); Text(L(device.muted ? "push.devices.muted" : "push.devices.allowed")).font(.footnote).foregroundStyle(Color.inkMuted) }
                                }
                                .tint(.accent).padding(.horizontal, 18).padding(.vertical, 10)
                            }
                        }
                    }
                    if failed { Text(L("auth.error.generic")).font(.footnote).foregroundStyle(Color.remove).padding(.horizontal, 18) }
                    note(L("notifications.scopeMobile"))
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 40)
            } else if unreachable {
                EmptyState(symbol: "wifi.slash", title: L("artists.unreachable"), message: L("add.failed")) { BigButton(title: L("common.tryAgain"), role: .quiet) { Task { await load() } } }.padding(.top, 90)
            } else { ProgressView().padding(.top, 90).frame(maxWidth: .infinity) }
        }
        .page(.canvas).navigationTitle(L("notifications.title"))
        .task { await load() }
        .onChange(of: phase) { _, next in if next == .active { Task { await load() } } }
    }
    private func note(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18) }

    @ViewBuilder private func row(_ category: NotificationCategory, push: Bool) -> some View {
        if let entry = grid?[category] {
            let locked = !push && entry.mailLocked, on = push ? entry.push && permission == .granted : entry.mail || locked
            Toggle(isOn: .init(get: { on }, set: { flip(entry, push, $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Text(L("notifications.category.\(category.rawValue).title")); if locked { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Color.inkSubtle) } }
                    Text(L("notifications.category.\(category.rawValue).short")).font(.footnote).foregroundStyle(Color.inkMuted)
                }
            }
            .tint(.accent).padding(.horizontal, 18).padding(.vertical, 10).disabled(locked || !push && model.user?.emailVerified == false)
        }
    }

    private func load() async {
        permission = await PushRegistration.permission()
        do {
            grid = try await NotificationsAPI.preferences()
            devices = (try? await NotificationsAPI.list(deviceId: model.store.deviceId())) ?? devices
            unreachable = false
        } catch { if !Task.isCancelled { unreachable = grid == nil } }
    }
    private func flip(_ entry: NotificationPreferences.Entry, _ push: Bool, _ on: Bool) {
        var next = entry
        if push { next.push = on } else { next.mail = on }
        (asking, failed) = (push, false)
        Task {
            defer { asking = false }
            if push, on, permission != .granted {
                let granted = await PushRegistration.ask()
                permission = await PushRegistration.permission()
                guard granted else { return }
                await PushRegistration.shared.sync(model.store)
            }
            do { grid = try await NotificationsAPI.update(next) } catch { failed = true }
            devices = (try? await NotificationsAPI.list(deviceId: model.store.deviceId())) ?? devices
        }
    }
    private func mute(_ device: NotificationDevice, _ muted: Bool) {
        failed = false
        Task { do { devices = try await NotificationsAPI.mute(device.id, muted, deviceId: model.store.deviceId()) } catch { failed = true } }
    }
}
