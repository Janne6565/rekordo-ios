import SwiftUI

@main
struct RekordoApp: App {
    @UIApplicationDelegateAdaptor(PushRegistration.self) private var push
    @State private var launch = Launch.open()
    @Environment(\.scenePhase) private var phase

    init() { Chrome.apply() }

    var body: some Scene {
        WindowGroup {
            switch launch {
            case .ready(let model):
                RootView().environment(model).tint(.accent)
                    .onOpenURL { model.open($0) }
                    .onChange(of: phase) { _, next in model.phaseChanged(next) }
                    .task { PushRegistration.shared.opened = { model.open($0) }; model.start() }
            case .failed:
                // The records are still in the file, so nothing here offers to start over.
                EmptyState(symbol: "externaldrive.badge.exclamationmark", title: L("launch.failed.title"), message: L("launch.failed.body")) {
                    BigButton(title: L("common.tryAgain")) { launch = Launch.open() }
                }
                .frame(maxHeight: .infinity).page()
            }
        }
    }
}

@MainActor
private enum Launch {
    case ready(AppModel), failed
    static func open() -> Launch {
        // Hosted tests bring their own store.
        do {
            let store = try LocalStore.openDefault()
            L10n.start(legacyChoice: store.claimOnce("appLanguageMoved") ? store.setting("appLanguage") : nil)
            if store.claimOnce("appearanceMoved"), legacyDark() { UserDefaults.standard.set("dark", forKey: "appearance") }
            return .ready(AppModel(store: store))
        } catch {
            Log.store.fault("The local store did not open: \(error)")
            L10n.start(legacyChoice: nil)
            return .failed
        }
    }
    /// The earlier app kept its hidden dark mode in a small store of its own.
    private static func legacyDark() -> Bool {
        let url = URL.documentsDirectory.appending(path: "SQLite/ExpoSQLiteStorage")
        guard FileManager.default.fileExists(atPath: url.path), let kept = try? Database(url: url) else { return false }
        return (try? kept.rows("SELECT value FROM storage WHERE key = 'appearance.darkMode'"))?.first?["value"] as? String == "true"
    }
}

enum Chrome {
    /// Titles of screens wear the record face, in both sizes the bar shows them.
    static func apply() {
        guard let large = UIFont(name: "Newsreader-Regular", size: 34) else { assertionFailure("The record face is missing"); return }
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large)]
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Namespace private var zoom
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab(L("nav.library"), systemImage: "square.grid.2x2", value: AppTab.library) { LibraryScreen(zoom: zoom) }
            Tab(L("nav.wishlist"), systemImage: "heart", value: AppTab.wishlist) { WishlistScreen() }
            Tab(L("nav.friends"), systemImage: "person.2", value: AppTab.friends) { FriendsScreen() }.badge(model.requests)
            Tab(L("nav.you"), systemImage: "person.crop.circle", value: AppTab.you) { YouScreen() }
            Tab(L("nav.search"), systemImage: "magnifyingglass", value: AppTab.search, role: .search) { SearchScreen() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: !model.crate.kept.isEmpty) { CrateBar() }
        .overlay(alignment: .bottom) { UndoCapsule().padding(.bottom, model.crate.kept.isEmpty ? 74 : 134) }
        .fullScreenCover(item: $model.record) { route in
            RecordPager(route: route).navigationTransition(.zoom(sourceID: route.id, in: zoom)).modifier(CoverChild())
        }
        .fullScreenCover(item: $model.cover) { cover in
            Group {
                switch cover {
                case .scanner: ScannerScreen()
                case .review: ReviewScreen()
                case .confirmEmail(let token): ConfirmEmailScreen(token: token)
                case .priming(let friend): PushPrimingScreen(friend: friend)
                }
            }
            .modifier(CoverChild())
        }
        .sheet(isPresented: .init(get: { model.firstSyncPending && !model.firstSyncPostponed && model.user != nil && model.cover == nil && model.record == nil }, set: { _ in })) {
            FirstSyncSheet().interactiveDismissDisabled().modifier(CoverChild())
        }
        .alert(L("photos.refusal.title"), isPresented: .init(get: { model.refusal != nil }, set: { if !$0 { model.dismissRefusal() } }), presenting: model.refusal) { refusal in
            if refusal.reason == .full, model.user != nil { Button(L("photos.refusal.showStorage")) { model.dismissRefusal(); model.tab = .you; model.youPath = [.account] } }
            Button(L("photos.refusal.ok"), role: .cancel) { model.dismissRefusal() }
        } message: { Text(L($0.reason == .full ? "photos.refusal.fullPlain" : "photos.refusal.tooLarge")) }
        .alert(model.notice ?? "", isPresented: .init(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) { Button(L("photos.refusal.ok")) {} }
        .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
    }
}

/// Presentations start a fresh environment for the tint.
struct CoverChild: ViewModifier { func body(content: Content) -> some View { content.tint(.accent) } }

private struct CrateBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    var body: some View {
        let kept = model.crate.kept
        HStack(spacing: 12) {
            HStack(spacing: -22) {
                ForEach(kept.suffix(3)) { scan in
                    Artwork(sources: [scan.release?.coverArtUrl.flatMap(ArtSource.init)].compactMap { $0 }, points: 32) { SleeveGround(title: scan.title, missing: $0, side: 32) }
                        .frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 4)).overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.hairline, lineWidth: 0.5) }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(L("scan.keptCount", count: kept.count)).font(.subheadline.weight(.semibold))
                if placement != .inline { Text(L("scan.notSavedYet")).font(.caption).foregroundStyle(Color.inkMuted) }
            }
            Spacer(minLength: 0)
            Button(L("scan.reviewAction")) { model.cover = .review }.font(.subheadline.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.ink)
        }
        .padding(.leading, 14).padding(.trailing, 6)
    }
}

struct UndoCapsule: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let undo = model.undo {
            HStack(spacing: 12) {
                Image(systemName: undo.kind == .copy ? "trash" : "heart.slash").foregroundStyle(Color.inkMuted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(undo.title).font(.subheadline.weight(.semibold))
                    Text(undo.line).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(undo.action) { model.takeUndo() }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent).frame(minHeight: 44)
            }
            .padding(.leading, 18).padding(.trailing, 20).padding(.vertical, 6).frame(maxWidth: 460)
            .glassEffect(.regular.interactive(), in: .capsule)
            .padding(.horizontal, 16).transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: "\(undo.title). \(undo.line)") }
        }
    }
}
