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
///
/// Bildene dekodes ferdig i bakgrunnen (`preparingForDisplay`), så hovedtråden slipper å pakke ut JPEG mens fokus
/// flyttes langs en rad på Apple TV. Minnegrensen regnes i dekodede byte, og samme adresse lastes bare én gang om
/// flere kort (eller en forhåndslasting) ber om den samtidig. `prefetch` varmer kort like utenfor skjermen.
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private let memory = NSCache<NSString, PlatformImage>()
    private let directory: URL
    private let session: URLSession
    private let lock = NSLock()
    /// Lastinger som pågår, per nøkkel (beskyttet av `lock`).
    private var inflight: [String: Task<LoadedImage, Never>] = [:]

    /// Resultatet av en lasting (UIImage/NSImage er ikke merket Sendable på alle SDK-er vi bygger med).
    private final class LoadedImage: @unchecked Sendable {
        let image: PlatformImage?
        init(_ image: PlatformImage?) { self.image = image }
    }

    init() {
        let directory = AppPaths.cachesDirectory.appendingPathComponent("Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.httpMaximumConnectionsPerHost = 6
        // Demoens bilder tegnes i appen (Shared/Demo/DemoArtwork.swift).
        DemoURLProtocol.install(in: config)
        session = URLSession(configuration: config)
        // Dekodede byte: en 1920 bred bakgrunn er ca. 8 MB, en plakat i 500 bredde ca. 1,5 MB.
        #if os(tvOS)
        memory.totalCostLimit = 220 * 1024 * 1024
        #elseif os(macOS)
        memory.totalCostLimit = 300 * 1024 * 1024
        #else
        memory.totalCostLimit = 180 * 1024 * 1024
        #endif
        memory.countLimit = 600
    }

    func cachedImage(for url: URL) -> PlatformImage? {
        memory.object(forKey: Self.key(for: url) as NSString)
    }

    func image(for url: URL) async -> PlatformImage? {
        let key = Self.key(for: url)
        if let hit = memory.object(forKey: key as NSString) { return hit }
        return await load(url, key: key, priority: .userInitiated).value.image
    }

    /// Varmer bildene (disk + dekodet i minnet) med lav prioritet, så kortene viser dem i første bilde når de kommer
    /// inn på skjermen. Adresser som alt er i minnet eller lastes, hoppes over.
    func prefetch(_ urls: [URL]) {
        for url in urls {
            let key = Self.key(for: url)
            guard memory.object(forKey: key as NSString) == nil else { continue }
            _ = load(url, key: key, priority: .utility)
        }
    }

    /// Felles lasting per nøkkel. Oppgaven fjerner seg selv fra `inflight` når den er ferdig; den legges inn mens
    /// låsen holdes, så fjerningen kan aldri komme før innleggingen.
    private func load(_ url: URL, key: String, priority: TaskPriority) -> Task<LoadedImage, Never> {
        lock.withLock {
            if let running = inflight[key] { return running }
            let task = Task.detached(priority: priority) { [self] () -> LoadedImage in
                let image = await self.fetch(url, key: key)
                self.lock.withLock { self.inflight[key] = nil }
                return LoadedImage(image)
            }
            inflight[key] = task
            return task
        }
    }

    private func fetch(_ url: URL, key: String) async -> PlatformImage? {
        if url.isFileURL {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return store(data, key: key)
        }
        let file = directory.appendingPathComponent(Self.hash(key))
        if let data = try? Data(contentsOf: file), let image = store(data, key: key) {
            return image
        }
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            guard let image = store(data, key: key) else { return nil }
            try? data.write(to: file, options: .atomic)
            return image
        } catch {
            return nil
        }
    }

    /// Dekoder (ferdig til visning) og legger i minnet med dekodet størrelse som kostnad.
    private func store(_ data: Data, key: String) -> PlatformImage? {
        guard let decoded = Self.decode(data) else { return nil }
        memory.setObject(decoded.image, forKey: key as NSString, cost: decoded.cost)
        return decoded.image
    }

    private static func decode(_ data: Data) -> (image: PlatformImage, cost: Int)? {
        #if os(macOS)
        guard let image = NSImage(data: data) else { return nil }
        let pixels = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? 0
        return (image, max(pixels * 4, data.count))
        #else
        guard let image = UIImage(data: data) else { return nil }
        let prepared = image.preparingForDisplay() ?? image
        let cost = prepared.cgImage.map { $0.bytesPerRow * $0.height }
            ?? Int(prepared.size.width * prepared.scale * prepared.size.height * prepared.scale * 4)
        return (prepared, max(cost, data.count))
        #endif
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
        // Serverens egne bilder: samme nøkkel på alle adressene (lokal forbindelse bytter mellom LAN og internett).
        if components.path.hasPrefix("/api/images/"), components.host != DemoMode.baseURL.host() {
            components.scheme = nil
            components.host = nil
            components.port = nil
        }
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

/// Async image view backed by `ImagePipeline`. Shows a neutral placeholder (with a soft shimmer) while loading.
/// A loaded image fades in and settles from 103 % (Motion.swift); when the url changes the old picture stays until the
/// new one is ready and the two cross-fade (heroes, backdrops). Cached images appear at once.
struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var placeholderSymbol: String? = "photo"
    /// Length of the fade / cross-fade (seconds). Large backdrops use a slower one.
    var fadeDuration: Double = Motion.imageReveal

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: PlatformImage?
    /// The url the shown image belongs to – its identity, so a new picture cross-fades with the old one.
    @State private var shownURL: URL?

    init(url: URL?, contentMode: ContentMode = .fill, placeholderSymbol: String? = "photo", fadeDuration: Double = Motion.imageReveal) {
        self.url = url
        self.contentMode = contentMode
        self.placeholderSymbol = placeholderSymbol
        self.fadeDuration = fadeDuration
        let cached = url.flatMap { ImagePipeline.shared.cachedImage(for: $0) }
        _image = State(initialValue: cached)
        _shownURL = State(initialValue: cached == nil ? nil : url)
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
                    .skjoldShimmer(image == nil && url != nil)
            }
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .id(shownURL)
                    .transition(reveal)
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                shownURL = nil
                return
            }
            if shownURL == url, image != nil { return }
            if let hit = ImagePipeline.shared.cachedImage(for: url) {
                if image == nil {
                    image = hit
                    shownURL = url
                } else {
                    withAnimation(.easeInOut(duration: fadeDuration)) { show(hit, for: url) }
                }
                return
            }
            let loaded = await ImagePipeline.shared.image(for: url)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: fadeDuration)) { show(loaded, for: url) }
        }
    }

    private func show(_ loaded: PlatformImage?, for url: URL) {
        image = loaded
        shownURL = loaded == nil ? nil : url
    }

    /// Fades in and settles from 103 %; the old picture just fades out. Reduce Motion: fade only.
    private var reveal: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .scale(scale: Motion.imageSettleScale)), removal: .opacity)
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
