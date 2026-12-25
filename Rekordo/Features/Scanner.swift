import SwiftUI
import AVFoundation

struct ScanCard: Equatable {
    enum Kind { case match, pressings, duplicate, missing, offline }
    var kind: Kind
    var barcode: String
    var candidates: [Release] = []
    var picked: Release?
    var format: Format?
    var owned: Copy?
    var byTitle = false
    /// Every pressing of the same record, fetched once the first answer is on screen.
    var siblings: [Release] = []
    var pressings: [Release] { candidates.count > 1 ? candidates : siblings }
}

@MainActor @Observable
final class ScannerModel {
    private(set) var card: ScanCard?
    private(set) var looking = false
    private(set) var advising = false
    private(set) var justKept: KeptScan?
    private(set) var skipped: ScanCard?
    /// Something is open over the camera, so what it sees does not count.
    var paused = false
    var torch = false

    @ObservationIgnored private var recent: [String: Date] = [:]
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var lastCard: ScanCard?
    @ObservationIgnored private var adviceTimer: Task<Void, Never>?
    @ObservationIgnored private var noteTimer: Task<Void, Never>?

    private func later(_ seconds: Double, _ run: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { run() } }
    }

    func watch() {
        adviceTimer?.cancel()
        advising = false
        if card == nil { adviceTimer = later(6) { [weak self] in withAnimation { self?.advising = true } } }
    }

    private func show(_ next: ScanCard?) {
        withAnimation(.snappy(duration: 0.3)) { card = next }
        watch()
    }

    func seen(_ raw: String, _ model: AppModel) {
        var code = raw.trimmed
        // The camera reports UPC-A as EAN-13 with a leading zero.
        if code.count == 13, code.hasPrefix("0") { code.removeFirst() }
        guard !paused, !looking, Barcode.isValid(code) else { return }
        if card?.barcode == code { recent[code] = .now; return }
        if let last = recent[code], Date.now.timeIntervalSince(last) < 2.5 { return }
        recent[code] = .now
        Task { await resolve(code, model) }
    }

    private func resolve(_ code: String, _ model: AppModel) async {
        looking = true
        turn += 1
        let mine = turn
        var next: ScanCard
        do {
            let found = try await Catalogue.barcode(code)
            if let first = found.first {
                let ids = Set(found.map(\.id)), owned = model.copies.first { $0.releaseId.map(ids.contains) ?? false }
                next = ScanCard(kind: owned != nil ? .duplicate : found.count > 1 ? .pressings : .match, barcode: code, candidates: found, picked: first, format: first.format == .other ? nil : first.format, owned: owned)
            } else { next = ScanCard(kind: .missing, barcode: code) }
        } catch { next = ScanCard(kind: .offline, barcode: code) }
        looking = false
        guard mine == turn else { return }
        if let card { note(skipped: card) }
        show(next)
        guard let album = next.picked?.albumId, let pressings = try? await Catalogue.pressings(album), mine == turn, card?.barcode == code else { return }
        card?.siblings = pressings
    }

    func found(_ pressings: [Release], for barcode: String) {
        guard let first = pressings.first else { return }
        turn += 1
        show(ScanCard(kind: pressings.count > 1 ? .pressings : .match, barcode: barcode, candidates: pressings, picked: first, format: first.format == .other ? nil : first.format, byTitle: true))
    }

    func pick(_ release: Release) {
        card?.picked = release
        if release.format != .other { card?.format = release.format }
    }
    func setFormat(_ format: Format?) { card?.format = format }

    func skip() {
        if let card { note(skipped: card); recent[card.barcode] = .now }
        turn += 1
        show(nil)
    }
    private func note(skipped card: ScanCard) {
        guard card.picked != nil else { return }
        noteTimer?.cancel()
        withAnimation(.snappy) { (skipped, justKept) = (card, nil) }
        noteTimer = later(4) { [weak self] in withAnimation(.snappy) { self?.skipped = nil } }
    }

    func keep(_ destination: AddDestination, _ model: AppModel) {
        guard let card else { return }
        keep(KeptScan(barcode: card.barcode, release: card.picked, format: card.format, destination: destination, secondCopy: card.kind == .duplicate), model, from: card)
    }
    func keep(_ scan: KeptScan, _ model: AppModel, from card: ScanCard? = nil) {
        model.crate.kept.append(scan)
        recent[scan.barcode] = .now
        lastCard = card
        turn += 1
        show(nil)
        noteTimer?.cancel()
        withAnimation(.snappy) { (justKept, skipped) = (scan, nil) }
        noteTimer = later(5) { [weak self] in withAnimation(.snappy) { self?.justKept = nil } }
    }

    func undo(_ model: AppModel) {
        noteTimer?.cancel()
        if let kept = justKept {
            model.crate.kept.removeAll { $0.id == kept.id }
            if card == nil, let lastCard { turn += 1; show(lastCard) }
        } else if let skipped { turn += 1; show(skipped) }
        withAnimation(.snappy) { (justKept, skipped) = (nil, nil) }
    }
}

struct ScannerScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var scanner = ScannerModel()
    @State private var permission = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var sheet: Sheet?
    @State private var owned: RecordRoute?
    @State private var second = false

    enum Sheet: Identifiable {
        case title(String), manual(String?), review, pressings
        var id: String { switch self { case .title: "title"; case .manual: "manual"; case .review: "review"; case .pressings: "pressings" } }
    }

    var body: some View {
        ZStack {
            Color(uiColor: UIColor(rgb: 0x0d0a08)).ignoresSafeArea()
            if permission == .authorized {
                CameraPreview(torch: scanner.torch, running: sheet == nil && owned == nil) { scanner.seen($0, model) }.ignoresSafeArea()
                LinearGradient(colors: [.black.opacity(0.42), .clear], startPoint: .top, endPoint: .bottom).frame(height: 130).frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea().allowsHitTesting(false)
            }
            VStack(spacing: 12) {
                bar
                if case .offline? = scanner.card?.kind { Label(L("scan.offlineKept"), systemImage: "wifi.slash").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 38).glassEffect(.regular, in: .capsule) }
                Spacer()
                if permission == .authorized { target }
                Spacer()
                note
                panel
            }
            .foregroundStyle(.white).padding(.horizontal, 8).padding(.bottom, 4)
        }
        .statusBarHidden()
        .sensoryFeedback(.success, trigger: scanner.card?.barcode) { $1 != nil && $0 != $1 }
        .sensoryFeedback(.impact, trigger: model.crate.kept.count) { $1 > $0 }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .title(let code): ScanSearch(barcode: code) { scanner.found($0, for: code) } manual: { self.sheet = .manual(code) }
                case .manual(let code): ManualSheet(barcode: code) { scanner.keep($0, model) }
                case .review: ReviewScreen { self.sheet = nil }
                case .pressings: if let card = scanner.card { PressingList(card: card) { scanner.pick($0); self.sheet = nil } }
                }
            }
            .modifier(CoverChild())
        }
        .fullScreenCover(item: $owned) { route in RecordPager(route: route, scanned: scanner.card?.barcode) { scanner.keep($0, model) }.modifier(CoverChild()) }
        .onChange(of: sheet == nil && owned == nil && !second, initial: true) { _, free in scanner.paused = !free }
        .task {
            if permission == .notDetermined { permission = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied }
            scanner.watch()
            #if DEBUG && targetEnvironment(simulator)
            // The simulator has no camera, so a barcode can be handed over at launch.
            if let code = UserDefaults.standard.string(forKey: "scan") { scanner.seen(code, model) }
            #endif
        }
    }

    private var bar: some View {
        HStack {
            GlassButton(symbol: "xmark", label: L("common.close")) { dismiss() }
            Spacer()
            if !model.crate.kept.isEmpty {
                Button { sheet = .review } label: { Text(L("scan.review", count: model.crate.kept.count)).font(.callout.weight(.semibold)).padding(.horizontal, 18).frame(height: 44).contentShape(.capsule) }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule)
            }
            Spacer()
            GlassButton(symbol: scanner.torch ? "flashlight.on.fill" : "flashlight.off.fill", label: L("scan.torch")) { scanner.torch.toggle() }.accessibilityAddTraits(scanner.torch ? .isSelected : [])
        }
        .environment(\.colorScheme, .dark).padding(.horizontal, 10).padding(.top, 6)
    }

    private var target: some View {
        VStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(scanner.card == nil ? 0.85 : 0.3), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [46, 60], dashPhase: 23)).frame(width: 270, height: 150)
                .overlay { if scanner.looking { ProgressView().tint(.white).controlSize(.large) } }
            if scanner.advising { Text(L("scan.advice")).font(.footnote.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.5), in: .capsule).transition(.opacity) }
        }
        .accessibilityHidden(!scanner.advising)
    }

    @ViewBuilder private var note: some View {
        if let kept = scanner.justKept {
            let title = kept.title ?? Barcode.format(kept.barcode)
            noteBar(L(kept.destination == .wishlist ? "scan.onTheWishlist" : kept.secondCopy ? "scan.secondOnTheShelf" : "scan.onTheShelf", ["title": title]), kept.destination == .wishlist ? "heart.fill" : "checkmark")
        } else if let title = scanner.skipped?.picked?.title { noteBar(L("scan.skipped", ["title": title]), "forward.end") }
    }
    private func noteBar(_ text: String, _ symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
            Text(text).lineLimit(2)
            Spacer(minLength: 0)
            Button(L("scan.undo")) { scanner.undo(model) }.fontWeight(.semibold).frame(minHeight: 44)
        }
        .font(.subheadline).padding(.horizontal, 18).glassEffect(.regular.interactive(), in: .capsule).environment(\.colorScheme, .dark).padding(.horizontal, 8).transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: The panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            if permission == .denied || permission == .restricted { refused }
            else if let card = scanner.card { content(card) }
            else { prompt }
        }
        .padding(20).frame(maxWidth: 520, alignment: .leading).foregroundStyle(Color.ink)
        .background(Color.canvas, in: .rect(cornerRadius: 46)).accessibilityElement(children: .contain)
    }

    private var refused: some View {
        Group {
            head(L("scan.permission.title"), L("scan.permission.body"))
            BigButton(title: L("scan.permission.settings")) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
            BigButton(title: L("scan.enterManually"), role: .quiet) { sheet = .manual(nil) }
        }
    }
    private var prompt: some View {
        Group {
            head(L("scan.prompt.title"), L("scan.prompt.body"))
            HStack(spacing: 10) {
                BigButton(title: L("scan.searchTitle"), role: .quiet) { sheet = .title("") }
                BigButton(title: L("scan.enterManually"), role: .quiet) { sheet = .manual(nil) }
            }
        }
    }
    private func head(_ title: String, _ message: String) -> some View {
        VStack(spacing: 5) { Text(title).font(.title3.weight(.semibold)); Text(message).font(.subheadline).foregroundStyle(Color.inkMuted) }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    @ViewBuilder private func content(_ card: ScanCard) -> some View {
        HStack {
            Text(eyebrow(card)).font(.footnote.weight(.semibold)).foregroundStyle(card.kind == .duplicate ? Color.accent : .inkMuted)
            Spacer()
            Button(L("scan.skip")) { scanner.skip() }.font(.callout.weight(.semibold)).foregroundStyle(Color.accent).frame(minWidth: 44, minHeight: 32)
        }
        switch card.kind {
        case .missing:
            head(L("scan.noRelease.title"), L("scan.noRelease.body"))
            HStack(spacing: 10) {
                BigButton(title: L("scan.searchTitle"), role: .quiet) { sheet = .title(card.barcode) }
                BigButton(title: L("scan.enterManually")) { sheet = .manual(card.barcode) }
            }
        case .offline:
            HStack(spacing: 18) {
                SleeveMark(format: card.format ?? .vinyl).frame(width: 110)
                VStack(alignment: .leading, spacing: 3) { Text(Barcode.format(card.barcode)).font(.title3.weight(.semibold)).monospacedDigit(); Text(L("scan.fillsInLater")).font(.footnote).foregroundStyle(Color.inkMuted) }
            }
            FormatPicker(format: .init(get: { card.format }, set: { scanner.setFormat($0) }), choices: Format.wishable)
            destinations
        default:
            if let picked = card.picked {
                HStack(spacing: 18) {
                    SleeveMark(format: card.format ?? picked.format, sources: [picked.coverArtUrl.flatMap(ArtSource.init)].compactMap { $0 }, title: picked.title).frame(width: 126)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(picked.title).font(.record(25)).lineLimit(3)
                        Text([picked.artistName, picked.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(2)
                    }
                }
                if card.kind != .duplicate, let news = wished(picked, card.format) { Label(L("undo.wishSince", ["title": L("wishlist.onWishlist"), "since": Dates.medium(ms: news.createdAt)]), systemImage: "heart.fill").font(.footnote.weight(.semibold)).foregroundStyle(Color.accent) }
                if card.kind == .duplicate, let mine = card.owned {
                    Text([L("scan.addedOn", ["date": Dates.medium(ms: mine.createdAt)]), mine.condition?.label].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkMuted)
                    HStack(spacing: 10) {
                        BigButton(title: L("scan.openTheOneIHave"), role: .quiet) { owned = RecordRoute(id: mine.id) }
                        BigButton(title: L("scan.owned.addSecond")) { second = true }
                            .sheet(isPresented: $second) { SecondCopySheet(copy: mine, release: picked, format: card.format) { second = false; scanner.keep($0, model) }.modifier(CoverChild()) }
                    }
                } else {
                    Card {
                        Button { sheet = .pressings } label: {
                            CardRow(title: L("addSheet.pressing"), detail: card.kind == .pressings && !card.byTitle ? L("scan.shareBarcode", ["count": card.candidates.count]) : nil) {
                                HStack(spacing: 6) { Text(picked.disambiguation.nilIfEmpty ?? L("addSheet.noCatalog")).foregroundStyle(Color.inkMuted).lineLimit(1); if card.pressings.count > 1 { Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Color.inkSubtle) } }
                            }
                        }
                        .buttonStyle(PressStyle()).disabled(card.pressings.count < 2)
                        CardRow(title: L("manual.format")) {
                            Picker(L("manual.format"), selection: .init(get: { card.format }, set: { scanner.setFormat($0) })) { ForEach(Format.choosable) { Text($0.label).tag(Format?.some($0)) }; if card.format == nil { Text(L("editor.unset")).tag(Format?.none) } }.tint(.inkMuted)
                        }
                    }
                    destinations
                }
            }
        }
    }

    private func eyebrow(_ card: ScanCard) -> String {
        switch card.kind {
        case .duplicate: L("scan.alreadyOwned")
        case .missing: Barcode.format(card.barcode)
        case .offline: L("scan.notYetIdentified")
        default: card.byTitle ? L("scan.foundByTitle") : [L("scan.foundIn"), card.pressings.isEmpty ? nil : L("scan.pressingOf", count: card.pressings.count)].compactMap { $0 }.joined(separator: " · ")
        }
    }
    private func wished(_ release: Release, _ format: Format?) -> Wish? {
        var probe = Copy(id: "", createdAt: 0)
        probe.manualFormat = format
        return WishRules.satisfied(by: probe, release, in: model.wishes)
    }
    private var destinations: some View {
        HStack(spacing: 10) {
            BigButton(title: L("scan.wishlist"), symbol: "heart", role: .quiet) { scanner.keep(.wishlist, model) }
            BigButton(title: L("scan.shelf"), symbol: "books.vertical") { scanner.keep(.shelf, model) }
        }
    }
}

private struct PressingList: View {
    var card: ScanCard
    var pick: (Release) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(card.pressings) { release in
                        Button { pick(release) } label: {
                            HStack(spacing: 14) {
                                SleeveMark(format: release.format, sources: [release.coverArtUrl.flatMap(ArtSource.init)].compactMap { $0 }, title: release.title).frame(width: 62)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text([release.format.label, release.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")).font(.body.weight(.semibold))
                                    Text(release.disambiguation).font(.footnote).foregroundStyle(Color.inkMuted)
                                }
                                Spacer()
                                if release.id == card.picked?.id { Image(systemName: "checkmark").foregroundStyle(Color.accent) }
                            }
                        }
                        .foregroundStyle(Color.ink)
                    }
                } footer: { if card.candidates.count > 1, !card.byTitle { Text(L("scan.reissuesReuse")) } }
                .listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden).page(.canvas)
            .navigationTitle(L("scan.whichPressing")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.close"), systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Finds by title what a barcode did not name.
private struct ScanSearch: View {
    var barcode: String
    var found: ([Release]) -> Void
    var manual: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""
    @State private var results: [RecordGroup]?
    @State private var failed = false
    @State private var picking: String?
    @State private var empty: String?
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            List {
                if !barcode.isEmpty { Label(L("scan.search.noBarcodeMatch", ["barcode": Barcode.format(barcode)]), systemImage: "barcode").font(.footnote).foregroundStyle(Color.inkMuted).listRowBackground(Color.clear) }
                if failed { Text(L("scan.search.unreachable")).listRowBackground(Color.surface) }
                else if let results {
                    Section(L("scan.search.releases", ["count": results.count])) {
                        if results.isEmpty { Text(L("scan.search.nothing")).foregroundStyle(Color.inkMuted) }
                        ForEach(results) { group in
                            Button { pick(group.album) } label: {
                                HStack(spacing: 14) {
                                    SleeveMark(format: .other, sources: [group.album.coverUrl(points: 62).flatMap(ArtSource.init)].compactMap { $0 }, title: group.album.title).frame(width: 62)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.album.title).font(.body.weight(.semibold)).lineLimit(2)
                                        Text(empty == group.id ? L("scan.search.noPressings") : [group.album.artistName, group.album.year.map(String.init), group.editions.isEmpty ? nil : L("scan.search.editions", count: group.editions.count + 1)].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkMuted)
                                    }
                                    Spacer()
                                    if picking == group.id { ProgressView() } else { Chevron() }
                                }
                            }
                            .foregroundStyle(Color.ink).disabled(picking != nil)
                        }
                    }
                    .listRowBackground(Color.surface)
                } else if term.trimmed.count > 1 { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
                Button(L("scan.search.notHere"), systemImage: "square.and.pencil", action: manual).foregroundStyle(Color.accent).listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden).page(.canvas)
            .navigationTitle(L("scan.searchTitle")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("scan.backToCamera"), systemImage: "xmark") { dismiss() } } }
            .searchable(text: $term, placement: .navigationBarDrawer(displayMode: .always), prompt: L("scan.search.placeholder")).searchFocused($typing).autocorrectionDisabled()
        }
        .onAppear { typing = true }
        .task(id: term) {
            (failed, empty) = (false, nil)
            guard term.trimmed.count > 1 else { results = nil; return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            do {
                let sorted = AlbumResults(try await Catalogue.searchAlbums(term.trimmed))
                if !Task.isCancelled { results = sorted.records + sorted.singles.map { RecordGroup(album: $0, editions: []) } }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
    private func pick(_ album: Album) {
        picking = album.id
        Task {
            let pressings = try? await Catalogue.pressings(album.albumId)
            picking = nil
            guard let pressings else { failed = true; return }
            if pressings.isEmpty { empty = album.id } else { dismiss(); found(pressings) }
        }
    }
}

struct SecondCopySheet: View {
    var copy: Copy
    var release: Release?
    var format: Format?
    var done: (KeptScan) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let release = release ?? model.release(copy), format = format ?? copy.format(in: release)
        let count = max(1, model.copies.filter { $0.releaseId != nil && $0.releaseId == release?.id }.count)
        let wish = model.wishes.first { $0.albumId == release?.albumId }
        VStack(spacing: 18) {
            HStack(spacing: 16) {
                SleeveMark(format: format, sources: model.art(copy), title: release?.title).frame(width: 84)
                VStack(alignment: .leading, spacing: 2) {
                    Text(release?.title ?? "").font(.record(22)).lineLimit(2)
                    Text([L("scan.secondWhere.owned", count: count), L("scan.secondWhere.added", ["date": Dates.medium(ms: copy.createdAt)]), copy.condition?.short].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkMuted)
                }
                Spacer(minLength: 0)
            }
            Text(L("scan.secondWhere.title")).font(.title3.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                tile("heart", L(wish == nil ? "scan.wishlist" : "scan.secondWhere.wished"), wish.map { L("scan.secondWhere.wishedBody", ["date": Dates.medium(ms: $0.createdAt)]) } ?? L("scan.secondWhere.wishlistBody"), L(wish == nil ? "scan.secondWhere.wishlistTag" : "scan.secondWhere.wishedTag")) { choose(.wishlist, release, format) }.disabled(wish != nil)
                tile("books.vertical", L("scan.shelf"), L("scan.secondWhere.shelfBody"), L("scan.secondWhere.shelfTag", ["number": count + 1])) { choose(.shelf, release, format) }
            }
            BigButton(title: L("scan.secondWhere.neverMind"), role: .plain) { dismiss() }
        }
        .padding(20).padding(.top, 14).frame(maxHeight: .infinity, alignment: .top).page(.canvas).presentationDetents([.height(430)]).presentationDragIndicator(.visible)
    }
    private func choose(_ destination: AddDestination, _ release: Release?, _ format: Format) {
        done(KeptScan(barcode: release?.barcode ?? "", release: release, format: format, destination: destination, secondCopy: true))
    }
    private func tile(_ symbol: String, _ title: String, _ detail: String, _ tag: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(Color.accent)
                Text(title).font(.body.weight(.semibold)).padding(.top, 4)
                Text(detail).font(.footnote).foregroundStyle(Color.inkMuted)
                Spacer(minLength: 4)
                Text(tag).font(.caption.weight(.semibold)).foregroundStyle(Color.accent)
            }
            .multilineTextAlignment(.leading).padding(16).frame(maxWidth: .infinity, minHeight: 150, alignment: .leading).background(Color.surface, in: .rect(cornerRadius: 24))
        }
        .buttonStyle(PressStyle())
    }
}

/// The camera, reading the barcodes records are sold with.
private struct CameraPreview: UIViewRepresentable {
    var torch: Bool
    var running: Bool
    var seen: (String) -> Void

    func makeUIView(context: Context) -> Preview { Preview(seen: seen) }
    func updateUIView(_ view: Preview, context: Context) { view.seen = seen; view.set(running: running, torch: torch) }
    static func dismantleUIView(_ view: Preview, coordinator: ()) { view.set(running: false, torch: false) }

    final class Preview: UIView, AVCaptureMetadataOutputObjectsDelegate {
        var seen: (String) -> Void
        private nonisolated(unsafe) let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "camera")
        private var camera: AVCaptureDevice?
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        init(seen: @escaping (String) -> Void) {
            self.seen = seen
            super.init(frame: .zero)
            // A close-up lens reads small barcodes that the main one cannot focus on.
            camera = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back) ?? AVCaptureDevice.default(for: .video)
            guard let camera, let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.ean13, .ean8, .upce].filter(output.availableMetadataObjectTypes.contains)
            if let layer = layer as? AVCaptureVideoPreviewLayer { layer.session = session; layer.videoGravity = .resizeAspectFill }
        }
        required init?(coder: NSCoder) { nil }

        func set(running: Bool, torch: Bool) {
            guard let camera else { return }
            nonisolated(unsafe) let (session, device) = (session, camera)
            queue.async {
                if running != session.isRunning { running ? session.startRunning() : session.stopRunning() }
                guard device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
                device.torchMode = torch && running ? .on : .off
                device.unlockForConfiguration()
            }
        }

        nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            MainActor.assumeIsolated { seen(code) }
        }
    }
}
