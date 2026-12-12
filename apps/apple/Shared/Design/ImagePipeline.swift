import SwiftUI
import CryptoKit
#if os(macOS)
import AppKit
import ImageIO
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
/// Bildene dekodes ferdig i bakgrunnen (`preparingForDisplay`, på Mac med ImageIO), så hovedtråden slipper å pakke ut
/// JPEG mens fokus flyttes langs en rad på Apple TV eller mens en Mac-side rulles. Minnegrensen regnes i dekodede byte,
/// og samme adresse lastes bare én gang om flere kort (eller en forhåndslasting) ber om den samtidig. `prefetch` varmer
/// kort like utenfor skjermen. Når det siste kortet som venter på et bilde forsvinner (rullet forbi), avbrytes
/// nedlastingen; forhåndslastinger avbrytes aldri. Diskbufferen holdes under `diskLimit` (de eldste filene går først).
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    /// Øvre grense for bildene på disk. Ryddes ned til 80 % når grensen er nådd.
    private static let diskLimit: Int64 = 500 * 1024 * 1024
    /// Rydd disken etter så mange nye filer (i tillegg til én gang ved oppstart).
    private static let pruneEvery = 300

    private let memory = NSCache<NSString, PlatformImage>()
    private let directory: URL
    private let session: URLSession
    private let lock = NSLock()
    /// Lastinger som pågår, per nøkkel (beskyttet av `lock`).
    private var inflight: [String: Inflight] = [:]
    /// Løpenummer for lastingene, så en avsluttet lasting bare fjerner sin egen oppføring (beskyttet av `lock`).
    private var nextID = 0
    /// Nye filer på disk siden sist rydding (beskyttet av `lock`).
    private var writesSincePrune = 0
    /// Ryddingen av disken går her, aldri to samtidig.
    private let pruneQueue = DispatchQueue(label: "no.kristo.skjold.media.bilder.rydd", qos: .utility)

    /// Resultatet av en lasting (UIImage/NSImage er ikke merket Sendable på alle SDK-er vi bygger med).
    private final class LoadedImage: @unchecked Sendable {
        let image: PlatformImage?
        init(_ image: PlatformImage?) { self.image = image }
    }

    /// En lasting som pågår. `waiters` er antall visninger som venter på den nå; `pinned` betyr at den skal
    /// fullføres uansett (forhåndslasting). Endres bare under `lock`.
    private final class Inflight: @unchecked Sendable {
        let id: Int
        let task: Task<LoadedImage, Never>
        var waiters = 0
        var pinned = false
        init(id: Int, task: Task<LoadedImage, Never>) {
            self.id = id
            self.task = task
        }
    }

    /// Én ventende visning. Slippes nøyaktig én gang (enten ved avbrudd eller når bildet er klart).
    private final class Ticket: @unchecked Sendable {
        var released = false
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
        // Rydd disken litt etter oppstart, når de første sidene har fått lastet.
        let directoryToPrune = directory
        pruneQueue.asyncAfter(deadline: .now() + 10) { Self.pruneDisk(directoryToPrune) }
    }

    func cachedImage(for url: URL) -> PlatformImage? {
        memory.object(forKey: Self.key(for: url) as NSString)
    }

    /// Henter bildet (minne → disk → nett). Avbrytes kallet (kortet forsvinner), slippes ventingen; var dette den
    /// siste som ventet, og ingen forhåndslasting trenger bildet, avbrytes nedlastingen også.
    func image(for url: URL) async -> PlatformImage? {
        let key = Self.key(for: url)
        if let hit = memory.object(forKey: key as NSString) { return hit }
        let ticket = Ticket()
        let entry = join(url, key: key, priority: .userInitiated, pin: false)
        let loaded = await withTaskCancellationHandler {
            await entry.task.value
        } onCancel: {
            self.release(entry, key: key, ticket: ticket)
        }
        release(entry, key: key, ticket: ticket)
        return loaded.image
    }

    /// Varmer bildene (disk + dekodet i minnet) med lav prioritet, så kortene viser dem i første bilde når de kommer
    /// inn på skjermen. Adresser som alt er i minnet eller lastes, hoppes over.
    func prefetch(_ urls: [URL]) {
        for url in urls {
            let key = Self.key(for: url)
            guard memory.object(forKey: key as NSString) == nil else { continue }
            _ = join(url, key: key, priority: .utility, pin: true)
        }
    }

    /// Felles lasting per nøkkel. Oppgaven fjerner seg selv fra `inflight` når den er ferdig (bare sin egen
    /// oppføring, sjekket med løpenummeret); den legges inn mens låsen holdes, så fjerningen kan aldri komme før
    /// innleggingen. `pin` (forhåndslasting) gjør at lastingen aldri avbrytes; ellers telles en ny venter.
    private func join(_ url: URL, key: String, priority: TaskPriority, pin: Bool) -> Inflight {
        lock.withLock {
            let entry: Inflight
            if let running = inflight[key] {
                entry = running
            } else {
                nextID += 1
                let id = nextID
                let task = Task.detached(priority: priority) { [self] () -> LoadedImage in
                    let image = await self.fetch(url, key: key)
                    self.lock.withLock {
                        if self.inflight[key]?.id == id { self.inflight[key] = nil }
                    }
                    return LoadedImage(image)
                }
                entry = Inflight(id: id, task: task)
                inflight[key] = entry
            }
            if pin { entry.pinned = true } else { entry.waiters += 1 }
            return entry
        }
    }

    /// Slipper én venter (bare første gang for samme billett). Uten flere ventende og uten forhåndslasting avbrytes
    /// nedlastingen og oppføringen fjernes med en gang, så et kort som kommer tilbake starter en ny lasting.
    /// En avbrutt lasting legger ingenting i bufferne (den gir bare nil).
    private func release(_ entry: Inflight, key: String, ticket: Ticket) {
        let cancel: Bool = lock.withLock {
            guard !ticket.released else { return false }
            ticket.released = true
            entry.waiters -= 1
            guard entry.waiters <= 0, !entry.pinned, inflight[key] === entry else { return false }
            inflight[key] = nil
            return true
        }
        if cancel { entry.task.cancel() }
    }

    private func fetch(_ url: URL, key: String) async -> PlatformImage? {
        if url.isFileURL {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return store(data, key: key)
        }
        let file = directory.appendingPathComponent(Self.hash(key))
        if let data = try? Data(contentsOf: file), let image = store(data, key: key) {
            // Brukt nå: flytt filen bakerst i ryddekøen (ryddingen tar de eldste endringsdatoene først).
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return image
        }
        guard !Task.isCancelled else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            guard let image = store(data, key: key) else { return nil }
            writeToDisk(data, file: file)
            return image
        } catch {
            return nil
        }
    }

    /// Skriver bytene til disk og rydder av og til.
    private func writeToDisk(_ data: Data, file: URL) {
        try? data.write(to: file, options: .atomic)
        let prune: Bool = lock.withLock {
            writesSincePrune += 1
            guard writesSincePrune >= Self.pruneEvery else { return false }
            writesSincePrune = 0
            return true
        }
        if prune {
            let folder = self.directory
            pruneQueue.async { Self.pruneDisk(folder) }
        }
    }

    /// Sletter de eldste filene (etter endringsdato) til bufferen er under 80 % av `diskLimit`. Kjører på `pruneQueue`.
    private static func pruneDisk(_ directory: URL) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        var entries = files.compactMap { url -> (url: URL, size: Int64, date: Date)? in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > diskLimit else { return }
        entries.sort { $0.date < $1.date }
        let target = diskLimit / 10 * 8
        for entry in entries {
            if total <= target { break }
            if (try? FileManager.default.removeItem(at: entry.url)) != nil { total -= entry.size }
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
        // `NSImage(data:)` pakker ut bildet først når det tegnes – på hovedtråden. ImageIO dekoder her i bakgrunnen
        // (ShouldCacheImmediately) og retter opp EXIF-rotasjon (WithTransform), som NSImage gjorde.
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        // Størrelse i punkter = piksler, som `NSImage(data:)` ga for bildene fra serveren (72 dpi).
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        return (image, max(cg.bytesPerRow * cg.height, data.count))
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
        writeToDisk(data, file: file)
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
    /// Små 16:9-bilder i episoderader (rundt 120–200 pt brede).
    static let smallThumb = 500
    static let logo = 800
    static let profile = 400
    #else
    static let poster = 400
    static let backdrop = 1280
    static let thumb = 640
    /// Små 16:9-bilder i episoderader (rundt 120–200 pt brede): 400 piksler holder for @2x/@3x og laster raskere.
    static let smallThumb = 400
    static let logo = 600
    static let profile = 300
    #endif
}

/// Felles for plakatrutenettene (biblioteket, «Se alle», «Bla gjennom»): når et kort kommer til syne.
enum GridPaging {
    /// Neste side hentes når et av de siste `margin` kortene vises, ikke først ved det aller siste, så rullingen
    /// sjelden stopper opp. Lastefunksjonene har egne vakter (`isLoading`/`loadingMore`), så flere kort som vises
    /// samtidig gir bare én lasting.
    static func isNearEnd(_ item: ItemSummary, in items: [ItemSummary], margin: Int = 20) -> Bool {
        items.suffix(margin).contains { $0.id == item.id }
    }

    /// Varmer plakatene til de neste `ahead` kortene etter `item` (samme bredde som kortene ber om), så de står klare
    /// når de rulles inn.
    static func prefetchPosters(after item: ItemSummary, in items: [ItemSummary], api: APIClient, ahead: Int = 12) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let start = index + 1
        let end = min(items.count, start + ahead)
        guard start < end else { return }
        let urls = items[start..<end].compactMap { api.imageURL($0.posterUrl, width: ImageWidth.poster) }
        ImagePipeline.shared.prefetch(urls)
    }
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
