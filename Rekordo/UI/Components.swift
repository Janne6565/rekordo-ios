import SwiftUI

/// A round glass button of the size a thumb needs.
struct GlassButton: View {
    var symbol: String
    var label: String
    var prominent = false
    var tint: Color = .accent
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(prominent ? Color.onAccent : .ink)
        .glassEffect(prominent ? .regular.tint(tint).interactive() : .regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }
}

/// The one thing a screen is for.
struct BigButton: View {
    var title: String
    var symbol: String?
    var busy = false
    var role: Role = .primary
    var action: () -> Void
    enum Role { case primary, quiet, plain, remove }
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if busy { ProgressView().tint(foreground) } else if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .semibold)) }
                Text(title).multilineTextAlignment(.center)
            }
            .font(.body.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52).background(background, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(PressStyle()).foregroundStyle(foreground).opacity(enabled || busy ? 1 : 0.42).disabled(busy)
    }
    private var foreground: Color { switch role { case .primary: .onAccent; case .quiet: .ink; case .plain: .accent; case .remove: .remove } }
    private var background: Color { switch role { case .primary: .accent; case .quiet: .fill; case .plain: .clear; case .remove: .remove.opacity(0.11) } }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.62 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Heading: View {
    var text: String
    var trailing: String?
    init(_ text: String, trailing: String? = nil) { (self.text, self.trailing) = (text, trailing) }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing { Text(trailing).font(.footnote).foregroundStyle(Color.inkMuted) }
        }
        .padding(.horizontal, 18)
    }
}

/// Rows on one rounded card, with hairlines between them.
struct Card<Content: View>: View {
    var fill: Color = .surface
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows.indices, id: \.self) { index in
                    if index > 0 { Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 18) }
                    rows[index]
                }
            }
        }
        .background(fill, in: .rect(cornerRadius: 26))
        .clipShape(.rect(cornerRadius: 26))
    }
}

struct CardRow<Trailing: View>: View {
    var title: String
    var detail: String?
    var symbol: String?
    var tint: Color = .ink
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 14) {
            if let symbol { Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(tint == .ink ? Color.accent : tint).frame(width: 26) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(tint)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Color.inkMuted) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 18).padding(.vertical, 10).frame(minHeight: 54).contentShape(.rect)
    }
}

extension CardRow where Trailing == EmptyView {
    init(title: String, detail: String? = nil, symbol: String? = nil, tint: Color = .ink) {
        self.init(title: title, detail: detail, symbol: symbol, tint: tint) { EmptyView() }
    }
}

struct Chevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.inkSubtle).accessibilityHidden(true) }
}

struct ChipLabel: View {
    var text: String
    var count: Int?
    var symbol: String?
    var selected = false
    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(selected ? Color.onAccent : .inkMuted) }
            Text(text).lineLimit(1)
            if let count { Text(count, format: .number).font(.footnote).foregroundStyle(selected ? Color.onAccent.opacity(0.8) : .inkMuted) }
        }
        .font(.subheadline.weight(.medium)).padding(.horizontal, 13).frame(minHeight: 36)
        .foregroundStyle(selected ? Color.onAccent : .ink).background(selected ? Color.accent : .fill, in: .capsule).contentShape(.capsule)
    }
}

/// A rating to read. Nothing at all without one: hollow stars all over a shelf read as homework.
struct StarLine: View {
    var rating: Double?
    var body: some View {
        if let rating, rating > 0 {
            HStack(spacing: 1.5) {
                ForEach(1...5, id: \.self) { star in
                    Image(systemName: "star.fill").foregroundStyle(Color.ink.opacity(0.2)).overlay {
                        Image(systemName: "star.fill").foregroundStyle(Color.accent)
                            .mask { GeometryReader { Rectangle().frame(width: $0.size.width * Rating.fill(star, rating)) } }
                    }
                }
            }
            .font(.system(size: 9)).padding(.top, 3).accessibilityHidden(true)
        }
    }
}

/// Five stars to press, in halves. What a press does is `Rating.pressed`, which the web app shares.
struct StarPicker: View {
    @Binding var rating: Double?
    var size: CGFloat = 23
    var color: Color = .accent
    var empty: Color = .inkSubtle
    var spacing: CGFloat = 38
    @State private var last: Int?
    var body: some View {
        StarRow(rating: rating, size: size, color: color, empty: empty, spacing: spacing) { star in
            Rating.pressed(star, rating, last: last).map { L("editor.rate", ["count": Rating.spoken($0)]) } ?? L("editor.clearRating")
        } press: { star in
            let next = Rating.pressed(star, rating, last: last)
            last = star
            withAnimation(.snappy) { rating = next }
        }
    }
}

/// The least a record has to have. Whole stars, and the lit one again takes it off.
struct StarFloorPicker: View {
    @Binding var floor: Int?
    var spacing: CGFloat = 38
    var body: some View {
        StarRow(rating: floor.map(Double.init), spacing: spacing) { L("editor.rate", ["count": $0]) } press: { star in
            withAnimation(.snappy) { floor = floor == star ? nil : star }
        }
    }
}

private struct StarRow: View {
    var rating: Double?
    var size: CGFloat = 23
    var color: Color = .accent
    var empty: Color = .inkSubtle
    var spacing: CGFloat
    var label: (Int) -> String
    var press: (Int) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                let fill = Rating.fill(star, rating)
                Button { press(star) } label: {
                    Image(systemName: fill == 1 ? "star.fill" : fill > 0 ? "star.leadinghalf.filled" : "star").font(.system(size: size)).foregroundStyle(fill > 0 ? color : empty)
                        .symbolEffect(.bounce, value: fill).frame(width: spacing, height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(star)).accessibilityAddTraits(fill > 0 && star == Int((rating ?? 0).rounded(.up)) ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: rating)
    }
}

struct FormatPicker: View {
    @Binding var format: Format?
    var choices: [Format] = Format.choosable
    var any = false
    var body: some View {
        Picker(L("manual.format"), selection: $format) {
            ForEach(choices) { Text($0.label).tag(Format?.some($0)) }
            if any { Text(L("wishlist.anyFormat")).tag(Format?.none) }
        }
        .pickerStyle(.segmented).controlSize(.large)
        .sensoryFeedback(.selection, trigger: format)
    }
}

/// The page nobody wants to see empty.
struct EmptyState<Actions: View>: View {
    var symbol: String?
    var title: String
    var message: String
    @ViewBuilder var actions: Actions
    var body: some View {
        VStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(Color.inkSubtle).padding(.bottom, 10) }
            Text(title).font(.record(28)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            Text(message).font(.subheadline).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
            VStack(spacing: 4) { actions }.padding(.top, 18)
        }
        .padding(.horizontal, 36).frame(maxWidth: 440).frame(maxWidth: .infinity)
    }
}

struct Notice: View {
    var symbol: String?
    var title: String?
    var message: String
    var action: String?
    var run: () -> Void = {}
    var dismiss: (() -> Void)?
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let symbol { Image(systemName: symbol).foregroundStyle(Color.accent).padding(.top, 1) }
            VStack(alignment: .leading, spacing: 4) {
                if let title { Text(title).font(.subheadline.weight(.semibold)) }
                Text(message).font(.footnote).foregroundStyle(title == nil ? Color.ink : .inkMuted)
                if let action { Button(action, action: run).font(.footnote.weight(.semibold)).foregroundStyle(Color.accent).frame(minHeight: 30) }
            }
            Spacer(minLength: 0)
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.inkMuted).frame(width: 36, height: 36).contentShape(.rect) }
                    .buttonStyle(.plain).accessibilityLabel(L("common.close")).padding(-8)
            }
        }
        .padding(16).background(Color.surface, in: .rect(cornerRadius: 24))
        .accessibilityElement(children: .contain)
    }
}

struct Avatar: View {
    var name: String
    var url: String?
    var size: CGFloat = 44
    private var initials: String {
        let words = name.replacingOccurrences(of: "@", with: "").split(separator: " ")
        return words.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
    var body: some View {
        Artwork(sources: [url.flatMap(ArtSource.init)].compactMap { $0 }, points: size) { _ in
            Color.fillStrong.overlay { Text(initials).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(Color.inkMuted) }
        }
        .frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
    }
}

/// The sheet header the design uses: cancel, a title, and the check that saves.
struct SheetBar: ToolbarContent {
    var title: String = ""
    var canSave = true
    var saveLabel: String?
    var cancel: () -> Void
    var save: (() -> Void)?
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel"), systemImage: "xmark", action: cancel) }
        if let save {
            ToolbarItem(placement: .confirmationAction) {
                Button(saveLabel ?? L("common.save"), systemImage: "checkmark", action: save).buttonStyle(.glassProminent).tint(.accent).disabled(!canSave)
            }
        }
    }
}

extension View {
    /// Grouped screens sit on the canvas, reading screens on paper.
    func page(_ color: Color = .paper) -> some View { background(color.ignoresSafeArea()) }

    /// The large title of a tab, in the record face. The bar draws its own only in the system font.
    func tabTitle(_ title: String, _ subtitle: String = "", ground: Color = .paper) -> some View {
        overlay(alignment: .top) { StatusScrim(ground: ground) }.navigationTitle(title).toolbarTitleDisplayMode(.inlineLarge).toolbar {
            ToolbarItem(placement: .largeTitle) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.record(34)).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
                    if !subtitle.isEmpty { Text(subtitle).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // The bar has a fixed height and its buttons do not make room for a longer title.
                .dynamicTypeSize(...DynamicTypeSize.large)
            }
        }
    }

    /// Hands a file to the share sheet.
    func sharing(_ file: Binding<SharedFile?>) -> some View {
        sheet(item: file) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]).ignoresSafeArea() }
    }
}

struct SharedFile: Identifiable {
    var url: URL
    var id: URL { url }
    static func write(_ text: String, _ stem: String, _ ext: String) throws -> SharedFile {
        let url = FileManager.default.temporaryDirectory.appending(path: McArchive.fileName(stem, ext))
        try Data(text.utf8).write(to: url)
        return SharedFile(url: url)
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    var url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Once the title has scrolled away nothing else keeps the rows off the clock.
private struct StatusScrim: View {
    let ground: Color
    @State private var inset: CGFloat = 0
    var body: some View {
        LinearGradient(stops: [.init(color: ground, location: 0.7), .init(color: ground.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
            .frame(height: inset).frame(maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top).allowsHitTesting(false).accessibilityHidden(true)
            // Not in the body: asking the window for its insets lays it out, which aborts a first layout already running.
            .onGeometryChange(for: CGSize.self, of: \.size) { _ in
                Task { inset = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.top }.first ?? 0 }
            }
    }
}
