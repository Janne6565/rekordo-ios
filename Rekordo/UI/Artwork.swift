import SwiftUI
import ImageIO
import CryptoKit
import OSLog

enum Log {
    static let sync = Logger(subsystem: "de.jannekeipert.musiccollector", category: "sync")
    static let store = Logger(subsystem: "de.jannekeipert.musiccollector", category: "store")
}

enum ArtSource: Hashable {
    case remote(URL)
    case file(URL)
    /// A photo on somebody else's shelf, which only the server may hand out.
    case shared(String)

    init?(_ string: String) {
        guard !string.isEmpty, let url = URL(string: string.hasPrefix("/") ? APIClient.base + string : string) else { return nil }
        self = .remote(url)
    }
    /// Bytes that have not come down yet are fetched from the account when asked for.
    static func photo(_ photo: Photo, _ url: URL) -> ArtSource { .file(url) }
}

/// Loads, shrinks and keeps pictures. Covers stay on disk, so the shelf looks the same offline.
actor ImageStore {
    static let shared = ImageStore()

    private nonisolated(unsafe) static let memory = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 120 * 1024 * 1024
        return cache
    }()
    private let session: URLSession
    private var running: [String: Task<UIImage?, Never>] = [:]
    /// One download for a picture, however many sizes of it are wanted at once.
    private var arriving: [URL: Task<Data?, Never>] = [:]
    /// Files of our own rather than the system's cache, which drops answers that came by way of a
    /// redirect. The Cover Art Archive sends two and takes seconds, so asking it once has to do.
    private let covers = URL.cachesDirectory.appending(path: "cover-files")
    private let sharedFolder = URL.cachesDirectory.appending(path: "shared-covers")

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: configuration)
        for folder in [sharedFolder, covers] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    private static func key(_ source: ArtSource, _ pixels: Int) -> NSString { "\(pixels) \(source)" as NSString }

    /// What is already in memory, for the first frame of a cell.
    nonisolated static func ready(_ source: ArtSource, _ pixels: Int) -> UIImage? { memory.object(forKey: key(source, pixels)) }
    /// The same picture at another size, to look at until the right one is there.
    nonisolated static func nearly(_ source: ArtSource) -> UIImage? { sizes.reversed().lazy.compactMap { ready(source, $0) }.first }
    /// A few sizes only, so the same cover is not decoded once for every layout.
    static let sizes = [120, 240, 400, 800, 1300, 1600]

    func image(_ source: ArtSource, _ pixels: Int) async -> UIImage? {
        let key = Self.key(source, pixels)
        if let held = Self.memory.object(forKey: key) { return held }
        if let task = running[key as String] { return await task.value }
        let task = Task.detached(priority: .userInitiated) { [self] () -> UIImage? in
            guard let data = await bytes(source), let image = Self.shrink(data, pixels) else { return nil }
            Self.memory.setObject(image, forKey: key, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
            return image
        }
        running[key as String] = task
        let image = await task.value
        running[key as String] = nil
        return image
    }

    private func bytes(_ source: ArtSource) async -> Data? {
        switch source {
        case .file(let url): return try? Data(contentsOf: url)
        case .remote(let url):
            return await cover(url)
        case .shared(let id):
            let file = sharedFolder.appending(path: id)
            if let held = try? Data(contentsOf: file) { return held }
            guard let data = try? await FriendsAPI.photo(id) else { return nil }
            try? data.write(to: file)
            return data
        }
    }

    private func file(_ url: URL) -> URL {
        covers.appending(path: SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    private func cover(_ url: URL, ahead: Bool = false) async -> Data? {
        let file = file(url)
        if let held = try? Data(contentsOf: file) { return held }
        // One fetched ahead may have been refused the mobile network, which says nothing about this one.
        if let task = arriving[url], let data = await task.value { return data }
        if let held = try? Data(contentsOf: file) { return held }
        let session = session
        let task = Task.detached(priority: ahead ? .utility : .userInitiated) { () -> Data? in
            var request = URLRequest(url: url)
            request.allowsExpensiveNetworkAccess = !ahead
            request.allowsConstrainedNetworkAccess = !ahead
            guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            // Only what is a picture, or an error page would be the cover for good.
            guard let picture = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(picture) > 0 else { return nil }
            try? data.write(to: file, options: .atomic)
            return data
        }
        arriving[url] = task
        let data = await task.value
        if arriving[url] == task { arriving[url] = nil }
        return data
    }

    /// Brings down what is not here yet, a few at a time and never over a mobile connection.
    func fetchAhead(_ sources: [ArtSource]) async {
        let wanted = sources.compactMap { if case .remote(let url) = $0 { url } else { nil } }.uniqued
            .filter { !FileManager.default.fileExists(atPath: file($0).path) }
        await withTaskGroup(of: Void.self) { group in
            for (at, url) in wanted.enumerated() {
                if at >= 4 { await group.next() }
                if Task.isCancelled { return }
                group.addTask { _ = await self.cover(url, ahead: true) }
            }
        }
    }

    static func shrink(_ data: Data, _ pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

/// The first of several pictures that can be had, over a ground that stands in for it.
struct Artwork<Ground: View>: View {
    var sources: [ArtSource]
    /// The longest edge in points.
    var points: CGFloat
    @ViewBuilder var ground: (_ missing: Bool) -> Ground

    @State private var image: UIImage?
    @State private var missing = false
    @Environment(\.displayScale) private var scale

    private var pixels: Int {
        let wanted = Int(points * scale)
        return ImageStore.sizes.first { $0 >= wanted } ?? 1600
    }

    var body: some View {
        ZStack {
            ground(missing || sources.isEmpty)
            if let shown = image ?? sources.first.flatMap({ ImageStore.ready($0, pixels) ?? ImageStore.nearly($0) }) {
                Image(uiImage: shown).resizable().scaledToFill().transition(.opacity)
            }
        }
        .task(id: sources) {
            if let first = sources.first, let ready = ImageStore.ready(first, pixels) { image = ready; return }
            for source in sources {
                if let found = await ImageStore.shared.image(source, pixels) {
                    withAnimation(.easeOut(duration: 0.2)) { image = found; missing = false }
                    return
                }
                if Task.isCancelled { return }
            }
            image = nil
            missing = true
        }
    }
}
