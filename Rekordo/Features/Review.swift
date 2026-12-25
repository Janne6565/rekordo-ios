import SwiftUI

/// Everything in the crate, to look over before it is saved.
struct ReviewScreen: View {
    /// Goes back to the camera. Without one, the camera is opened.
    var camera: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var saved: Batch?

    struct Batch: Hashable { var copyIds: [String]; var wishIds: [String]; var waiting: Int }

    init(camera: (() -> Void)? = nil) { self.camera = camera }

    var body: some View {
        @Bindable var crate = model.crate
        let shelf = crate.count(.shelf), wishes = crate.count(.wishlist)
        NavigationStack {
            List {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("scan.fromThisCrate", count: crate.kept.count)).font(.recordTitle).accessibilityAddTraits(.isHeader)
                    Text(L("scan.reviewBody", ["shelf": shelf, "wishlist": wishes])).font(.callout).foregroundStyle(Color.inkMuted)
                }
                .listRowBackground(Color.clear).listRowInsets(.init(top: 0, leading: 4, bottom: 4, trailing: 4))
                Section {
                    ForEach($crate.kept) { $scan in
                        row($scan).swipeActions { Button(L("scan.remove"), systemImage: "trash", role: .destructive) { drop(scan) }.tint(.remove) }
                    }
                } footer: { Label(L("scan.savedOnPhone"), systemImage: "iphone") }
                .listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden).page(.canvas)
            .overlay { if crate.kept.isEmpty { Text(L("scan.emptyCrate")).foregroundStyle(Color.inkMuted) } }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.close"), systemImage: "xmark") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 10) {
                    GlassButton(symbol: "barcode.viewfinder", label: L("scan.backToCamera")) { if let camera { camera() } else { model.cover = .scanner } }
                    BigButton(title: L("scan.saveAll", count: crate.kept.count)) { save() }.disabled(crate.kept.isEmpty)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .navigationDestination(item: $saved) { SavedPage(batch: $0, close: close) { undo($0) } }
        }
    }

    private func drop(_ scan: KeptScan) { withAnimation { model.crate.kept.removeAll { $0.id == scan.id } } }

    private func save() {
        let scans = model.crate.kept
        let ids = model.save(scans)
        model.crate.saved = (ids.copyIds, ids.wishIds, scans)
        model.crate.kept = []
        saved = Batch(copyIds: ids.copyIds, wishIds: ids.wishIds, waiting: scans.filter { $0.isWaiting && $0.destination == .shelf }.count)
    }
    private func undo(_ batch: Batch) {
        model.unsave(copyIds: batch.copyIds, wishIds: batch.wishIds)
        model.crate.kept = (model.crate.saved?.scans ?? []) + model.crate.kept
        model.crate.saved = nil
        saved = nil
    }
    private func close() { model.crate.saved = nil; model.cover = nil; model.tab = .library }

    private func row(_ scan: Binding<KeptScan>) -> some View {
        let one = scan.wrappedValue, format = one.format ?? one.release?.format ?? one.manual?.format
        return HStack(alignment: .top, spacing: 15) {
            Group {
                if let picture = one.picture, let image = UIImage(data: picture.data) { Image(uiImage: image).resizable().scaledToFill().frame(width: 76, height: 76).clipShape(.rect(cornerRadius: 3)) }
                else { SleeveMark(format: format ?? .vinyl, sources: [one.release?.coverArtUrl.flatMap(ArtSource.init)].compactMap { $0 }, title: one.title, wished: one.destination == .wishlist) }
            }
            .frame(width: 92)
            VStack(alignment: .leading, spacing: 2) {
                Text([one.title ?? Barcode.format(one.barcode), one.secondCopy ? L("scan.secondCopy") : nil].compactMap { $0 }.joined(separator: " · ")).font(.body.weight(.semibold)).lineLimit(2)
                Text(one.isWaiting ? L("scan.pendingRow") : [one.artist, one.release?.disambiguation].compactMap { $0?.nilIfEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(2)
                if one.destination == .wishlist { Text(L("scan.leftInShop")).font(.footnote).foregroundStyle(Color.inkMuted) }
                else if settles(one) { Label(L("scan.wasOnWishlist"), systemImage: "heart.fill").font(.footnote).foregroundStyle(Color.accent) }
                HStack {
                    Picker(L("manual.format"), selection: .init(get: { format }, set: { scan.wrappedValue.format = $0 })) {
                        ForEach(Format.choosable.filter { $0 != .digital || format == .digital }) { Text($0.label).tag(Format?.some($0)) }
                        if format == nil || format == .other { Text(L("editor.unset")).tag(format) }
                    }
                    .labelsHidden().tint(.ink)
                    Spacer()
                    Picker(L("scan.whereTo"), selection: scan.destination) {
                        Image(systemName: "books.vertical").accessibilityLabel(L("scan.shelf")).tag(AddDestination.shelf)
                        Image(systemName: "heart").accessibilityLabel(L("scan.wishlist")).tag(AddDestination.wishlist)
                    }
                    .pickerStyle(.segmented).frame(width: 110)
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
        .accessibilityAction(named: L("scan.remove")) { drop(one) }
    }

    private func settles(_ scan: KeptScan) -> Bool {
        guard let release = scan.release else { return false }
        var probe = Copy(id: "", createdAt: 0)
        probe.manualFormat = scan.format
        return WishRules.satisfied(by: probe, release, in: model.wishes) != nil
    }
}

private struct SavedPage: View {
    var batch: ReviewScreen.Batch
    var close: () -> Void
    var undo: (ReviewScreen.Batch) -> Void
    @Environment(AppModel.self) private var model
    @State private var detailing: Copy?

    var body: some View {
        let copies = batch.copyIds.compactMap(model.copy), wishes = batch.wishIds.compactMap(model.wish), named = copies.filter { $0.pendingBarcode == nil }
        List {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 24, weight: .semibold)).foregroundStyle(Color.onAccent).frame(width: 56, height: 56).background(Color.accent, in: .circle).padding(.bottom, 8)
                Text(L("scan.saved.title", ["shelf": copies.count, "wishlist": wishes.count])).font(.recordTitle).accessibilityAddTraits(.isHeader)
                Text(L("scan.saved.body", ["copies": model.copies.count, "releases": model.ownedAlbums.count, "wishlist": model.wishes.count])).font(.callout).foregroundStyle(Color.inkMuted)
                if batch.waiting > 0, copies.contains(where: { $0.pendingBarcode != nil }) { Label(L("scan.saved.stillWaiting", count: copies.filter { $0.pendingBarcode != nil }.count), systemImage: "icloud.slash").font(.footnote).foregroundStyle(Color.inkMuted).padding(.top, 4) }
            }
            .listRowBackground(Color.clear).listRowInsets(.init(top: 0, leading: 4, bottom: 8, trailing: 4))
            Section {
                ForEach(copies) { copy in
                    let release = model.release(copy)
                    line(model.art(copy), copy.format(in: release), copy.pendingBarcode.map(Barcode.format) ?? release?.title ?? "", copy.pendingBarcode != nil ? L("scan.pendingRow") : [release?.artistName, release?.year.map(String.init), copy.format(in: release).label].compactMap { $0 }.joined(separator: " · "), false)
                }
                ForEach(wishes) { wish in line(model.art(wish), wish.desiredFormat ?? .vinyl, wish.heading, wish.pendingBarcode != nil ? L("scan.pendingRow") : [wish.artistName, wish.desiredFormat?.label].compactMap { $0?.nilIfEmpty }.joined(separator: " · "), true) }
            }
            .listRowBackground(Color.surface)
            Button(L("scan.undoBatch"), role: .destructive) { undo(batch) }.foregroundStyle(Color.remove).listRowBackground(Color.surface)
        }
        .scrollContentBackground(.hidden).page(.canvas).navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if !named.isEmpty { BigButton(title: L("scan.saved.addDetails", count: named.count), role: .quiet) { detailing = named.first } }
                BigButton(title: L("scan.done"), action: close)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .sheet(item: $detailing) { copy in
            let at = named.firstIndex { $0.id == copy.id } ?? 0
            let next = { detailing = named[safe: at + 1] }
            CopyEditor(copy: copy, heading: L("scan.details.position", ["at": at + 1, "of": named.count]), skip: next, saved: next).id(copy.id).modifier(CoverChild())
        }
    }

    private func line(_ art: [ArtSource], _ format: Format, _ title: String, _ detail: String, _ wished: Bool) -> some View {
        HStack(spacing: 14) {
            SleeveMark(format: format, sources: art, title: title, wished: wished).frame(width: 60)
            VStack(alignment: .leading, spacing: 1) { Text(title).font(.body.weight(.semibold)).lineLimit(1); Text(detail).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1) }
            Spacer(minLength: 0)
            Image(systemName: wished ? "heart.fill" : "books.vertical").foregroundStyle(Color.accent).accessibilityLabel(L(wished ? "scan.wishlistTag" : "scan.shelfTag"))
        }
    }
}
