import SwiftUI

struct LegalDocument: Decodable, Identifiable, Hashable {
    typealias Words = [String: String]
    struct Section: Decodable, Hashable { var id: String; var heading: Words; var paragraphs: [Words] }
    var id: String, version: String, effective: String
    var title: Words
    var lede, summary, closing: Words?
    var numbered: Bool
    var sections: [Section]
    static let all: [LegalDocument] = Bundle.main.url(forResource: "legal", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([LegalDocument].self, from: $0) } ?? []
}

struct LegalText: View {
    var document: LegalDocument
    var closable = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var language = "de"

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let lede = document.lede?[language] { Text(lede).font(.subheadline).foregroundStyle(Color.inkMuted) }
                    Text(document.title[language] ?? "").font(.record(32)).padding(.top, 4).accessibilityAddTraits(.isHeader)
                    Text(L("legal.effective", ["date": ISODay.date(document.effective).map(Dates.medium) ?? document.effective, "version": document.version])).font(.footnote).foregroundStyle(Color.inkMuted).padding(.top, 6)
                    Picker(L("legal.documentLanguage"), selection: $language) { Text(L("legal.language.de")).tag("de"); Text(L("legal.language.en")).tag("en") }.pickerStyle(.segmented).padding(.top, 18)
                    if language == "en" { Text(L("legal.translationNotice")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.top, 10) }
                    if let summary = document.summary?[language] { Text(summary).font(.callout).padding(18).background(Color.surface, in: .rect(cornerRadius: 26)).padding(.top, 20) }
                    if document.numbered, document.sections.count > 4 {
                        Card {
                            ForEach(document.sections.indices, id: \.self) { index in
                                Button { withAnimation { reader.scrollTo(document.sections[index].id, anchor: .top) } } label: { CardRow(title: heading(index)) { Image(systemName: "arrow.down").font(.footnote).foregroundStyle(Color.inkSubtle) } }.buttonStyle(PressStyle())
                            }
                        }
                        .font(.subheadline).padding(.top, 20)
                    }
                    ForEach(document.sections.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(heading(index)).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            ForEach(document.sections[index].paragraphs, id: \.self) { Text(LocalizedStringKey(Self.linked($0[language] ?? ""))) }
                        }
                        .padding(.top, 30).id(document.sections[index].id)
                    }
                    if let closing = document.closing?[language] { Text(closing).font(.callout).padding(18).background(Color.surface, in: .rect(cornerRadius: 26)).padding(.top, 30) }
                }
                .textSelection(.enabled).padding(.horizontal, 20).padding(.bottom, 50).frame(maxWidth: 680).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .page(.canvas).navigationBarTitleDisplayMode(.inline)
        .toolbar { if closable { ToolbarItem(placement: .cancellationAction) { Button(L("common.close"), systemImage: "xmark") { dismiss() } } } }
        .onAppear { language = model.store.documentLanguage(L10n.language) }
        .onChange(of: language) { model.store.set("documentLanguage", language) }
    }
    private func heading(_ index: Int) -> String { (document.numbered ? "\(index + 1) · " : "") + (document.sections[index].heading[language] ?? "") }

    /// Addresses in the text become links; everything else in it is taken literally.
    private static func linked(_ text: String) -> String {
        let plain = text.replacingOccurrences(of: #"([\\*_`\[\]~<>])"#, with: #"\\$1"#, options: .regularExpression)
        return plain.replacingOccurrences(of: #"(https?://[^\s),;]*[^\s),;.])"#, with: "[$1]($1)", options: .regularExpression)
            .replacingOccurrences(of: #"([A-Za-z0-9.+-]+@[A-Za-z0-9-]+\.[A-Za-z0-9.-]*[A-Za-z])"#, with: "[$1](mailto:$1)", options: .regularExpression)
    }
}

struct LegalScreen: View {
    @Environment(AppModel.self) private var model
    @State private var language = "de"
    @State private var accepted: [String: String] = [:]
    @State private var deleting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Heading(L("legal.documents"))
                Card {
                    ForEach(LegalDocument.all) { document in
                        NavigationLink(value: YouRoute.document(document.id)) { CardRow(title: L("legal.\(document.id)"), detail: accepted[document.id] ?? L("legal.subtitle.\(document.id)")) { Chevron() } }.buttonStyle(PressStyle())
                    }
                }
                Heading(L("legal.documentLanguage")).padding(.top, 18)
                Picker(L("legal.documentLanguage"), selection: $language) { Text(L("legal.language.de")).tag("de"); Text(L("legal.language.en")).tag("en") }.pickerStyle(.segmented).controlSize(.large)
                Text(L("legal.bindingNotice")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18)
                Heading(L("legal.yourData")).padding(.top, 18)
                Card {
                    NavigationLink(value: YouRoute.exports) { CardRow(title: L("legal.data.export.title"), detail: L(model.user == nil ? "legal.data.export.bodyLocal" : "legal.data.export.body")) { Chevron() } }.buttonStyle(PressStyle())
                    if model.user != nil {
                        NavigationLink(value: YouRoute.account) { CardRow(title: L("legal.data.correct.title"), detail: L("legal.data.correct.body")) { Chevron() } }.buttonStyle(PressStyle())
                        NavigationLink(value: YouRoute.sharing) { CardRow(title: L("legal.data.withdraw.title"), detail: L("legal.data.withdraw.body")) { Chevron() } }.buttonStyle(PressStyle())
                        Button { deleting = true } label: { CardRow(title: L("legal.data.delete.title"), detail: L("legal.data.delete.body"), tint: .remove) }.buttonStyle(PressStyle())
                    }
                }
                Text(model.user == nil ? L("legal.data.ledeLocal") : L("legal.rightsNote")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18)
                Text(L("legal.data.otherRequests")).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 40)
        }
        .page(.canvas).navigationTitle(L("legal.title"))
        .onAppear { language = model.store.documentLanguage(L10n.language) }
        .onChange(of: language) { model.store.set("documentLanguage", language) }
        .task(id: model.user?.id) {
            guard model.user != nil, let found = try? await AuthAPI.consents() else { accepted = [:]; return }
            accepted = Dictionary(found.compactMap { entry in ISO.date(entry.acceptedAt).map { (entry.document.lowercased(), L("legal.accepted", ["date": Dates.medium($0)])) } }, uniquingKeysWith: { first, _ in first })
        }
        .sheet(isPresented: $deleting) { DeleteAccount().modifier(CoverChild()) }
    }
}

struct DeleteAccount: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var busy = false
    @State private var failed = false
    @State private var file: SharedFile?
    @State private var exporting = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(L("legal.delete.title")).font(.record(30)).accessibilityAddTraits(.isHeader)
                    Text(L("legal.delete.body", count: model.copies.count)).foregroundStyle(Color.inkMuted)
                    Text(L("account.delete.confirm")).foregroundStyle(Color.inkMuted)
                    Card {
                        Button { exporting = true; Task { file = try? await DataExport.json(model); exporting = false } } label: { CardRow(title: L("legal.delete.exportFirst"), symbol: "square.and.arrow.up") { if exporting { ProgressView() } else { Chevron() } } }.buttonStyle(PressStyle()).disabled(exporting)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("legal.delete.typeToConfirm")).font(.subheadline.weight(.semibold))
                        TextField("", text: $typed).textInputAutocapitalization(.characters).autocorrectionDisabled().padding(.horizontal, 18).frame(height: 54).background(Color.surface, in: .rect(cornerRadius: 26)).accessibilityLabel(L("legal.delete.typeToConfirm"))
                    }
                    if failed { Text(L("auth.error.generic")).font(.subheadline).foregroundStyle(Color.remove) }
                    BigButton(title: L("legal.delete.confirm"), busy: busy, role: .remove) {
                        (busy, failed) = (true, false)
                        Task { do { try await model.deleteAccount(); dismiss(); model.youPath = [] } catch { failed = true }; busy = false }
                    }
                    .disabled(!["delete", "löschen", "loeschen"].contains(typed.trimmed.lowercased()))
                    BigButton(title: L("legal.delete.keep"), role: .plain) { dismiss() }
                }
                .padding(.horizontal, 20).padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively).page(.canvas).toolbar { SheetBar(cancel: { dismiss() }) }
        }
        .interactiveDismissDisabled(busy).sharing($file)
    }
}

@MainActor
enum DataExport {
    static func json(_ model: AppModel) async throws -> SharedFile {
        let body: Any = model.user != nil ? try await AuthAPI.export() : ["exportedAt": Date.now.formatted(.iso8601), "account": NSNull(), "copies": model.copies.map(\.json), "releases": model.releases.values.map(\.json), "wishes": model.wishes.map(\.json)] as JSONObject
        let data = try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
        return try .write(String(decoding: data, as: UTF8.self), "rekordo-export", "json")
    }
    static func library(_ model: AppModel) throws -> SharedFile { try .write(CSV.library(model.sortedCopies, model.releases), "rekordo-library", "csv") }
    static func wishlist(_ model: AppModel) throws -> SharedFile { try .write(CSV.wishlist(model.wishes), "rekordo-wishlist", "csv") }
    static func archive(_ model: AppModel) async throws -> SharedFile {
        let albums = (model.copies.compactMap(model.album) + model.wishes.map(\.albumId)).filter { !$0.isEmpty && !ManualID.isManual($0) }.uniqued
        var covers = model.store.archivedAlbumCovers
        for batch in albums.chunked(100) { if let found = try? await Catalogue.albumCovers(batch) { covers.merge(found) { _, new in new } } }
        let store = model.store, known = covers
        return SharedFile(url: try McArchive.build(store: store, albumCovers: known))
    }
}

struct ExportsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var file: SharedFile?
    @State private var running: String?
    @State private var failed = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Card {
                    row("archive", L("account.export.archive.title"), L("account.export.archive.body"), "archivebox") { try await DataExport.archive(model) }
                    row("json", L("export.json.title"), L("legal.data.export.hint"), "curlybraces") { try await DataExport.json(model) }
                    row("library", L("account.export.library.title"), L("account.export.library.body"), "tablecells") { try DataExport.library(model) }
                    row("wishlist", L("account.export.wishlist.title"), L("account.export.wishlist.body"), "heart.text.square") { try DataExport.wishlist(model) }
                }
                .disabled(running != nil)
                if failed { Text(L("auth.error.generic")).font(.footnote).foregroundStyle(Color.remove).padding(.horizontal, 18) }
            }
            .padding(.horizontal, 16).padding(.top, 14)
        }
        .page(.canvas).navigationTitle(L("export.title")).sharing($file)
    }
    private func row(_ id: String, _ title: String, _ detail: String, _ symbol: String, _ make: @escaping () async throws -> SharedFile) -> some View {
        Button {
            (running, failed) = (id, false)
            Task { do { file = try await make() } catch { failed = true }; running = nil }
        } label: { CardRow(title: title, detail: detail, symbol: symbol) { if running == id { ProgressView() } else { Image(systemName: "square.and.arrow.up").foregroundStyle(Color.inkSubtle) } } }.buttonStyle(PressStyle())
    }
}
