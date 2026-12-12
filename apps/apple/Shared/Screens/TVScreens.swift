#if os(tvOS)
import SwiftUI

// Apple TV (eget TV-design i Skjold-merkevaren): sidemeny til venstre (TVNavigation.swift), hjem og
// bibliotek med helskjerms bakgrunn som følger kortet i fokus (TVHome.swift), seriesider med episoderad og runde
// handlingsknapper (TVDetail.swift), søk med systemets tastatur og tale (TVSearchView.swift). Her ligger de felles byggeklossene.

enum TVChrome {
    /// Space above the first element under the top safe area (there is no top bar any more).
    static let barHeight: CGFloat = 20
    /// Leading inset for content so it starts right of the collapsed side menu.
    static let rail: CGFloat = 156
    static let gutter: CGFloat = 80
    static let thumbWidth: CGFloat = 400
    static let posterWidth: CGFloat = 220
    /// Body text on the TV is at least this size (read from the sofa).
    static let body: CGFloat = 29
}

extension View {
    /// Horizontal content inset on the TV: room for the collapsed side menu on the left, the gutter on the right.
    func tvGutter() -> some View {
        padding(.leading, TVChrome.rail).padding(.trailing, TVChrome.gutter)
    }
}

enum TVFormat {
    /// «S02E03»
    static func code(_ item: ItemSummary) -> String? {
        guard let season = item.seasonNumber, let episode = item.episodeNumber else { return nil }
        return String(format: "S%02dE%02d", season, episode)
    }

    /// «S1 · E3» (the TV's own episode code: spaced, without zero padding).
    static func dotCode(_ item: ItemSummary) -> String? {
        let parts = [item.seasonNumber.map { "S\($0)" }, item.episodeNumber.map { "E\($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// «S02E03 · Tittel»
    static func episodeLine(_ item: ItemSummary) -> String {
        [code(item), item.episodeName].compactMap { $0 }.joined(separator: " · ")
    }

    static func resolution(_ video: VideoInfo) -> String {
        if video.height >= 2000 || video.width >= 3800 { return "2160p" }
        if video.height > 0 { return "\(video.height)p" }
        return "Video"
    }

    static func codec(_ codec: String) -> String {
        switch codec.lowercased() {
        case "truehd": "TrueHD"
        case "eac3": "E-AC-3"
        case "ac3": "AC-3"
        case "dts", "dca": "DTS"
        case "aac": "AAC"
        case "flac": "FLAC"
        case "opus": "Opus"
        case "mp3": "MP3"
        default: codec.uppercased()
        }
    }

    /// «Engelsk · TrueHD 5.1»
    static func audio(_ track: AudioTrack) -> String {
        var codecText = codec(track.codec)
        if (track.title ?? "").lowercased().contains("atmos") { codecText += " Atmos" }
        return "\(Lang.name(track.language)) · \(codecText) \(Format.channels(track.channels))"
    }

    /// «2160p · HDR10»
    static func version(_ source: MediaSource) -> String {
        guard let video = source.video else { return source.container.uppercased() }
        return [resolution(video), video.hdr.badge].compactMap { $0 }.joined(separator: " · ")
    }

    /// Quality pills for the hero: «4K», «HDR», «TRUEHD 5.1».
    static func qualityPills(item: ItemSummary, detail: ItemDetail?) -> [String] {
        if !item.badges.isEmpty { return Array(item.badges.prefix(4)) }
        guard let source = detail?.mediaSources.first else { return [] }
        var pills: [String] = []
        if let video = source.video {
            if video.width >= 3200 || video.height >= 2000 { pills.append("4K") } else if video.height >= 1000 { pills.append("HD") }
            if video.hdr != .sdr { pills.append(video.hdr == .dolbyVision ? "Dolby Vision" : "HDR") }
        }
        if let best = source.audioTracks.max(by: { $0.channels < $1.channels }) {
            pills.append("\(codec(best.codec)) \(Format.channels(best.channels))")
        }
        return pills
    }

    static func dedupe(_ items: [ItemSummary]) -> [ItemSummary] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}

// MARK: - Button styles

/// Tab / season pill: light pill when selected, lifts when focused.
struct TVPillButtonStyle: ButtonStyle {
    var isSelected: Bool
    var fontSize: CGFloat = 27

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isSelected: isSelected, fontSize: fontSize)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool
        let fontSize: CGFloat
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.sora(fontSize, .semibold))
                .lineLimit(1)
                .foregroundStyle(isSelected || isFocused ? Color.black : Color.white.opacity(0.82))
                .padding(.horizontal, fontSize * 1.1)
                .frame(height: fontSize * 2.3)
                .background {
                    Capsule().fill(Color.white.opacity(isSelected ? 1 : (isFocused ? 0.82 : 0)))
                }
                .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.07 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 14, y: 8)
                .animation(.spring(duration: 0.25), value: isFocused)
                .animation(.spring(duration: 0.25), value: isSelected)
                .contentShape(Capsule())
        }
    }
}

/// Round Liquid Glass button; white with a black symbol when focused.
struct TVCircleButtonStyle: ButtonStyle {
    var size: CGFloat = 76

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, size: size)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let size: CGFloat
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .frame(width: size, height: size)
                .skjoldGlass(.clear, in: Circle(), tint: isFocused ? Color.white : Color.white.opacity(0.08), interactive: true)
                .scaleEffect(configuration.isPressed ? 0.94 : (isFocused ? 1.12 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 16, y: 8)
                .animation(.spring(duration: 0.25), value: isFocused)
                .contentShape(Circle())
        }
    }
}

/// Avatar in the top bar: light ring and lift when focused.
struct TVAvatarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .overlay(Circle().stroke(Color.white.opacity(isFocused ? 0.95 : 0.15), lineWidth: isFocused ? 4 : 1).padding(-5))
                .scaleEffect(configuration.isPressed ? 0.94 : (isFocused ? 1.12 : 1))
                .animation(.spring(duration: 0.25), value: isFocused)
                .contentShape(Circle())
        }
    }
}

/// The white «▶ Spill av» capsule.
struct TVPlayCapsuleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(.black)
                .padding(.horizontal, 46)
                .frame(height: 78)
                .background(Capsule().fill(Color.white.opacity(isFocused ? 1 : 0.88)))
                .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.07 : 1))
                .shadow(color: .white.opacity(isFocused ? 0.25 : 0), radius: 22)
                .shadow(color: .black.opacity(isFocused ? 0.4 : 0), radius: 18, y: 10)
                .animation(.spring(duration: 0.25), value: isFocused)
                .contentShape(Capsule())
        }
    }
}

/// Plain text that gets a soft glass capsule when focused (track line «VERSJON / LYD / UNDERTEKSTER»).
struct TVTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background {
                    if isFocused {
                        Capsule().fill(Color.white.opacity(0.18))
                    }
                }
                .overlay { Capsule().stroke(Color.white.opacity(isFocused ? 0.6 : 0), lineWidth: 1.5) }
                .scaleEffect(isFocused ? 1.05 : 1)
                .animation(.spring(duration: 0.22), value: isFocused)
                .contentShape(Capsule())
        }
    }
}

// MARK: - Navigation stack

/// NavigationStack for one tab whose path the main view can see (the top bar hides while something is pushed).
struct TVTabStack<Content: View>: View {
    @Binding var path: NavigationPath
    let content: Content

    init(path: Binding<NavigationPath>, @ViewBuilder content: () -> Content) {
        self._path = path
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationDestination(for: Route.self) { route in
                    RouteDestination(route: route)
                }
        }
        .environment(\.navigate, NavigateAction { route in path.append(route) })
    }
}


// MARK: - Shared pieces

/// Full-bleed artwork with a dark gradient from the left and the bottom; cross-fades when the url changes.
/// `dim` (0…1) darkens the whole picture, e.g. when the rows have scrolled up over the hero. The bottom edge has a faint
/// warm Skjold-gold glow so the TV screens read as Skjold, not as a generic poster wall.
struct TVBackdrop: View {
    let url: URL?
    var strongLeft = false
    var dim: Double = 0

    var body: some View {
        ZStack {
            Brand.background
            if let url {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // RemoteImage keeps the old picture until the new one has loaded, then cross-fades (no dark dip).
                    .overlay { RemoteImage(url: url, placeholderSymbol: nil, fadeDuration: 0.6) }
                    .clipped()
                    .transition(.opacity)
            }
            LinearGradient(stops: [
                .init(color: .black.opacity(strongLeft ? 0.95 : 0.9), location: 0),
                .init(color: .black.opacity(strongLeft ? 0.7 : 0.5), location: 0.42),
                .init(color: .black.opacity(0), location: 0.82),
            ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [
                .init(color: .clear, location: 0.3),
                .init(color: Brand.background.opacity(0.82), location: 0.78),
                .init(color: Brand.background, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Brand.gold.opacity(0.16), Brand.gold.opacity(0)], center: .bottomLeading,
                           startRadius: 0, endRadius: 900)
            Color.black.opacity(dim)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: url)
        .animation(.easeInOut(duration: 0.4), value: dim)
        .accessibilityHidden(true)
    }
}

/// Title logo, falling back to big Sora text.
struct TVTitleArt: View {
    @Environment(AppModel.self) private var model
    let logo: String?
    let title: String
    var maxWidth: CGFloat = 680
    var maxHeight: CGFloat = 170

    var body: some View {
        if let url = model.api.imageURL(logo, width: ImageWidth.logo) {
            RemoteImage(url: url, contentMode: .fit, placeholderSymbol: nil)
                .frame(maxWidth: maxWidth, minHeight: maxHeight * 0.6, maxHeight: maxHeight, alignment: .bottomLeading)
                .accessibilityLabel(title)
        } else {
            Text(title)
                .font(.sora(maxHeight * 0.46, .semibold))
                .tracking(-1)
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: maxWidth * 1.3, alignment: .leading)
                .shadow(color: .black.opacity(0.4), radius: 12)
        }
    }
}

/// Age rating in an outlined box («15», «TV-MA»).
struct TVAgeBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .bold))
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.7), lineWidth: 2))
            .accessibilityLabel("Aldersgrense \(text)")
    }
}

/// «★ 8,1» – same rating mark as the other clients (movies, shows, seasons and episodes).
struct TVRatingChip: View {
    let rating: Double

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "star.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Brand.goldLight)
            Text(Format.rating(rating) ?? "")
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vurdering \(Format.rating(rating) ?? "") av 10")
    }
}

/// Rating box · year · genres · runtime · ★ · «1 t 9 min igjen»
struct TVMetaLine: View {
    let item: ItemSummary
    var genres: [String]? = nil

    var body: some View {
        HStack(spacing: 18) {
            if let age = item.officialRating, !age.isEmpty { TVAgeBadge(text: age) }
            if let year = item.year { Text(String(year)) }
            let genreList = (genres ?? item.genres).prefix(3)
            if !genreList.isEmpty { Text(genreList.joined(separator: ", ")) }
            if item.type == .show || item.type == .season {
                if let count = item.childCount, count > 0 {
                    Text(item.type == .show ? (count == 1 ? "1 sesong" : "\(count) sesonger") : "\(count) episoder")
                }
            } else if let runtime = Format.runtime(item.runtime) {
                Text(runtime)
            }
            if let rating = item.rating, rating > 0 { TVRatingChip(rating: rating) }
            if item.userData.isResumable, let left = Format.remaining(position: item.userData.position, runtime: item.runtime) {
                Text(left).foregroundStyle(Brand.goldLight)
            }
        }
        .font(.system(size: 26, weight: .semibold))
        .foregroundStyle(.white.opacity(0.86))
        .lineLimit(1)
    }
}

struct TVQualityPills: View {
    let pills: [String]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(pills, id: \.self) { pill in
                Text(pill.uppercased())
                    .font(.plexMono(18, medium: true))
                    .tracking(0.8)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .skjoldGlass(.clear, in: Capsule(), tint: Color.white.opacity(0.06))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pills.joined(separator: ", "))
    }
}

// MARK: - Cards

extension View {
    /// `prefersDefaultFocus` when a focus scope namespace is available.
    @ViewBuilder
    func tvDefaultFocus(_ prefers: Bool, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            self.prefersDefaultFocus(prefers, in: namespace)
        } else {
            self
        }
    }
}

/// 16:9 card (continue watching, episodes). Lifts with the system `.card` style.
struct TVThumbCard: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    let focusKey: String
    var focus: FocusState<String?>.Binding
    var width: CGFloat = TVChrome.thumbWidth
    var playsOnTap = true
    var title: String?
    var subtitle: String?
    var prefersDefault = false
    var focusNamespace: Namespace.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if playsOnTap {
                Button { model.play(item.id) } label: { art }
                    .buttonStyle(.card)
                    .focused(focus, equals: focusKey)
                    .tvDefaultFocus(prefersDefault, in: focusNamespace)
                    .itemContextMenu(item)
            } else {
                NavigationLink(value: Route.item(item.id)) { art }
                    .buttonStyle(.card)
                    .focused(focus, equals: focusKey)
                    .tvDefaultFocus(prefersDefault, in: focusNamespace)
                    .itemContextMenu(item)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title ?? item.cardTitle)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let line = subtitle ?? defaultSubtitle {
                    Text(line)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                if subtitle == nil, item.type == .episode, let facts = item.episodeFacts {
                    Text(facts)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var art: some View {
        ArtworkView(url: model.api.imageURL(item.landscapeImagePath, width: ImageWidth.thumb), aspectRatio: 16.0 / 9.0,
                    cornerRadius: 14, placeholderSymbol: "play.rectangle")
            .overlay(alignment: .bottom) {
                if item.userData.isResumable {
                    ProgressBar(value: item.userData.progress, height: 6).padding(.horizontal, 16).padding(.bottom, 14)
                }
            }
            .overlay(alignment: .topTrailing) {
                PlayedBadge(item: item).padding(10)
            }
    }

    private var defaultSubtitle: String? {
        if item.type == .episode { return TVFormat.episodeLine(item) }
        if item.userData.isResumable { return Format.remaining(position: item.userData.position, runtime: item.runtime) }
        return item.year.map(String.init)
    }
}

/// 2:3 poster card that opens the detail page (or plays, for «Fortsett å se»). Lifts with the system `.card` style.
struct TVPosterCard: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    let focusKey: String
    var focus: FocusState<String?>.Binding
    var width: CGFloat = TVChrome.posterWidth
    var playsOnTap = false
    var prefersDefault = false
    var focusNamespace: Namespace.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Group {
                if playsOnTap && (item.type == .movie || item.type == .episode) {
                    Button { model.play(item.id) } label: { art }
                } else {
                    NavigationLink(value: Route.item(item.id)) { art }
                }
            }
            .buttonStyle(.card)
            .focused(focus, equals: focusKey)
            .tvDefaultFocus(prefersDefault, in: focusNamespace)
            .itemContextMenu(item)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.cardTitle)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let line = caption {
                    Text(line)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }

    private var art: some View {
        ArtworkView(url: model.api.imageURL(item.posterUrl ?? item.thumbUrl, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0,
                    cornerRadius: 16, placeholderSymbol: item.type == .movie ? "film" : "tv")
            .overlay(alignment: .topTrailing) { PlayedBadge(item: item).padding(8) }
            .overlay(alignment: .bottom) {
                if item.userData.isResumable {
                    ProgressBar(value: item.userData.progress, height: 6).padding(12)
                }
            }
    }

    private var caption: String? {
        if item.type == .episode {
            return [Format.episodeCode(season: item.seasonNumber, episode: item.episodeNumber),
                    item.userData.isResumable ? Format.remaining(position: item.userData.position, runtime: item.runtime) : nil]
                .compactMap { $0 }.joined(separator: " · ")
        }
        if item.userData.isResumable { return Format.remaining(position: item.userData.position, runtime: item.runtime) }
        return item.posterCaption
    }
}

struct TVRowModel: Identifiable {
    enum Style { case thumb, poster }

    let id: String
    let title: String
    var symbol: String?
    var style: Style = .poster
    var playsOnTap = false
    let items: [ItemSummary]

    func key(_ item: ItemSummary) -> String { id + "|" + item.id }

    /// Bildet kortet viser (samme adresse og bredde som `TVThumbCard` / `TVPosterCard`).
    @MainActor
    func artworkURL(for item: ItemSummary, api: APIClient) -> URL? {
        switch style {
        case .thumb: api.imageURL(item.landscapeImagePath, width: ImageWidth.thumb)
        case .poster: api.imageURL(item.posterUrl ?? item.thumbUrl, width: ImageWidth.poster)
        }
    }
}

/// Forhåndslasting for radene på Apple TV: kortene rett utenfor skjermen og bakgrunnene til naboene til kortet i fokus
/// varmes, så bildet er der i første bilde når fokus flyttes (Apple TV flytter fokus raskere enn nettet svarer).
@MainActor
enum TVArtworkLookahead {
    /// Litt mer enn én skjermbredde med plakater.
    static let cardsAhead = 8
    /// Bakgrunner på hver side av kortet i fokus (store bilder – få av dem).
    static let backdropsAround = 2

    /// Etter lasting: de første kortene i de øverste radene og bakgrunnene til de første kortene i første rad.
    static func warm(rows: [TVRowModel], api: APIClient) {
        var urls: [URL] = []
        for row in rows.prefix(3) {
            urls += row.items.prefix(cardsAhead).compactMap { row.artworkURL(for: $0, api: api) }
        }
        if let first = rows.first {
            urls += first.items.prefix(backdropsAround + 1).compactMap { backdropURL($0, api: api) }
        }
        ImagePipeline.shared.prefetch(urls)
    }

    /// Fokus flyttet til `index` i `row`: kortene videre bortover og bakgrunnene til naboene.
    static func warm(around index: Int, in row: TVRowModel, api: APIClient) {
        let items = row.items
        guard items.indices.contains(index) else { return }
        let ahead = items[(index + 1)..<min(items.count, index + 1 + cardsAhead)]
        var urls = ahead.compactMap { row.artworkURL(for: $0, api: api) }
        let lower = max(0, index - backdropsAround), upper = min(items.count - 1, index + backdropsAround)
        urls += items[lower...upper].compactMap { backdropURL($0, api: api) }
        ImagePipeline.shared.prefetch(urls)
    }

    static func backdropURL(_ item: ItemSummary, api: APIClient) -> URL? {
        api.imageURL(item.backdropUrl ?? item.thumbUrl, width: ImageWidth.backdrop)
    }
}

/// Title + horizontal row of cards; reports focus through `focus` (keys «row|item»).
struct TVShelfRow: View {
    let row: TVRowModel
    var focus: FocusState<String?>.Binding
    var prefersDefault = false
    let namespace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if let symbol = row.symbol {
                    Image(systemName: symbol).foregroundStyle(Brand.goldLight)
                }
                Text(row.title)
            }
            .font(.sora(31, .semibold, relativeTo: .title2))
            .foregroundStyle(.white)
            .tvGutter()
            .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 36) {
                    ForEach(Array(row.items.enumerated()), id: \.element.id) { index, item in
                        card(item, prefersDefault: prefersDefault && index == 0)
                    }
                }
                .tvGutter()
                .padding(.vertical, 26)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }

    @ViewBuilder
    private func card(_ item: ItemSummary, prefersDefault: Bool) -> some View {
        switch row.style {
        case .thumb:
            TVThumbCard(item: item, focusKey: row.key(item), focus: focus, playsOnTap: row.playsOnTap,
                        prefersDefault: prefersDefault, focusNamespace: namespace)
        case .poster:
            TVPosterCard(item: item, focusKey: row.key(item), focus: focus, playsOnTap: row.playsOnTap,
                         prefersDefault: prefersDefault, focusNamespace: namespace)
        }
    }
}

struct TVMissingEpisodesSection: View {
    @Environment(AppModel.self) private var model
    let tvdbId: Int
    let seasonNumber: Int?
    @State private var store = MissingEpisodesModel()

    var body: some View {
        let missing = store.missing(season: seasonNumber)
        Group {
            if !missing.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 26) {
                        Text("Manglende episoder")
                            .font(.sora(31, .semibold))
                            .foregroundStyle(.white)
                        if missing.count > 1 {
                            Button {
                                Task { await store.request(missing, tvdbId: tvdbId, api: model.api) }
                            } label: {
                                Label("\(model.requestVerb) alle", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(TVPillButtonStyle(isSelected: false, fontSize: 21))
                        }
                    }
                    .tvGutter()
                    .focusSection()
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 36) {
                            ForEach(missing) { episode in
                                Button {
                                    Task { await store.request([episode], tvdbId: tvdbId, api: model.api) }
                                } label: {
                                    tile(episode)
                                }
                                .buttonStyle(.card)
                                .disabled(store.isRequested(episode) || store.isBusy(episode))
                            }
                        }
                        .tvGutter()
                        .padding(.vertical, 26)
                    }
                    .scrollClipDisabled()
                    if let message = store.message {
                        Text(message)
                            .font(.system(size: 21))
                            .foregroundStyle(.white.opacity(0.6))
                            .tvGutter()
                    }
                }
                .focusSection()
            }
        }
        .task(id: tvdbId) { await store.load(tvdbId: tvdbId, api: model.api) }
    }

    private func tile(_ episode: ArrEpisode) -> some View {
        let requested = store.isRequested(episode)
        return VStack(alignment: .leading, spacing: 10) {
            Text(episode.code)
                .font(.plexMono(22, medium: true))
                .foregroundStyle(Brand.goldLight)
            Text(episode.title.isEmpty ? "Episode \(episode.episodeNumber)" : episode.title)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
            if let date = episode.airDate {
                Text("Sendt \(ArrDate.shortDay(date))")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                if store.isBusy(episode) {
                    ProgressView()
                } else {
                    Image(systemName: requested ? "checkmark.circle.fill" : "arrow.down.circle")
                }
                Text(requested ? "Bestilt" : model.requestVerb)
            }
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(requested ? Theme.played : .white)
        }
        .padding(24)
        .frame(width: TVChrome.thumbWidth, height: TVChrome.thumbWidth * 9 / 16, alignment: .topLeading)
        .background(LinearGradient(colors: [Color.white.opacity(0.13), Color.white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

// MARK: - For deg

struct TVDiscoverView: View {
    @Environment(AppModel.self) private var model
    @State private var rows: [TVRowModel] = []
    @State private var loaded = false
    @FocusState private var focusedKey: String?
    @Namespace private var focusNamespace

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 40) {
                ForEach(rows) { row in
                    TVShelfRow(row: row, focus: $focusedKey, prefersDefault: row.id == rows.first?.id, namespace: focusNamespace)
                }
                if loaded && rows.isEmpty {
                    ContentUnavailableView("Ingen anbefalinger ennå", systemImage: "sparkles",
                                           description: Text("Se noe, så lærer Skjold hva du liker."))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                } else if !loaded {
                    LoadingView().frame(height: 400)
                }
            }
            .padding(.top, TVChrome.barHeight + 20)
            .padding(.bottom, 80)
        }
        .focusScope(focusNamespace)
        .background(Brand.background.ignoresSafeArea())
        .task(id: model.libraryVersion) { await load() }
    }

    private func load() async {
        let api = model.api
        var base = ItemQuery()
        base.types = ["movie", "show"]
        base.limit = 24
        var rated = base
        rated.sort = .rating
        rated.ascending = false
        var unwatched = base
        unwatched.sort = .random
        unwatched.unplayedOnly = true
        var favorites = base
        favorites.favoritesOnly = true
        async let homeResponse = try? api.home()
        async let ratedPage = try? api.items(rated)
        async let unwatchedPage = try? api.items(unwatched)
        async let favoritePage = try? api.items(favorites)

        var result: [TVRowModel] = []
        let home = await homeResponse
        for (index, row) in (home?.rows ?? []).enumerated() where !row.items.isEmpty {
            result.append(TVRowModel(id: "row\(index)", title: row.title, items: row.items))
        }
        if let items = await ratedPage?.items, !items.isEmpty {
            result.append(TVRowModel(id: "rated", title: "Høyt vurdert i biblioteket ditt", items: items))
        }
        if let items = await unwatchedPage?.items, !items.isEmpty {
            result.append(TVRowModel(id: "unwatched", title: "Ikke sett ennå", items: items))
        }
        if let items = await favoritePage?.items, !items.isEmpty {
            result.append(TVRowModel(id: "favorites", title: "Favoritter", items: items))
        }
        rows = result
        loaded = true
    }
}

// MARK: - Kalender

struct TVCalendarView: View {
    enum Scope: String, CaseIterable, Identifiable {
        case mine, all
        var id: String { rawValue }
        var title: String { self == .mine ? "Følger" : "Alle" }
    }

    @Environment(AppModel.self) private var model
    @State private var weekStart = TVCalendarView.monday(of: Date())
    @State private var selected = TVCalendarView.calendar.startOfDay(for: Date())
    @State private var scope: Scope = .all
    @State private var days: [CalendarDay] = []
    @State private var loading = true
    @State private var requestEntry: CalendarEntry?

    static var calendar: Calendar {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = .current
        c.locale = Locale(identifier: "nb_NO")
        return c
    }

    static func monday(of date: Date) -> Date {
        let c = calendar
        return c.date(from: c.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)) ?? c.startOfDay(for: date)
    }

    static func isoDay(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }

    private var weekDates: [Date] {
        (0..<7).compactMap { Self.calendar.date(byAdding: .day, value: $0, to: weekStart) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 40) {
                    header
                    weekStrip(proxy)
                    ForEach(weekDates, id: \.self) { date in
                        daySection(date).id(Self.isoDay(date))
                    }
                    if loading {
                        LoadingView().frame(height: 300)
                    } else if days.allSatisfy({ $0.items.isEmpty }) {
                        ContentUnavailableView("Ingen utgivelser denne uken", systemImage: "calendar",
                                               description: Text(scope == .mine ? "Ingenting nytt fra seriene du følger." : "Prøv neste uke."))
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, TVChrome.barHeight + 10)
                .padding(.bottom, 80)
            }
        }
        .background(Brand.background.ignoresSafeArea())
        .task(id: "\(Self.isoDay(weekStart))-\(scope.rawValue)-\(model.libraryVersion)") { await load() }
        .sheet(item: $requestEntry) { entry in
            ArrCalendarRequestSheet(entry: entry)
                .environment(model)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 24) {
            Text(monthTitle)
                .font(.sora(46, .semibold))
                .foregroundStyle(.white)
            Spacer()
            HStack(spacing: 6) {
                ForEach(Scope.allCases) { option in
                    Button { scope = option } label: { Text(option.title) }
                        .buttonStyle(TVPillButtonStyle(isSelected: scope == option, fontSize: 22))
                }
            }
            .padding(6)
            .skjoldGlass(in: Capsule())
        }
        .tvGutter()
        .focusSection()
    }

    private func weekStrip(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 14) {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(TVCircleButtonStyle(size: 64))
                .accessibilityLabel("Forrige uke")
            ForEach(weekDates, id: \.self) { date in
                dayButton(date, proxy: proxy)
            }
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(TVCircleButtonStyle(size: 64))
                .accessibilityLabel("Neste uke")
        }
        .tvGutter()
        .focusSection()
    }

    private func dayButton(_ date: Date, proxy: ScrollViewProxy) -> some View {
        let isSelected = Self.calendar.isDate(date, inSameDayAs: selected)
        let isToday = Self.calendar.isDateInToday(date)
        let count = days.first { $0.date == Self.isoDay(date) }?.items.count ?? 0
        let weekday = Self.calendar.component(.weekday, from: date)
        return Button {
            selected = date
            withAnimation(.spring(duration: 0.45)) { proxy.scrollTo(Self.isoDay(date), anchor: .top) }
        } label: {
            VStack(spacing: 6) {
                Text(Self.weekdaySymbols[(weekday + 5) % 7].uppercased())
                    .font(.plexMono(17, medium: true))
                    .opacity(0.7)
                Text("\(Self.calendar.component(.day, from: date))")
                    .font(.sora(36, .semibold))
                Text(count > 0 ? "\(count)" : " ")
                    .font(.plexMono(15, medium: true))
                    .opacity(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) {
                if isToday {
                    Capsule().fill(Brand.goldLight).frame(width: 26, height: 4).offset(y: 6)
                }
            }
        }
        .buttonStyle(TVDayButtonStyle(isSelected: isSelected))
        .accessibilityLabel("\(Self.longDay(date)), \(count) utgivelser")
    }

    @ViewBuilder
    private func daySection(_ date: Date) -> some View {
        let items = days.first { $0.date == Self.isoDay(date) }?.items ?? []
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Text(Self.longDay(date).capitalized(with: Locale(identifier: "nb_NO")))
                    if Self.calendar.isDateInToday(date) {
                        CalendarPill(text: "I dag", prominent: true, size: 16)
                    }
                }
                .font(.sora(31, .semibold))
                .foregroundStyle(.white)
                .tvGutter()
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 36) {
                        ForEach(items) { entry in
                            TVCalendarCard(entry: entry) { requestEntry = $0 }
                        }
                    }
                    .tvGutter()
                    .padding(.vertical, 26)
                }
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }

    private static let weekdaySymbols = ["Man", "Tir", "Ons", "Tor", "Fre", "Lør", "Søn"]

    // Formaterne lages én gang (longDay kalles for hver dag i uken på hver tegning).
    private static let longDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nb_NO")
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter
    }()
    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nb_NO")
        formatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return formatter
    }()

    private static func longDay(_ date: Date) -> String {
        longDayFormatter.string(from: date)
    }

    private var monthTitle: String {
        Self.monthFormatter.string(from: selected).capitalized(with: Locale(identifier: "nb_NO"))
    }

    private func shift(_ weeks: Int) {
        guard let next = Self.calendar.date(byAdding: .weekOfYear, value: weeks, to: weekStart) else { return }
        weekStart = next
        selected = next
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let end = Self.calendar.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
        days = (try? await model.api.calendar(from: Self.isoDay(weekStart), to: Self.isoDay(end), mine: scope == .mine))?.days ?? []
    }
}

/// Day in the week strip: light rounded square when selected, glass when focused.
private struct TVDayButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isSelected: isSelected)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isSelected ? Color.black : Color.white)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(isSelected ? Color.white : Color.white.opacity(isFocused ? 0.2 : 0.06))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(isFocused ? 0.85 : 0), lineWidth: 2)
                }
                .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.08 : 1))
                .animation(.spring(duration: 0.25), value: isFocused)
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }
}

/// Calendar card: poster with time pill «21:00», PREMIERE and status. Library entries open the detail page,
/// others the «Last ned» / «Be om» sheet.
struct TVCalendarCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.navigate) private var navigate
    let entry: CalendarEntry
    let onRequest: (CalendarEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button {
                if entry.isInLibrary { navigate(.item(entry.librarySummary.id)) } else { onRequest(entry) }
            } label: {
                ArtworkView(url: model.api.imageURL(entry.posterUrl, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0,
                            cornerRadius: 14, placeholderSymbol: entry.type == .movie ? "film" : "tv")
                    .opacity(entry.isInLibrary ? 1 : 0.8)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 6) {
                            if let time = entry.timeText { CalendarPill(text: time, size: 18) }
                            if entry.isPremiere { CalendarPill(text: "Premiere", prominent: true, size: 16) }
                            if let release = entry.releaseLabel { CalendarPill(text: release, size: 16) }
                        }
                        .padding(12)
                    }
                    .overlay(alignment: .bottomLeading) {
                        status.padding(12)
                    }
                    .overlay(alignment: .bottom) {
                        if entry.status == .downloading, let progress = entry.progress {
                            ProgressBar(value: progress, height: 5).padding(.horizontal, 12).padding(.bottom, 6)
                        }
                    }
            }
            .buttonStyle(.card)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.type == .episode ? (entry.showTitle ?? entry.title) : entry.title)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(line)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .frame(width: TVChrome.posterWidth, alignment: .leading)
    }

    @ViewBuilder
    private var status: some View {
        if entry.isInLibrary {
            HStack(spacing: 6) {
                Circle().fill(Theme.played).frame(width: 12, height: 12)
                Text("I biblioteket").font(.plexMono(15, medium: true)).foregroundStyle(.white)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.black.opacity(0.6)))
        } else if entry.status == .upcoming {
            CalendarPill(text: "Kommer", size: 16)
        } else {
            ArrStatusBadge(status: entry.status, progress: entry.progress, large: true)
        }
    }

    private var line: String {
        if entry.type == .episode { return TVFormat.episodeLine(entry.summary) }
        return [entry.releaseLabel, entry.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
    }
}
#endif
