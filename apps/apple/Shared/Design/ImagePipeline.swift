import SwiftUI
import CryptoKit
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

/// Small two-level image cache: decoded images in memory (NSCache), raw bytes on disk (Caches/Skjold/Images).
/// Keys ignore the `token` query item so a new login does not invalidate artwork.
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private let memory = NSCache<NSString, PlatformImage>()
    private let directory: URL
    private let session: URLSession

    init() {
        let directory = AppPaths.cachesDirectory.appendingPathComponent("Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)
        memory.totalCostLimit = 150 * 1024 * 1024
        memory.countLimit = 600
    }

    func cachedImage(for url: URL) -> PlatformImage? {
        memory.object(forKey: Self.key(for: url) as NSString)
    }

    func image(for url: URL) async -> PlatformImage? {
        let key = Self.key(for: url)
        if let hit = memory.object(forKey: key as NSString) { return hit }

        if url.isFileURL {
            guard let data = try? Data(contentsOf: url), let image = PlatformImage(data: data) else { return nil }
            memory.setObject(image, forKey: key as NSString, cost: data.count)
            return image
        }

        let file = directory.appendingPathComponent(Self.hash(key))
        if let data = try? Data(contentsOf: file), let image = PlatformImage(data: data) {
            memory.setObject(image, forKey: key as NSString, cost: data.count)
            return image
        }

        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            guard let image = PlatformImage(data: data) else { return nil }
            try? data.write(to: file, options: .atomic)
            memory.setObject(image, forKey: key as NSString, cost: data.count)
            return image
        } catch {
            return nil
        }
    }

    /// Raw bytes (used to store artwork with offline downloads and for Now Playing artwork).
    func data(for url: URL) async -> Data? {
        let file = directory.appendingPathComponent(Self.hash(Self.key(for: url)))
        if let data = try? Data(contentsOf: file) { return data }
        guard let result = try? await session.data(from: url) else { return nil }
        let (data, response) = result
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
        try? data.write(to: file, options: .atomic)
        return data
    }

    func invalidate(_ urls: [URL]) {
        for url in urls {
            let key = Self.key(for: url)
            memory.removeObject(forKey: key as NSString)
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(Self.hash(key)))
        }
    }

    func removeAll() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var diskUsage: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { total, url in
            total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    private static func key(for url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        components.queryItems = components.queryItems?.filter { $0.name != "token" }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        return components.string ?? url.absoluteString
    }

    private static func hash(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Widths requested from `/api/images` – also used to invalidate after "Fix match".
enum ImageWidth {
    #if os(tvOS)
    static let poster = 500
    static let backdrop = 1920
    static let thumb = 780
    static let logo = 800
    static let profile = 400
    #else
    static let poster = 400
    static let backdrop = 1280
    static let thumb = 640
    static let logo = 600
    static let profile = 300
    #endif
}

/// Async image view backed by `ImagePipeline`. Shows a neutral placeholder while loading.
struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var placeholderSymbol: String? = "photo"

    @State private var image: PlatformImage?

    init(url: URL?, contentMode: ContentMode = .fill, placeholderSymbol: String? = "photo") {
        self.url = url
        self.contentMode = contentMode
        self.placeholderSymbol = placeholderSymbol
        _image = State(initialValue: url.flatMap { ImagePipeline.shared.cachedImage(for: $0) })
    }

    var body: some View {
        ZStack {
            // The placeholder stays under a filling image while it fades in (no dark dip mid-fade).
            if let placeholderSymbol, image == nil || contentMode == .fill {
                Rectangle()
                    .fill(Theme.placeholder)
                    .overlay {
                        Image(systemName: placeholderSymbol)
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
            }
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            if let hit = ImagePipeline.shared.cachedImage(for: url) {
                image = hit
                return
            }
            let loaded = await ImagePipeline.shared.image(for: url)
            guard !Task.isCancelled else { return }
            // Fades in once loaded (≈200 ms); cached images appear at once.
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}

/// Fixed aspect-ratio artwork clipped to a rounded rectangle.
struct ArtworkView: View {
    let url: URL?
    var aspectRatio: CGFloat
    var cornerRadius: CGFloat = Theme.cardRadius
    var placeholderSymbol: String = "film"

    var body: some View {
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                RemoteImage(url: url, contentMode: .fill, placeholderSymbol: placeholderSymbol)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
