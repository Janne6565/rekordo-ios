import SwiftUI

/// Somebody signed in on a phone that already has a shelf. Nothing moves until they say how.
struct FirstSyncSheet: View {
    @Environment(AppModel.self) private var model
    @State private var comparison: ShelfComparison?
    @State private var unreachable = false
    @State private var choice = FirstSyncStrategy.merge
    @State private var plan = ReviewPlan()
    @State private var path: [Page] = []
    @State private var working = false
    @State private var failed = false
    @State private var file: SharedFile?
    enum Page: Hashable { case difference, review, drop }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let comparison {
                    switch comparison.outcome {
                    case .emptyAccount: waiting(L("conflict.uploading.title", count: comparison.localCopies), L("conflict.uploading.body"))
                    case .noLoss: noLoss(comparison)
                    case .conflict: question(comparison)
                    }
                } else if unreachable {
                    EmptyState(symbol: "wifi.slash", title: L("conflict.unreachable.title"), message: L("conflict.unreachable.body")) {
                        BigButton(title: L("conflict.unreachable.retry")) { Task { await compare() } }
                        BigButton(title: L("conflict.unreachable.open"), role: .plain) { model.firstSyncPostponed = true }
                    }
                    .frame(maxHeight: .infinity)
                } else { waiting(L("conflict.comparing.title"), L("conflict.comparing.body", count: model.copies.count)) }
            }
            .frame(maxWidth: .infinity).page(.canvas)
            .navigationDestination(for: Page.self) { page in
                if let comparison {
                    switch page {
                    case .difference: difference(comparison)
                    case .review: review(comparison)
                    case .drop: drop(comparison)
                    }
                }
            }
        }
        .task { if comparison == nil { await compare() } }
        .sharing($file)
    }

    // MARK: Pages

    private func waiting(_ title: String, _ message: String) -> some View {
        VStack(spacing: 0) {
            if !failed { ProgressView().controlSize(.large).padding(.bottom, 24) }
            EmptyState(title: title, message: message) { if failed { failure; BigButton(title: L("common.tryAgain")) { run(.merge) } } }
        }
        .frame(maxHeight: .infinity)
    }
    private var failure: some View { Text(L("conflict.failed")).font(.footnote).foregroundStyle(Color.remove).padding(.horizontal, 18) }

    private func sides(_ c: ShelfComparison) -> some View {
        HStack(alignment: .top) {
            side(c.localCovers, L("conflict.copies", count: c.localCopies), L("conflict.sides.local"), c.localChangedAt)
            side(c.accountCovers, L("conflict.copies", count: c.accountCopies), L("conflict.sides.account"), c.accountChangedAt)
        }
    }
    private func side(_ covers: [EntryLabel], _ count: String, _ place: String, _ changed: Int?) -> some View {
        VStack(spacing: 2) {
            ZStack {
                ForEach(covers.indices, id: \.self) { i in
                    Artwork(sources: [covers[i].coverUrl.flatMap(ArtSource.init)].compactMap { $0 }, points: 62) { SleeveGround(title: covers[i].title, missing: $0, side: 62) }
                        .frame(width: 62, height: 62).clipShape(.rect(cornerRadius: 3)).shadow(color: .black.opacity(0.18), radius: 3, y: 2)
                        .rotationEffect(.degrees((Double(i) - 1.5) * 5)).offset(x: (CGFloat(i) - CGFloat(covers.count - 1) / 2) * 17)
                }
            }
            .frame(height: 84).accessibilityHidden(true)
            Text(count).font(.body.weight(.semibold))
            Text(place).font(.footnote).foregroundStyle(Color.inkMuted)
            Text(changed.map { Dates.medium(ms: $0) } ?? L("conflict.never")).font(.caption).foregroundStyle(Color.inkMuted)
        }
        .frame(maxWidth: .infinity)
    }

    private func scroll(@ViewBuilder _ content: () -> some View, @ViewBuilder footer: () -> some View) -> some View {
        ScrollView { VStack(alignment: .leading, spacing: 0, content: content).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 20).frame(maxWidth: 560).frame(maxWidth: .infinity) }
            .safeAreaInset(edge: .bottom) { VStack(spacing: 4) { if failed { failure }; footer() }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8).frame(maxWidth: 560).frame(maxWidth: .infinity).background { LinearGradient(colors: [.canvas.opacity(0), .canvas], startPoint: .top, endPoint: .init(x: 0.5, y: 0.35)).ignoresSafeArea() } }
            .page(.canvas).disabled(working)
    }

    private func noLoss(_ c: ShelfComparison) -> some View {
        scroll {
            sides(c)
            Text(L("conflict.noLoss.title", count: c.onlyAccount.count)).font(.record(28)).padding(.horizontal, 4).padding(.top, 24).accessibilityAddTraits(.isHeader)
            Text(L("conflict.noLoss.body", ["copies": c.mergedCopies, "wishes": c.mergedWishes])).foregroundStyle(Color.inkMuted).padding(.horizontal, 4).padding(.top, 8)
        } footer: {
            BigButton(title: L("conflict.noLoss.continue"), busy: working) { run(.merge) }
            if c.differences > 0 { BigButton(title: L("conflict.noLoss.show", count: c.differences), role: .plain) { path = [.difference] } }
        }
    }

    private func question(_ c: ShelfComparison) -> some View {
        scroll {
            sides(c)
            Text(L("conflict.conflict.title")).font(.record(28)).padding(.horizontal, 4).padding(.top, 24).accessibilityAddTraits(.isHeader)
            Text(L("conflict.conflict.body")).foregroundStyle(Color.inkMuted).padding(.horizontal, 4).padding(.top, 8)
            Card {
                option(.merge, L("conflict.keepBoth"), L("conflict.copies", count: c.mergedCopies), L("conflict.keepBothBody", count: c.values.count))
                option(.keepLocal, L("conflict.keepLocal"), L("conflict.copies", count: c.localCopies), L("conflict.dropsAccount", count: c.onlyAccount.count))
                option(.keepAccount, L("conflict.keepAccount"), L("conflict.copies", count: c.accountCopies), L("conflict.dropsLocal", count: c.onlyLocal.count))
            }
            .sensoryFeedback(.selection, trigger: choice).padding(.top, 20)
            Card {
                Button { path = [.difference] } label: { CardRow(title: L("conflict.seeDifference")) { HStack(spacing: 8) { Text(L("conflict.entries", count: c.differences)).foregroundStyle(Color.inkMuted); Chevron() } } }.buttonStyle(PressStyle())
                Button { path = [.review] } label: { CardRow(title: L("conflict.review.title")) { Chevron() } }.buttonStyle(PressStyle())
            }
            .padding(.top, 18)
            Text(L("conflict.rows.photos", count: c.photos)).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18).padding(.top, 8)
        } footer: {
            BigButton(title: L(choice == .merge ? "conflict.keepBoth" : choice == .keepLocal ? "conflict.keepLocal" : "conflict.keepAccount"), busy: working) {
                let gone = c.dropped(keeping: choice == .keepLocal ? .local : .account)
                if choice == .merge || gone.isEmpty && c.values.isEmpty { run(choice) } else { path = [.drop] }
            }
        }
    }
    private func option(_ value: FirstSyncStrategy, _ title: String, _ count: String, _ detail: String) -> some View {
        Button { choice = value } label: {
            HStack(spacing: 14) {
                Dot(on: choice == value)
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text(title).font(.body.weight(.semibold)); Spacer(); Text(count).foregroundStyle(Color.inkMuted) }
                    Text(detail).font(.subheadline).foregroundStyle(Color.inkMuted).multilineTextAlignment(.leading)
                }
            }
            .padding(16).contentShape(.rect)
        }
        .buttonStyle(PressStyle()).accessibilityAddTraits(choice == value ? .isSelected : [])
    }

    private func drop(_ c: ShelfComparison) -> some View {
        let local = choice == .keepLocal, gone = c.dropped(keeping: local ? .local : .account), copies = gone.filter { !$0.isWish }.count, side = local ? "local" : "account"
        return scroll {
            Text(L("conflict.drop.\(side)Title", count: gone.count)).font(.record(28)).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
            Text(L("conflict.drop.\(side)Body", ["copies": copies, "wishes": gone.count - copies, "edits": c.values.count, "photos": c.photos])).foregroundStyle(Color.inkMuted).padding(.horizontal, 4).padding(.top, 8)
            if !gone.isEmpty {
                Card {
                    Button { file = try? .write(ShelfComparison.csv(gone), "rekordo-dropped", "csv") } label: { CardRow(title: L("conflict.drop.export", count: gone.count), symbol: "square.and.arrow.down") { Chevron() } }.buttonStyle(PressStyle())
                }
                .padding(.top, 20)
                Card { ForEach(gone) { entry($0.label, $0.isWish) { EmptyView() } } }.padding(.top, 16)
            }
        } footer: {
            BigButton(title: L(local ? "conflict.keepLocal" : "conflict.keepAccount"), busy: working, role: .remove) { run(choice) }
        }
    }

    private func difference(_ c: ShelfComparison) -> some View {
        scroll {
            Text(L("conflict.difference.lede", count: c.differences, ["copies": c.identicalCopies, "wishes": c.identicalWishes])).foregroundStyle(Color.inkMuted).padding(.horizontal, 4)
            if !c.values.isEmpty {
                Heading(L("conflict.difference.both", ["count": c.values.count])).padding(.top, 24).padding(.bottom, 8)
                VStack(spacing: 10) {
                    ForEach(c.values) { value in
                        VStack(alignment: .leading, spacing: 8) {
                            entry(value.label, value.isWish, field: value.field) { EmptyView() }.padding(.horizontal, -14)
                            line(value, .local)
                            line(value, .account)
                            Text(L("conflict.difference.wins", ["side": L(value.winner == .local ? "conflict.sides.localShort" : "conflict.sides.accountShort")])).font(.footnote).foregroundStyle(Color.accent)
                        }
                        .padding(.horizontal, 14).padding(.bottom, 14).background(Color.surface, in: .rect(cornerRadius: 26))
                    }
                }
            }
            ForEach([(c.onlyLocal, "conflict.difference.onlyLocalPhone"), (c.onlyAccount, "conflict.difference.onlyAccount")], id: \.1) { entries, key in
                if !entries.isEmpty {
                    Heading(L(key, ["count": entries.count])).padding(.top, 24).padding(.bottom, 8)
                    Card { ForEach(entries) { item in entry(item.label, item.isWish) { Text(Dates.medium(ms: item.changedAt)).font(.footnote).foregroundStyle(Color.inkMuted) } } }
                }
            }
        } footer: { BigButton(title: L("conflict.keepBoth"), busy: working) { run(.merge) } }
        .navigationTitle(L("conflict.difference.title")).navigationBarTitleDisplayMode(.inline)
    }
    private func line(_ value: ValueDifference, _ side: ShelfSide) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: "\(L(side == .local ? "conflict.sides.localShort" : "conflict.sides.accountShort")) · \(when(side == .local ? value.localAt : value.accountAt))").font(.footnote).foregroundStyle(Color.inkMuted)
            Text(value.field.describe(side == .local ? value.local : value.account, currency: value.currency)).font(.subheadline)
        }
    }
    private func when(_ ms: Int) -> String { ms > 0 ? Dates.medium(ms: ms) : L("conflict.never") }

    private func review(_ c: ShelfComparison) -> some View {
        let total = c.onlyLocal.count + c.onlyAccount.count + c.values.count
        return scroll {
            Text(L("conflict.review.undecided")).foregroundStyle(Color.inkMuted).padding(.horizontal, 4)
            if !c.values.isEmpty {
                Heading(L("conflict.review.values", ["count": c.values.count])).padding(.top, 24).padding(.bottom, 8)
                VStack(spacing: 10) {
                    ForEach(c.values) { value in
                        VStack(alignment: .leading, spacing: 4) {
                            entry(value.label, value.isWish, field: value.field) { EmptyView() }.padding(.horizontal, -12)
                            HStack(alignment: .top, spacing: 8) { pick(value, .local); pick(value, .account) }
                        }
                        .padding(.horizontal, 12).padding(.bottom, 12).background(Color.surface, in: .rect(cornerRadius: 26))
                    }
                }
            }
            ForEach([(c.onlyLocal, "conflict.difference.onlyLocalPhone"), (c.onlyAccount, "conflict.difference.onlyAccount")], id: \.1) { entries, key in
                if !entries.isEmpty {
                    Heading(L(key, ["count": entries.count])).padding(.top, 24).padding(.bottom, 8)
                    Card {
                        ForEach(entries) { item in
                            let kept = !plan.dropped.contains(item.id)
                            Button { withAnimation(.snappy) { if kept { plan.dropped.insert(item.id) } else { plan.dropped.remove(item.id) } } } label: {
                                entry(item.label, item.isWish) { HStack(spacing: 10) { Text(L(kept ? "conflict.review.keep" : "conflict.review.drop")).font(.footnote).foregroundStyle(kept ? Color.inkMuted : .remove); Dot(on: kept) } }.opacity(kept ? 1 : 0.55)
                            }
                            .buttonStyle(PressStyle()).accessibilityAddTraits(kept ? .isSelected : [])
                        }
                    }
                }
            }
            Text(L("conflict.rows.photos", count: c.photos)).font(.footnote).foregroundStyle(Color.inkMuted).padding(.horizontal, 18).padding(.top, 12)
        } footer: {
            Text(L("conflict.review.applyTotal", ["copies": c.reviewed(plan, wishes: false), "wishes": c.reviewed(plan, wishes: true)])).font(.footnote).foregroundStyle(Color.inkMuted)
            BigButton(title: L("conflict.review.apply"), busy: working) { apply(c) }
        }
        .navigationTitle(L("conflict.review.title")).navigationBarTitleDisplayMode(.inline)
        .navigationSubtitle(L("conflict.review.progress", ["done": c.decided(plan), "total": total]))
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(L("conflict.review.keepAll")) { withAnimation { plan = ReviewPlan() } }.disabled(plan == ReviewPlan()) } }
    }
    private func pick(_ value: ValueDifference, _ side: ShelfSide) -> some View {
        let on = (plan.picks[value.key] ?? value.winner) == side
        return Button { withAnimation(.snappy) { plan.picks[value.key] = side } } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack { line(value, side).lineLimit(4); Spacer(minLength: 4); Dot(on: on) }.multilineTextAlignment(.leading)
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading).background(on ? Color.accent.opacity(0.1) : .fill, in: .rect(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(on ? Color.accent : .clear, lineWidth: 1.5) }
        }
        .buttonStyle(PressStyle()).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func entry(_ label: EntryLabel, _ wish: Bool, field: ReviewField? = nil, @ViewBuilder _ trailing: () -> some View) -> some View {
        HStack(spacing: 14) {
            SleeveMark(format: label.format, sources: [label.coverUrl.flatMap(ArtSource.init)].compactMap { $0 }, title: label.title, wished: wish).frame(width: 56)
            VStack(alignment: .leading, spacing: 1) {
                Text(label.title).font(.callout.weight(.semibold)).lineLimit(1)
                Text([label.artistName, field.map { L("conflict.field.\($0.rawValue)") } ?? L(wish ? "conflict.kind.wish" : "conflict.kind.copy")].filter { !$0.isEmpty }.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.inkMuted).lineLimit(1)
            }
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 14).padding(.vertical, 9).contentShape(.rect)
    }

    // MARK: Doing it

    private func compare() async {
        unreachable = false
        do {
            let found = try await model.engine.compare()
            withAnimation { comparison = found }
            if found.outcome == .emptyAccount || found.differences == 0 { run(.merge) }
        } catch { if !Task.isCancelled { withAnimation { unreachable = true } } }
    }

    private func run(_ strategy: FirstSyncStrategy) {
        guard let c = comparison else { return }
        finish {
            _ = try await model.engine.firstSync(strategy)
            if c.differences == 0 || c.outcome == .emptyAccount { return nil }
            let arrived = strategy == .keepLocal ? [] : c.onlyAccount
            return SyncOutcome(resolution: strategy == .merge ? .merged : strategy == .keepLocal ? .keptLocal : .keptAccount, arrived: arrived.count, edits: c.values.count, ids: arrived.filter { !$0.isWish }.map(\.id))
        }
    }
    private func apply(_ c: ShelfComparison) {
        finish {
            _ = try await model.engine.firstSync(reviewed: plan, of: c)
            let arrived = c.onlyAccount.filter { !plan.dropped.contains($0.id) }
            return SyncOutcome(resolution: .reviewed, arrived: arrived.count, edits: c.values.count, ids: arrived.filter { !$0.isWish }.map(\.id))
        }
    }
    private func finish(_ work: @escaping () async throws -> SyncOutcome?) {
        guard !working else { return }
        (working, failed) = (true, false)
        Task {
            do { model.firstSyncDone(try await work()) } catch { withAnimation { failed = true } }
            working = false
        }
    }
}

private struct Dot: View {
    var on: Bool
    var body: some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 23)).foregroundStyle(on ? Color.accent : .inkSubtle).symbolRenderingMode(.hierarchical).accessibilityHidden(true)
    }
}
