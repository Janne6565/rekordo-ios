import SwiftUI

/// What somebody typed, before it is saved.
struct CopyDraft: Equatable {
    var condition: Condition?
    var sleeve: Condition?
    var price = ""
    var day: Date?
    var shop = ""
    var rating: Double?
    var notes = ""
    var hidden = false
    var title = "", artist = "", year = "", label = "", number = ""
    var format: Format?

    init(_ copy: Copy, _ release: Release?) {
        (condition, sleeve, price, day) = (copy.condition, copy.sleeveCondition, Money.input(copy.pricePaidCents).replacingOccurrences(of: ".", with: L10n.locale.decimalSeparator ?? "."), ISODay.date(copy.purchasedOn))
        (shop, rating, notes, hidden) = (copy.purchasedAt ?? "", copy.rating, copy.notes ?? "", copy.hidden)
        (title, artist, year) = (copy.manualTitle ?? "", copy.manualArtist ?? "", copy.manualYear.map(String.init) ?? "")
        (label, number) = (copy.manualLabel ?? "", copy.manualCatalogNumber ?? "")
        format = copy.manualFormat ?? release?.format
    }

    var priceInvalid: Bool { !price.trimmed.isEmpty && Money.parse(price) == nil }

    func apply(to copy: inout Copy, catalogue: Format?) {
        (copy.condition, copy.sleeveCondition, copy.pricePaidCents) = (condition, sleeve, Money.parse(price))
        (copy.purchasedOn, copy.purchasedAt, copy.rating) = (day.map(ISODay.string), shop.trimmed.nilIfEmpty, rating)
        (copy.notes, copy.hidden) = (notes.trimmed.nilIfEmpty, hidden)
        if copy.isManual {
            copy.fill(ManualFields(title: title, artist: artist, year: Int(year.trimmed), label: label, catalogNumber: number, format: format))
        } else {
            // Only a format that disagrees with the catalogue is worth remembering.
            copy.manualFormat = format == catalogue ? nil : format
        }
    }
}

struct CopyEditor: View {
    var copy: Copy
    var heading: String?
    var skip: (() -> Void)?
    var saved: (() -> Void)?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CopyDraft?
    @State private var removing: Copy?
    @State private var leaving = false
    @FocusState private var typing: Bool

    private var live: Copy { model.copy(copy.id) ?? copy }
    private var release: Release? { model.release(live) }
    private var catalogue: Format? { copy.isManual ? nil : release?.format }
    private var start: CopyDraft { CopyDraft(copy, copy.isManual ? copy.manualRelease : release) }

    var body: some View {
        NavigationStack {
            Form {
                if let draft = Binding($draft) { fields(draft) }
            }
            .scrollContentBackground(.hidden).page(.canvas)
            .navigationTitle(heading ?? L("editor.title")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let skip { ToolbarItem(placement: .cancellationAction) { Button(L("scan.details.skip"), action: skip) } }
                else { ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel"), systemImage: "xmark") { if draft == start { dismiss() } else { leaving = true } }
                    .confirmationDialog(L("editor.discard.title"), isPresented: $leaving, titleVisibility: .visible) { Button(L("editor.discard.action"), role: .destructive) { dismiss() } } } }
                ToolbarItem(placement: .confirmationAction) { Button(L("common.save"), systemImage: "checkmark", action: save).buttonStyle(.glassProminent).tint(.accent).disabled(draft?.priceInvalid ?? true) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button(L("scan.done")) { typing = false } }
            }
            .interactiveDismissDisabled(draft != nil && draft != start)
        }
        .onAppear { if draft == nil { draft = start } }
    }

    private func save() {
        guard let draft, !draft.priceInvalid else { return }
        model.edit(copy.id) { draft.apply(to: &$0, catalogue: catalogue) }
        if let saved { saved() } else { dismiss() }
    }

    @ViewBuilder private func fields(_ draft: Binding<CopyDraft>) -> some View {
        Section {
            HStack(spacing: 18) {
                SleeveMark(format: draft.wrappedValue.format ?? .other, sources: model.art(live), title: release?.title).frame(width: 118)
                VStack(alignment: .leading, spacing: 3) {
                    Text(release?.title.nilIfEmpty ?? L("conflict.untitled")).font(.record(24)).lineLimit(3)
                    Text([release?.artistName, release?.year.map(String.init)].compactMap { $0?.nilIfEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.inkMuted)
                }
            }
        }
        .listRowBackground(Color.clear).listRowInsets(.init(top: 0, leading: 18, bottom: 0, trailing: 4))
        Section(L("editor.picture")) { PictureStrip(copy: live, release: release).listRowBackground(Color.clear).listRowInsets(.init()) }
        if copy.isManual {
            Section {
                TextField(L("manual.title"), text: draft.title)
                TextField(L("manual.artist"), text: draft.artist)
                TextField(L("manual.year"), text: draft.year).keyboardType(.numberPad)
                TextField(L("manual.label"), text: draft.label)
                TextField(L("manual.catalogNumber"), text: draft.number)
            }
            .focused($typing).listRowBackground(Color.surface)
        }
        Section(L("manual.format")) { FormatPicker(format: draft.format).listRowBackground(Color.clear).listRowInsets(.init()) }
        if draft.wrappedValue.format != .digital {
            let parts = (draft.wrappedValue.format ?? .vinyl).parts
            Section(L("remove.condition")) {
                grade(parts.0, draft.condition)
                grade(parts.1, draft.sleeve)
            }
            .listRowBackground(Color.surface)
        }
        Section(L("detail.bought")) {
            HStack {
                Text(draft.wrappedValue.priceInvalid ? L("editor.badPrice") : L("detail.paid")).foregroundStyle(draft.wrappedValue.priceInvalid ? Color.remove : .ink)
                TextField("0", text: draft.price).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($typing)
                Text(Currency(rawValue: copy.currency)?.symbol ?? copy.currency).foregroundStyle(Color.inkMuted)
            }
            HStack {
                Text(L("editor.date"))
                Spacer()
                if let day = Binding(draft.day) {
                    DatePicker("", selection: day, in: ...Date.now, displayedComponents: .date).labelsHidden().environment(\.locale, L10n.locale)
                    Button(L("editor.clearDate"), systemImage: "xmark.circle.fill") { draft.day.wrappedValue = nil }.labelStyle(.iconOnly).foregroundStyle(Color.inkSubtle).buttonStyle(.borderless)
                } else { Button(L("editor.addDate")) { draft.day.wrappedValue = .now }.buttonStyle(.borderless) }
            }
            HStack { Text(L("detail.where")); TextField(L("editor.wherePlaceholder"), text: draft.shop).multilineTextAlignment(.trailing).focused($typing) }
        }
        .listRowBackground(Color.surface)
        Section(L("editor.yours")) {
            HStack { Text(L("detail.rating")); Spacer(); StarPicker(rating: draft.rating, size: 21, spacing: 36) }
            TextField(L("editor.notesPlaceholder"), text: draft.notes, axis: .vertical).lineLimit(3...12).focused($typing)
        }
        .listRowBackground(Color.surface)
        Section { Toggle(L("record.hideFromFriends"), isOn: draft.hidden).tint(.accent) } footer: { Text(L("editor.hideNote")) }.listRowBackground(Color.surface)
        if skip == nil {
            Section { Button(L("remove.removeCopy"), role: .destructive) { removing = copy }.foregroundStyle(Color.remove).removal(of: $removing) { dismiss(); model.record = nil } }.listRowBackground(Color.surface)
        }
    }

    private func grade(_ name: String, _ value: Binding<Condition?>) -> some View {
        Picker(name, selection: value) {
            Text(L("editor.unset")).tag(Condition?.none)
            ForEach(Condition.allCases) { Text($0.label).tag(Condition?.some($0)) }
        }
        .tint(.inkMuted)
    }
}

/// The catalogue's cover and somebody's own photos. The ringed one stands on the shelf.
struct PictureStrip: View {
    var copy: Copy
    var release: Release?
    @Environment(AppModel.self) private var model
    var body: some View {
        let photos = model.photos[copy.id] ?? [], cover = release?.coverArtUrl.flatMap(ArtSource.init)
        let catalogueLeads = cover != nil && copy.catalogArt != .hidden && (copy.catalogArt == .preferred || photos.isEmpty)
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                if let cover {
                    tile(cover, on: catalogueLeads, dimmed: copy.catalogArt == .hidden, note: L(copy.catalogArt == .hidden ? "photos.catalogHidden" : "photos.catalog")) {
                        Button(L("photos.useCatalogArt"), systemImage: "checkmark.circle") { model.edit(copy.id) { $0.catalogArt = .preferred } }
                        if copy.catalogArt == .hidden { Button(L("photos.showCatalogArt"), systemImage: "eye") { model.edit(copy.id) { $0.catalogArt = .auto } } }
                        else { Button(L("photos.hideCatalogArt"), systemImage: "eye.slash") { model.edit(copy.id) { $0.catalogArt = .hidden } } }
                    } tap: { model.edit(copy.id) { $0.catalogArt = .preferred } }
                    .accessibilityLabel(L("photos.useCatalogArt"))
                }
                ForEach(photos) { photo in
                    tile(.photo(photo, model.store.photoURL(photo.id)), on: !catalogueLeads && photo.id == photos.first?.id, dimmed: false, note: photo.storageKey == nil && model.user != nil ? L("photos.deviceOnly") : nil) {
                        Button(L("photos.star"), systemImage: "checkmark.circle") { model.feature(photo, of: copy) }
                        Button(L("photos.remove"), systemImage: "trash", role: .destructive) { model.remove(photo: photo) }
                    } tap: { model.feature(photo, of: copy) }
                    .accessibilityLabel(L("photos.star"))
                }
                PictureMenu { model.addPhoto($0, copy: copy.id) } label: {
                    VStack(spacing: 4) { Image(systemName: "camera").font(.system(size: 20)); Text(L("photos.add")).font(.caption.weight(.semibold)) }
                        .foregroundStyle(Color.accent).frame(width: 85, height: 85).background(Color.fill, in: .rect(cornerRadius: 16))
                }
                .accessibilityLabel(L("photos.take"))
            }
            .padding(4)
        }
        .scrollIndicators(.hidden)
    }

    private func tile<Items: View>(_ source: ArtSource, on: Bool, dimmed: Bool, note: String?, @ViewBuilder menu: () -> Items, tap: @escaping () -> Void) -> some View {
        Menu(content: menu) {
            Artwork(sources: [source], points: 85) { _ in Color.fillStrong }
                .frame(width: 85, height: 85).opacity(dimmed ? 0.35 : 1).clipShape(.rect(cornerRadius: 16))
                .overlay(alignment: .bottomTrailing) { if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).symbolRenderingMode(.palette).foregroundStyle(Color.onAccent, Color.accent).padding(5) } }
                .overlay(alignment: .topLeading) { if let note { Text(note).font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2).background(.regularMaterial, in: .capsule).padding(5) } }
                .overlay { if on { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accent, lineWidth: 2.5).padding(-3) } }
        } primaryAction: { tap() }
        .foregroundStyle(Color.ink).accessibilityAddTraits(on ? .isSelected : [])
    }
}
