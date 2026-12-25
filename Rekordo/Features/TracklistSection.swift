import SwiftUI

extension Tracklist {
    static let cap = 30
    var total: Int { media.reduce(0) { $0 + $1.tracks.count } }
    var knownMs: Int? { let known = media.flatMap(\.tracks).compactMap(\.lengthMs); return known.isEmpty ? nil : known.reduce(0, +) }
    func capped(_ limit: Int = Tracklist.cap) -> [TrackMedium] {
        var budget = limit
        return media.compactMap { medium in
            guard budget > 0 else { return nil }
            defer { budget -= medium.tracks.count }
            var part = medium
            part.tracks = Array(medium.tracks.prefix(budget))
            return part
        }
    }
    static func length(_ ms: Int?) -> String {
        guard let ms, ms >= 0 else { return "" }
        let seconds = Int((Double(ms) / 1000).rounded())
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

struct TracklistSection: View {
    var releaseId: String?
    var chrome: CoverChrome = .plain
    var trackCount: Int?
    var discCount: Int?
    /// Somebody else's record says a little less when the catalogue is away.
    var shared = false
    @Environment(AppModel.self) private var model
    @State private var tracklist: Tracklist?
    @State private var unreachable = false
    @State private var expanded = false
    @State private var attempt = 0

    private var summary: String {
        let tracks = (tracklist?.total).flatMap { $0 > 0 ? $0 : nil } ?? tracklist?.trackCount ?? trackCount
        let discs = (tracklist?.media.count).flatMap { $0 > 0 ? $0 : nil } ?? tracklist?.discCount ?? discCount
        if tracklist == nil && !unreachable { return L("tracklist.reading") }
        guard let tracks else { return L("tracklist.none") }
        var parts = [L("tracklist.tracks", count: tracks)]
        if let discs, discs > 1 { parts.append(L("tracklist.discs", count: discs)) }
        if let ms = tracklist?.knownMs {
            let minutes = Int((Double(ms) / 60_000).rounded())
            parts.append(minutes >= 60 ? L("tracklist.hoursMinutes", ["hours": minutes / 60, "minutes": minutes % 60]) : L("tracklist.minutes", ["count": minutes]))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        if let releaseId {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L("tracklist.label")).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(summary).font(.footnote).foregroundStyle(chrome.muted)
                }
                if unreachable {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L(shared ? "tracklist.unreachableShared" : "tracklist.unreachable")).font(.subheadline)
                        Button(L("tracklist.retry")) { unreachable = false; attempt += 1 }.font(.subheadline.weight(.semibold)).foregroundStyle(chrome.accent).frame(minHeight: 36)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(chrome.surface, in: .rect(cornerRadius: 20))
                } else if let tracklist {
                    if tracklist.absence != nil || tracklist.media.isEmpty {
                        Text(L(tracklist.absence == .handEntered ? "tracklist.absent.handEntered" : tracklist.absence == .discogs ? "tracklist.absent.discogs" : "tracklist.absent.notInCatalogue"))
                            .font(.subheadline).foregroundStyle(chrome.muted)
                    } else { rows(tracklist) }
                } else { waiting }
            }
            .task(id: "\(releaseId) \(attempt)") { await load(releaseId) }
        }
    }

    private func load(_ id: String) async {
        if ManualID.isManual(id) { tracklist = Tracklist(absence: .handEntered); return }
        if let held = model.store.tracklist(id) { tracklist = held; return }
        do {
            let body = try await Catalogue.tracklist(id)
            let read = Tracklist(json: body)
            // Only an answer with songs in it is final: the catalogue may learn the rest later.
            if !read.media.isEmpty { model.store.keepTracklist(id, body) }
            withAnimation { tracklist = read }
        } catch { if !Task.isCancelled { unreachable = true } }
    }

    private func rows(_ list: Tracklist) -> some View {
        let shown = expanded ? list.media : list.capped(), hidden = list.total - shown.reduce(0) { $0 + $1.tracks.count }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown.indices, id: \.self) { index in
                let medium = shown[index]
                if list.media.count > 1 {
                    Text([L("tracklist.medium", ["format": medium.format ?? L("tracklist.disc"), "position": medium.position, "total": list.media.count]), medium.title?.nilIfEmpty].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote.weight(.semibold)).foregroundStyle(chrome.muted).padding(.top, 14).padding(.bottom, 6)
                }
                ForEach(medium.tracks.indices, id: \.self) { at in
                    let track = medium.tracks[at]
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(track.number).font(.footnote).monospacedDigit().foregroundStyle(chrome.muted).frame(width: 34, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title).font(.callout)
                            if let artist = track.artistName { Text(artist).font(.footnote).foregroundStyle(chrome.muted) }
                        }
                        .padding(.trailing, 10)
                        Spacer(minLength: 0)
                        Text(Tracklist.length(track.lengthMs)).font(.footnote).monospacedDigit().foregroundStyle(chrome.muted)
                    }
                    .padding(.vertical, 9)
                    .overlay(alignment: .top) { Rectangle().fill(chrome.ink.opacity(0.12)).frame(height: 0.5) }
                    .accessibilityElement(children: .combine)
                }
            }
            if hidden > 0 { Button(L("tracklist.showRemainingShort", ["count": hidden])) { withAnimation { expanded = true } }.font(.subheadline.weight(.semibold)).foregroundStyle(chrome.accent).frame(minHeight: 44) }
        }
    }

    private var waiting: some View {
        VStack(spacing: 0) {
            ForEach(0..<min(max(trackCount ?? 8, 3), Tracklist.cap), id: \.self) { row in
                HStack { Text(verbatim: "00").frame(width: 34, alignment: .leading); Text(String(repeating: "x", count: 14 + row * 7 % 13)); Spacer(); Text(verbatim: "0:00") }
                    .font(.callout).padding(.vertical, 9).overlay(alignment: .top) { Rectangle().fill(chrome.ink.opacity(0.12)).frame(height: 0.5) }
            }
        }
        .redacted(reason: .placeholder).foregroundStyle(chrome.muted).accessibilityHidden(true)
    }
}
