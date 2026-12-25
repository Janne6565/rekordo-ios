import SwiftUI
import ImageIO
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
    private let sharedFolder = URL.cachesDirectory.appending(path: "shared-covers")

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 600 << 20, directory: .cachesDirectory.appending(path: "covers"))
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: configuration)
        try? FileManager.default.createDirectory(at: sharedFolder, withIntermediateDirectories: true)
    }

    private static func key(_ source: ArtSource, _ pixels: Int) -> NSString { "\(pixels) \(source)" as NSString }

    /// What is already in memory, for the first frame of a cell.
    nonisolated static func ready(_ source: ArtSource, _ pixels: Int) -> UIImage? { memory.object(forKey: key(source, pixels)) }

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
            guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        case .shared(let id):
            let file = sharedFolder.appending(path: id)
            if let held = try? Data(contentsOf: file) { return held }
            guard let data = try? await FriendsAPI.photo(id) else { return nil }
            try? data.write(to: file)
            return data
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
        // A few sizes only, so the same cover is not decoded once for every layout.
        let wanted = Int(points * scale)
        return [120, 240, 400, 800, 1300].first { $0 >= wanted } ?? 1600
    }

    var body: some View {
        ZStack {
            ground(missing || sources.isEmpty)
            if let shown = image ?? sources.first.flatMap({ ImageStore.ready($0, pixels) }) {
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
