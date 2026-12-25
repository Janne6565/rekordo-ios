import SwiftUI

/// Lets the dice choose from the shelf.
struct RollSheet: View {
    @State var format: Format?
    @State var minRating: Int?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var slots: [Int: Copy] = [:]
    @State private var position = 0.0
    @State private var phase = Phase.open
    @State private var passed: [Copy] = []
    @State private var throwing: Task<Void, Never>?
    enum Phase { case open, rolling, landed }

    init(format: Format?, minRating: Int?) { (_format, _minRating) = (State(initialValue: format), State(initialValue: minRating)) }

    private var pool: [Copy] { model.copies.filter { copy in (format == nil || copy.format(in: model.release(copy)) == format) && (copy.rating ?? 0) >= Double(minRating ?? 0) } }
    private var winner: Copy? { phase == .landed ? slots[Int(position.rounded())] : nil }
    private var chrome: CoverChrome { .of(winner.flatMap(model.release)?.coverTheme, night: scheme == .dark) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                RollWheel(position: position, slots: slots, landed: phase == .landed).frame(height: 250).padding(.top, 20)
                words.frame(minHeight: 130, alignment: .top).padding(.top, 26).padding(.horizontal, 28)
                Spacer(minLength: 12)
                if phase == .open { choices } else if phase == .landed, !passed.isEmpty { history }
                buttons.padding(.top, 20)
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
            .foregroundStyle(phase == .landed ? chrome.ink : .ink)
            .background { (phase == .landed ? chrome.background : .canvas).ignoresSafeArea().animation(.easeInOut(duration: 0.4), value: phase) }
            .environment(\.colorScheme, (phase == .landed ? chrome.scheme : nil) ?? scheme)
            .onReceive(NotificationCenter.default.publisher(for: .shaken)) { _ in if phase != .rolling, !pool.isEmpty { roll() } }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("roll.close"), systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.large])
        .onAppear { if slots.isEmpty { deal() } }
        .onChange(of: format) { deal() }
        .onChange(of: minRating) { deal() }
        .onDisappear { throwing?.cancel() }
        .sensoryFeedback(.success, trigger: phase) { $1 == .landed }
    }

    @ViewBuilder private var words: some View {
        switch phase {
        case .open:
            VStack(spacing: 8) { Text(L("roll.invite")).font(.recordTitle); Text(L("roll.inviteBody")).font(.callout).foregroundStyle(Color.inkMuted) }.multilineTextAlignment(.center)
        case .rolling: Text(L("roll.throwingTitle", ["pool": pool.count])).foregroundStyle(Color.inkMuted)
        case .landed:
            if let winner, let release = model.release(winner) {
                VStack(spacing: 5) {
                    Text(release.title).font(.recordTitle).lineLimit(3)
                    Text(release.artistName).font(.body.weight(.semibold)).foregroundStyle(chrome.accent)
                    Text([winner.format(in: release).label, release.year.map(String.init), winner.condition?.label, winner.rating.map(Rating.stars)].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(chrome.muted).padding(.top, 3)
                }
                .multilineTextAlignment(.center).transition(.opacity).accessibilityElement(children: .combine)
            }
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Heading(L("roll.from"))
            Card {
                CardRow(title: L("manual.format")) {
                    Picker(L("manual.format"), selection: $format) { Text(L("roll.poolEverything")).tag(Format?.none); ForEach(Format.choosable) { Text($0.label).tag(Format?.some($0)) } }.tint(.inkMuted)
                }
                CardRow(title: L("detail.rating")) {
                    Picker(L("detail.rating"), selection: $minRating) { Text(L("rating.any")).tag(Int?.none); ForEach([3, 4, 5], id: \.self) { Text($0 == 5 ? L("finder.fiveStars") : L("finder.stars", ["count": $0])).tag(Int?.some($0)) } }.tint(.inkMuted)
                }
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("roll.passedOn")).font(.footnote).foregroundStyle(chrome.muted)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(passed) { copy in
                        Button { bringBack(copy) } label: {
                            Artwork(sources: model.art(copy), points: 48) { SleeveGround(title: model.release(copy)?.title, missing: $0, side: 48) }.frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 4))
                        }
                        .buttonStyle(PressStyle()).accessibilityLabel(model.release(copy)?.title ?? "")
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder private var buttons: some View {
        if phase == .landed {
            HStack(spacing: 10) {
                BigButton(title: L("roll.again"), symbol: "dice", role: .quiet) { roll() }.disabled(pool.count < 2)
                BigButton(title: L("roll.openCopy")) { let id = winner?.id; dismiss(); if let id { model.record = RecordRoute(id: id) } }
            }
        } else {
            BigButton(title: phase == .rolling ? L("roll.rolling") : pool.isEmpty ? L("roll.emptyPool") : L("roll.action", count: pool.count), symbol: "dice") { roll() }.disabled(phase == .rolling || pool.isEmpty)
        }
    }

    private func deal() {
        let pool = pool, here = Int(position.rounded())
        slots = [:]
        guard !pool.isEmpty else { return }
        for slot in here - 3...here + 3 { slots[slot] = pool.randomElement() }
    }

    private func roll() {
        let pool = pool, last = winner
        guard let pick = pool.filter({ $0.id != last?.id }).randomElement() ?? pool.first else { return }
        if let last { passed.removeAll { $0.id == last.id }; passed.insert(last, at: 0); passed = Array(passed.prefix(12)) }
        if let key = pick.catalogueKey { model.enrich(key) }
        let from = Int(position.rounded()), to = from + 26
        var next = slots.filter { abs($0.key - from) <= 3 }
        for slot in from...to + 3 where next[slot] == nil { next[slot] = pool.randomElement() }
        next[to] = pick
        if pool.count > 1 { for near in [to - 1, to + 1] { next[near] = pool.filter { $0.id != pick.id }.randomElement() } }
        slots = next
        throwing?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { phase = .rolling }
        let time = still ? 0.2 : 4.2
        withAnimation(still ? .linear(duration: time) : .timingCurve(0.16, 0.42, 0.08, 1, duration: time)) { position = Double(to) }
        throwing = Task {
            try? await Task.sleep(for: .seconds(time))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) { phase = .landed }
            UIAccessibility.post(notification: .announcement, argument: model.release(pick)?.title ?? "")
        }
    }

    private func bringBack(_ copy: Copy) {
        if let winner { passed = [winner] + passed.filter { $0.id != copy.id && $0.id != winner.id } }
        withAnimation(.snappy) { slots[Int(position.rounded())] = copy }
    }
}

private struct RollWheel: View, @preconcurrency Animatable {
    var position: Double
    var slots: [Int: Copy]
    var landed: Bool
    @Environment(AppModel.self) private var model
    var animatableData: Double { get { position } set { position = newValue } }

    var body: some View {
        let middle = Int(position.rounded())
        ZStack {
            ForEach(middle - 3...middle + 3, id: \.self) { slot in
                if let copy = slots[slot] {
                    let away = Double(slot) - position
                    SleeveMark(format: landed && slot == middle ? copy.format(in: model.release(copy)) : .other, sources: model.art(copy), title: model.release(copy)?.title, large: landed && slot == middle)
                        .frame(width: 257).offset(x: 21)
                        .scaleEffect(1 - min(abs(away), 2) * 0.17).offset(x: away * 196).opacity(landed && slot != middle ? 0 : 1 - min(1, abs(away) * 0.42)).zIndex(-abs(away))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: middle)
        .accessibilityHidden(true)
    }
}

extension Notification.Name { static let shaken = Notification.Name("shaken") }
extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake { NotificationCenter.default.post(name: .shaken, object: nil) }
    }
}
