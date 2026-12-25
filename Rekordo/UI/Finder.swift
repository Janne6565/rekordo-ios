import SwiftUI

/// Something a list can be narrowed by. Choices of one group replace each other.
struct Facet<Item>: Identifiable {
    var id: String
    var group: String
    var name: String
    var matches: (Item) -> Bool
    var token: FacetToken { FacetToken(id: id, group: group, name: name) }
}

struct FacetToken: Identifiable, Hashable { var id: String; var group: String; var name: String }

struct FacetGroup<Item>: Identifiable {
    var title: String
    var facets: [Facet<Item>]
    var id: String { title }
}

enum Seek {
    static func fold(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: L10n.locale) }
    static func words(_ query: String) -> [String] { fold(query).split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    /// One or two letters only count at the start of a word, three or more anywhere in it.
    private static func range(_ word: String, _ text: String) -> Range<String.Index>? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        if word.count > 2 { return text.range(of: word, options: options) }
        var from = text.startIndex
        while let hit = text.range(of: word, options: options, range: from..<text.endIndex) {
            if hit.lowerBound == text.startIndex || !text[text.index(before: hit.lowerBound)].isLetter && !text[text.index(before: hit.lowerBound)].isNumber { return hit }
            from = hit.upperBound
        }
        return nil
    }
    static func says(_ text: String, _ words: [String]) -> Bool { words.allSatisfy { range($0, text) != nil } }

    static func paint(_ text: String, _ words: [String]) -> AttributedString {
        var out = AttributedString(text)
        for word in words {
            guard let hit = range(word, text), let from = AttributedString.Index(hit.lowerBound, within: out), let to = AttributedString.Index(hit.upperBound, within: out) else { continue }
            out[from..<to].foregroundColor = .accent
        }
        return out
    }
}

/// What is typed and chosen while looking for something in a list somebody already has.
@MainActor @Observable
final class Finder {
    var on = false
    var text = ""
    var tokens: [FacetToken] = []
    var words: [String] { Seek.words(text) }
    var busy: Bool { !words.isEmpty || !tokens.isEmpty }

    func choose(_ token: FacetToken) { tokens = tokens.filter { $0.group != token.group } + [token] }
    func narrowed<Item>(_ items: [Item], _ groups: [FacetGroup<Item>]) -> [Item] {
        let chosen = groups.flatMap(\.facets).filter { facet in tokens.contains { $0.id == facet.id } }
        return chosen.isEmpty ? items : items.filter { item in chosen.allSatisfy { $0.matches(item) } }
    }
    func clear() { (text, tokens) = ("", []) }
}

/// Shown before anything is typed: what was looked for last, and what the list can be narrowed by.
struct FinderIdle<Item>: View {
    var finder: Finder
    var recent: [String]
    var items: [Item]
    var groups: [FacetGroup<Item>]
    var forget: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L("finder.recent")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted)
                        Spacer()
                        Button(L("addDialog.clearRecent"), action: forget).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accent)
                    }
                    Flow { ForEach(recent, id: \.self) { term in Button { finder.text = term } label: { ChipLabel(text: term, symbol: "clock") }.buttonStyle(PressStyle()) } }
                }
            }
            ForEach(groups) { group in
                let live = group.facets.map { ($0, items.filter($0.matches).count) }.filter { $0.1 > 0 }
                if !live.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted).accessibilityAddTraits(.isHeader)
                        Flow { ForEach(live, id: \.0.id) { facet, count in Button { finder.choose(facet.token) } label: { ChipLabel(text: facet.name, count: count) }.buttonStyle(PressStyle()) } }
                    }
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 14).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The narrower choices that would still leave something.
struct FinderMore<Item>: View {
    var finder: Finder
    var found: [Item]
    var groups: [FacetGroup<Item>]
    var body: some View {
        let taken = Set(finder.tokens.map(\.group))
        let live = groups.flatMap(\.facets).filter { !taken.contains($0.group) }.map { ($0, found.filter($0.matches).count) }.filter { $0.1 > 0 && $0.1 < found.count }
        if !live.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 7) { ForEach(live, id: \.0.id) { facet, count in Button { finder.choose(facet.token) } label: { ChipLabel(text: facet.name, count: count) }.buttonStyle(PressStyle()) } }.padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden).padding(.vertical, 6)
        }
    }
}

struct SearchCatalogueRow: View {
    var term: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).background(Color.fill, in: .circle).frame(width: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("finder.searchCatalogue")).font(.body.weight(.semibold))
                    Text(verbatim: "“\(term)”").font(.subheadline).foregroundStyle(Color.inkMuted).lineLimit(1)
                }
                Spacer()
                Chevron()
            }
            .foregroundStyle(Color.accent).padding(.horizontal, 20).padding(.vertical, 12).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}

/// Chips that wrap onto the next line.
struct Flow: Layout {
    var spacing: CGFloat = 8
    private func rows(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var (x, y, line, widest): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var points: [CGPoint] = []
        for view in subviews {
            let size = view.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + line))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, rows(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .init(width: bounds.width, height: nil))
        }
    }
}
