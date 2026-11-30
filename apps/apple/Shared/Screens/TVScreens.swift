#if os(tvOS)
import SwiftUI

// Apple TV (Silo-inspirert, Skjold-merkevare): toppfelt med merke + ordmerke, sentrert glasskapsel med faner og lys
// pille for valgt fane, søk og avatar til høyre. Hjem har helskjerms bakgrunnsbilde som følger kortet i fokus,
// detaljsider har bakgrunn med mørk gradient fra venstre, sporlinje (VERSJON / LYD / UNDERTEKSTER), hvit
// «Spill av»-kapsel og runde glassknapper.

enum TVChrome {
    /// Space reserved under the top safe area for the floating top bar.
    static let barHeight: CGFloat = 118
    static let gutter: CGFloat = 80
    static let thumbWidth: CGFloat = 400
    static let posterWidth: CGFloat = 210
}

enum TVBarItem: Hashable {
    case tab(AppTab)
    case search
    case avatar
}

enum TVFormat {
    /// «S02E03»
    static func code(_ item: ItemSummary) -> String? {
        guard let season = item.seasonNumber, let episode = item.episodeNumber else { return nil }
        return String(format: "S%02dE%02d", season, episode)
    }

    /// «S02E03 · Tittel»
    static func episodeLine(_ item: ItemSummary) -> String {
        [code(item), item.title.isEmpty ? nil : item.title].compactMap { $0 }.joined(separator: " · ")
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

// MARK: - Top bar

struct TVTopBar: View {
    @Environment(AppModel.self) private var model
    let selected: AppTab
    var focus: FocusState<TVBarItem?>.Binding
    let onSearch: () -> Void
    let onAvatar: () -> Void

    static let tabs: [AppTab] = [.home, .movies, .shows, .discover, .calendar]

    var body: some View {
        ZStack {
            HStack(spacing: 30) {
                BrandWordmark(height: 30)
                Spacer()
                Button(action: onSearch) {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(TVCircleButtonStyle(size: 70))
                .focused(focus, equals: .search)
                .accessibilityLabel("Søk")
                Button(action: onAvatar) {
                    CurrentProfileAvatar(size: 70)
                }
                .buttonStyle(TVAvatarButtonStyle())
                .focused(focus, equals: .avatar)
                .accessibilityLabel("Hvem ser på?")
            }
            GlassGroup(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(Self.tabs) { tab in
                        Button { model.selectedTab = tab } label: {
                            Text(tab.title)
                        }
                        .buttonStyle(TVPillButtonStyle(isSelected: tab == selected, fontSize: 25))
                        .focused(focus, equals: .tab(tab))
                        .accessibilityAddTraits(tab == selected ? .isSelected : [])
                    }
                }
                .padding(7)
                .skjoldGlass(in: Capsule())
            }
        }
        .padding(.horizontal, TVChrome.gutter)
        .frame(height: 96)
        .focusSection()
    }
}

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

/// Root screen of a top-bar tab.
struct TVRootContent: View {
    let tab: AppTab

    var body: some View {
        Group {
            switch tab {
            case .movies: TVLibraryRoot(kind: .movies)
            case .shows: TVLibraryRoot(kind: .shows)
            case .discover: TVDiscoverView()
            case .calendar: TVCalendarView()
            default: TVHomeView()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Filmer / Serier: the shared poster grid under the floating top bar.
struct TVLibraryRoot: View {
    let kind: LibraryKind

    var body: some View {
        LibraryView(kind: kind)
            .safeAreaPadding(.top, TVChrome.barHeight)
            .background(Brand.background.ignoresSafeArea())
    }
}

// MARK: - Shared pieces

/// Full-bleed artwork with a dark gradient from the left and the bottom; cross-fades when the url changes.
struct TVBackdrop: View {
    let url: URL?
    var strongLeft = false

    var body: some View {
        ZStack {
            Brand.background
            if let url {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay { RemoteImage(url: url, placeholderSymbol: nil) }
                    .clipped()
                    .id(url)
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
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: url)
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
            if let age = item.officialRating, !age.isEmpty {
                Text(age)
                    .font(.system(size: 20, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.7), lineWidth: 2))
            }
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
        .font(.system(size: 24, weight: .semibold))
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

/// 2:3 poster card that opens the detail page.
struct TVPosterCard: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    let focusKey: String
    var focus: FocusState<String?>.Binding
    var width: CGFloat = TVChrome.posterWidth
    var prefersDefault = false
    var focusNamespace: Namespace.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            NavigationLink(value: Route.item(item.id)) {
                ArtworkView(url: model.api.imageURL(item.posterUrl, width: ImageWidth.poster), aspectRatio: 2.0 / 3.0,
                            cornerRadius: 14, placeholderSymbol: item.type == .movie ? "film" : "tv")
                    .overlay(alignment: .topTrailing) { PlayedBadge(item: item).padding(8) }
                    .overlay(alignment: .bottom) {
                        if item.userData.isResumable {
                            ProgressBar(value: item.userData.progress, height: 5).padding(10)
                        }
                    }
            }
            .buttonStyle(.card)
            .focused(focus, equals: focusKey)
            .tvDefaultFocus(prefersDefault, in: focusNamespace)
            .itemContextMenu(item)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.cardTitle)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let line = item.type == .episode ? TVFormat.code(item) : item.posterCaption {
                    Text(line)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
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
            .padding(.horizontal, TVChrome.gutter)
            .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 36) {
                    ForEach(Array(row.items.enumerated()), id: \.element.id) { index, item in
                        card(item, prefersDefault: prefersDefault && index == 0)
                    }
                }
                .padding(.horizontal, TVChrome.gutter)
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
            TVPosterCard(item: item, focusKey: row.key(item), focus: focus, prefersDefault: prefersDefault, focusNamespace: namespace)
        }
    }
}

// MARK: - Hjem

struct TVHomeView: View {
    @Environment(AppModel.self) private var model
    @State private var home: HomeResponse?
    @State private var rows: [TVRowModel] = []
    @State private var errorMessage: String?
    @State private var hero: ItemSummary?
    /// Details for the hero (logo, cast, media badges), keyed by item id (episodes use their show).
    @State private var details: [String: ItemDetail] = [:]
    @FocusState private var focusedKey: String?
    @Namespace private var focusNamespace

    private static let heroHeight: CGFloat = 410

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVBackdrop(url: model.api.imageURL(backdropPath, width: ImageWidth.backdrop))
            content
        }
        .task(id: model.libraryVersion) { await load() }
        .task(id: hero?.id) { await loadHeroDetail() }
        .onChange(of: focusedKey) { _, key in
            guard let key, let item = lookup(key), item.id != hero?.id else { return }
            withAnimation(.easeInOut(duration: 0.35)) { hero = item }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: TVChrome.barHeight)
                TVHeroInfo(item: hero, detail: heroDetail)
                    .padding(.horizontal, TVChrome.gutter)
                    .frame(maxWidth: .infinity, minHeight: Self.heroHeight, maxHeight: Self.heroHeight, alignment: .bottomLeading)
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 34) {
                        ForEach(rows) { row in
                            TVShelfRow(row: row, focus: $focusedKey, prefersDefault: row.id == rows.first?.id, namespace: focusNamespace)
                        }
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 90)
                }
                .ignoresSafeArea(edges: .bottom)
            }
            .focusScope(focusNamespace)
        } else if let errorMessage {
            ErrorStateView(message: errorMessage) { Task { await load() } }
                .padding(.top, TVChrome.barHeight)
        } else if home != nil {
            ContentUnavailableView("Biblioteket er tomt", systemImage: "film.stack",
                                   description: Text("Legg til et bibliotek i serverens administrasjon, så dukker filmer og serier opp her."))
                .padding(.top, TVChrome.barHeight)
        } else {
            LoadingView()
        }
    }

    // MARK: Hero

    private func detailKey(_ item: ItemSummary) -> String {
        item.type == .episode ? (item.showId ?? item.id) : item.id
    }

    private var heroDetail: ItemDetail? {
        hero.flatMap { details[detailKey($0)] }
    }

    private var backdropPath: String? {
        guard let hero else { return nil }
        return heroDetail?.backdropUrl ?? hero.backdropUrl ?? hero.thumbUrl
    }

    private func lookup(_ key: String) -> ItemSummary? {
        guard let split = key.firstIndex(of: "|") else { return nil }
        let rowId = String(key[..<split])
        let itemId = String(key[key.index(after: split)...])
        return rows.first(where: { $0.id == rowId })?.items.first(where: { $0.id == itemId })
    }

    private func loadHeroDetail() async {
        guard let hero else { return }
        let key = detailKey(hero)
        guard details[key] == nil else { return }
        // Wait until focus settles before fetching cast / logo.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        if let detail = try? await model.api.item(key) {
            details[key] = detail
        }
    }

    // MARK: Loading

    private func load() async {
        do {
            let response = try await model.api.home()
            var popular = response.popular
            if popular.isEmpty, let row = response.rows.first(where: { $0.reason == "popular" }) { popular = row.items }
            if popular.isEmpty {
                var query = ItemQuery()
                query.types = ["movie", "show"]
                query.sort = .rating
                query.ascending = false
                query.limit = 20
                popular = (try? await model.api.items(query))?.items ?? []
            }
            for featured in response.featured { details[featured.id] = featured }
            home = response
            rows = Self.buildRows(response, popular: popular)
            if hero == nil {
                hero = response.continueWatching.first ?? response.featured.first?.summary ?? rows.first?.items.first
            }
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            if home == nil { errorMessage = error.localizedDescription }
        }
    }

    private static func buildRows(_ home: HomeResponse, popular: [ItemSummary]) -> [TVRowModel] {
        var rows: [TVRowModel] = []
        let resume = TVFormat.dedupe(home.continueWatching + home.nextUp)
        if !resume.isEmpty {
            rows.append(TVRowModel(id: "resume", title: "Fortsett å se", symbol: "play.circle.fill", style: .thumb, playsOnTap: true, items: resume))
        }
        if !popular.isEmpty {
            rows.append(TVRowModel(id: "popular", title: "Populært på serveren", items: popular))
        }
        let recent = (home.recentMovies + home.recentShows).sorted { ($0.addedAt ?? "") > ($1.addedAt ?? "") }
        if !recent.isEmpty {
            rows.append(TVRowModel(id: "recent", title: "Nylig lagt til", items: TVFormat.dedupe(recent)))
        }
        for (index, row) in home.rows.enumerated() where !row.items.isEmpty && row.reason != "popular" {
            rows.append(TVRowModel(id: "row\(index)", title: row.title, items: row.items))
        }
        if rows.isEmpty, !home.featured.isEmpty {
            rows.append(TVRowModel(id: "featured", title: "Utvalgt", items: home.featured.map(\.summary)))
        }
        return rows
    }
}

/// Logo, meta line, overview (3 lines), «Medvirkende: …» and quality pills for the focused item.
struct TVHeroInfo: View {
    let item: ItemSummary?
    let detail: ItemDetail?

    var body: some View {
        if let item {
            VStack(alignment: .leading, spacing: 16) {
                TVTitleArt(logo: detail?.logoUrl ?? item.logoUrl, title: item.cardTitle, maxWidth: 640, maxHeight: 150)
                if item.type == .episode {
                    Text(TVFormat.episodeLine(item))
                        .font(.system(size: 27, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                }
                TVMetaLine(item: item, genres: item.genres.isEmpty ? detail?.genres : nil)
                if let overview = overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 25))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(3)
                        .frame(maxWidth: 1040, alignment: .leading)
                }
                if !castNames.isEmpty {
                    HStack(spacing: 0) {
                        Text("Medvirkende: ").foregroundStyle(.white.opacity(0.5))
                        Text(castNames).foregroundStyle(.white.opacity(0.82))
                    }
                    .font(.system(size: 22, weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: 1040, alignment: .leading)
                }
                let pills = TVFormat.qualityPills(item: item, detail: detail?.id == item.id ? detail : nil)
                if !pills.isEmpty { TVQualityPills(pills: pills) }
            }
            .id(item.id)
            .transition(.opacity)
            .accessibilityElement(children: .combine)
        }
    }

    private var overview: String? {
        if let own = item?.overview, !own.isEmpty { return own }
        return detail?.overview
    }

    private var castNames: String {
        (detail?.cast ?? []).prefix(4).map(\.name).joined(separator: ", ")
    }
}

// MARK: - Detalj

struct TVDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.navigate) private var navigate
    let itemId: String

    @State private var detail: ItemDetail?
    @State private var errorMessage: String?
    @State private var seasons: [ItemSummary] = []
    @State private var selectedSeasonId: String?
    @State private var episodes: [ItemSummary] = []
    @State private var similar: [ItemSummary] = []
    /// nil = Auto.
    @State private var versionId: String?
    @State private var audioIndex: Int?
    /// nil = Auto (preferences), "" = off, otherwise a subtitle track id.
    @State private var subtitleChoice: String?
    @State private var notice: String?
    @FocusState private var focusedKey: String?
    @FocusState private var actionFocus: String?
    @Namespace private var focusNamespace

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVBackdrop(url: model.api.imageURL(detail?.backdropUrl ?? detail?.thumbUrl, width: ImageWidth.backdrop), strongLeft: true)
            if let detail {
                content(detail)
            } else if let errorMessage {
                ErrorStateView(message: errorMessage) { Task { await load() } }
            } else {
                LoadingView()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: model.libraryVersion) { await load() }
        .task(id: selectedSeasonId) { await loadEpisodes() }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func content(_ d: ItemDetail) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 50) {
                header(d)
                    .frame(maxWidth: .infinity, minHeight: 820, alignment: .bottomLeading)
                if d.type == .show || d.type == .season {
                    seasonSection(d)
                }
                if d.type == .show, model.canRequestDownloads, let tvdbId = d.externalIds?.tvdb {
                    TVMissingEpisodesSection(tvdbId: tvdbId, seasonNumber: seasons.first(where: { $0.id == selectedSeasonId })?.seasonNumber)
                }
                castSection(d)
                if !similar.isEmpty {
                    TVShelfRow(row: TVRowModel(id: "similar", title: "Mer som dette", items: similar), focus: $focusedKey,
                               namespace: focusNamespace)
                }
            }
            .padding(.bottom, 90)
        }
        .focusScope(focusNamespace)
    }

    // MARK: Header

    private func header(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            TVTitleArt(logo: d.logoUrl, title: d.type == .episode || d.type == .season ? (d.showTitle ?? d.title) : d.title,
                       maxWidth: 760, maxHeight: 210)
            if d.type == .episode {
                Text(d.title)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                if let line = episodeInfoLine(d) {
                    Text(line)
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else if d.type == .season {
                Text(d.title)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
            }
            TVMetaLine(item: d.summary)
            if let overview = d.overview, !overview.isEmpty {
                Text(overview)
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(3)
                    .frame(maxWidth: 1100, alignment: .leading)
            }
            if let credit = creditLine(d) {
                Text(credit)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2)
                    .frame(maxWidth: 1300, alignment: .leading)
            }
            if d.type == .movie || d.type == .episode, let source = currentSource(d) {
                trackLine(d, source: source)
                    .padding(.leading, -20)
            }
            actionRow(d)
                .padding(.top, 6)
            Text(actionCaption)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(height: 26, alignment: .leading)
                .animation(.easeInOut(duration: 0.2), value: actionCaption)
        }
        .padding(.horizontal, TVChrome.gutter)
    }

    /// «Regi: … · Manus: … · Skapt av: … · Kanal: NRK1»
    private func creditLine(_ d: ItemDetail) -> String? {
        var parts = d.crewLines.map { "\($0.label): \($0.names)" }
        if !d.studios.isEmpty { parts.append("\(d.studioLabel): " + d.studios.prefix(2).joined(separator: ", ")) }
        if d.type == .show || d.type == .season, let date = Format.date(d.premiereDate) {
            parts.append((d.type == .show ? "Første episode: " : "Premiere: ") + date)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    /// «Sesong 1 · Episode 3 · Sendt 20. november 2026»
    private func episodeInfoLine(_ d: ItemDetail) -> String? {
        let parts = [d.summary.seasonEpisodeText, Format.date(d.premiereDate).map { "Sendt \($0)" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Track line (VERSJON / LYD / UNDERTEKSTER)

    private func currentSource(_ d: ItemDetail) -> MediaSource? {
        if let versionId, let match = d.mediaSources.first(where: { $0.id == versionId }) { return match }
        return d.mediaSources.first
    }

    private func trackLine(_ d: ItemDetail, source: MediaSource) -> some View {
        HStack(spacing: 22) {
            trackMenu("VERSJON", versionText(d, source: source)) { versionItems(d) }
            trackMenu("LYD", audioText(source)) { audioItems(source) }
            trackMenu("UNDERTEKSTER", subtitleText(source)) { subtitleItems(source) }
        }
        .focusSection()
    }

    private func trackMenu<Items: View>(_ label: String, _ value: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 12) {
                Text(label)
                    .font(.plexMono(18, medium: true))
                    .tracking(1)
                    .foregroundStyle(.white.opacity(0.5))
                Text(value)
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .menuStyle(.button)
        .buttonStyle(TVTextButtonStyle())
        .accessibilityLabel("\(label.capitalized): \(value)")
    }

    @ViewBuilder
    private func checkLabel(_ title: String, _ on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    private func versionText(_ d: ItemDetail, source: MediaSource) -> String {
        versionId == nil ? "Auto · " + TVFormat.version(source) : TVFormat.version(source)
    }

    @ViewBuilder
    private func versionItems(_ d: ItemDetail) -> some View {
        Button { versionId = nil; audioIndex = nil; subtitleChoice = nil } label: { checkLabel("Auto", versionId == nil) }
        ForEach(d.mediaSources) { source in
            Button {
                versionId = source.id
                audioIndex = nil
                subtitleChoice = nil
            } label: {
                checkLabel([TVFormat.version(source), source.container.uppercased(), source.size > 0 ? Format.bytes(source.size) : nil]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), versionId == source.id)
            }
        }
    }

    private func resolvedAudio(_ source: MediaSource) -> AudioTrack? {
        let index = audioIndex ?? PlayerController.chooseAudio(source.audioTracks, preferences: model.preferences)
        return source.audioTracks.first(where: { $0.index == index }) ?? source.audioTracks.first
    }

    private func audioText(_ source: MediaSource) -> String {
        guard let track = resolvedAudio(source) else { return "Auto" }
        return audioIndex == nil ? "Auto · " + TVFormat.audio(track) : TVFormat.audio(track)
    }

    @ViewBuilder
    private func audioItems(_ source: MediaSource) -> some View {
        Button { audioIndex = nil } label: { checkLabel("Auto", audioIndex == nil) }
        ForEach(source.audioTracks) { track in
            Button { audioIndex = track.index } label: { checkLabel(track.displayName, audioIndex == track.index) }
        }
    }

    private func subtitleText(_ source: MediaSource) -> String {
        guard let choice = subtitleChoice else {
            let auto = PlayerController.chooseSubtitle(source.subtitleTracks, preferences: model.preferences,
                                                       audioLanguage: resolvedAudio(source)?.language)
            return "Auto · " + (auto.map { Lang.name($0.language) } ?? "Ingen")
        }
        if choice.isEmpty { return "Av" }
        return source.subtitleTracks.first(where: { $0.id == choice })?.displayName ?? "Auto"
    }

    @ViewBuilder
    private func subtitleItems(_ source: MediaSource) -> some View {
        Button { subtitleChoice = nil } label: { checkLabel("Auto", subtitleChoice == nil) }
        Button { subtitleChoice = "" } label: { checkLabel("Av", subtitleChoice == "") }
        ForEach(source.subtitleTracks) { track in
            Button { subtitleChoice = track.id } label: { checkLabel(track.displayName, subtitleChoice == track.id) }
        }
    }

    // MARK: Actions

    private func actionRow(_ d: ItemDetail) -> some View {
        let source = currentSource(d)
        let playable = d.type == .movie || d.type == .episode
        return GlassGroup(spacing: 18) {
            HStack(spacing: 24) {
                Button { play(d, fromStart: false) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "play.fill")
                        Text(playTitle(d))
                    }
                    .font(.system(size: 28, weight: .bold))
                }
                .buttonStyle(TVPlayCapsuleStyle())
                .focused($actionFocus, equals: "play")
                .prefersDefaultFocus(true, in: focusNamespace)

                roundButton("backward.end.fill", key: "start") { play(d, fromStart: true) }

                roundButton(d.userData.played ? "checkmark.circle.fill" : "checkmark", key: "played") {
                    Task { await togglePlayed(d) }
                }

                if playable, let source, source.audioTracks.count > 1 {
                    roundMenu("speaker.wave.2.fill", key: "audio") { audioItems(source) }
                }
                if playable, let source, !source.subtitleTracks.isEmpty {
                    roundMenu("captions.bubble", key: "subtitles") { subtitleItems(source) }
                }

                roundButton(d.userData.favorite ? "heart.fill" : "heart", key: "favorite") {
                    Task { await toggleFavorite(d) }
                }

                roundMenu("ellipsis", key: "more") { moreItems(d) }
            }
        }
        .focusSection()
    }

    private func roundButton(_ symbol: String, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(TVCircleButtonStyle())
        .focused($actionFocus, equals: key)
        .accessibilityLabel(caption(for: key))
    }

    private func roundMenu<Items: View>(_ symbol: String, key: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            Image(systemName: symbol)
        }
        .menuStyle(.button)
        .buttonStyle(TVCircleButtonStyle())
        .focused($actionFocus, equals: key)
        .accessibilityLabel(caption(for: key))
    }

    @ViewBuilder
    private func moreItems(_ d: ItemDetail) -> some View {
        if d.type == .episode, let showId = d.showId {
            Button { navigate(.item(showId)) } label: { Label("Gå til serien", systemImage: "tv") }
        }
        if d.type == .episode, let seasonId = d.seasonId {
            Button { navigate(.item(seasonId)) } label: { Label("Gå til sesongen", systemImage: "square.stack") }
        }
        if model.isAdmin {
            Button { Task { await refreshMetadata(d) } } label: { Label("Oppdater metadata", systemImage: "arrow.clockwise") }
        }
        Button { Task { await togglePlayed(d) } } label: {
            Label(d.userData.played ? "Merk som usett" : "Merk som sett", systemImage: "checkmark.circle")
        }
    }

    private var actionCaption: String {
        guard let key = actionFocus else { return " " }
        return caption(for: key)
    }

    private func caption(for key: String) -> String {
        let d = detail
        switch key {
        case "play": return d.map { playTitle($0) } ?? "Spill av"
        case "start": return "Spill fra begynnelsen"
        case "played": return d?.userData.played == true ? "Merk som usett" : "Merk som sett"
        case "audio": return "Lyd"
        case "subtitles": return "Undertekster"
        case "favorite": return d?.userData.favorite == true ? "Fjern fra favoritter" : "Legg til i favoritter"
        case "more": return "Mer"
        default: return " "
        }
    }

    private func playTitle(_ d: ItemDetail) -> String {
        switch d.type {
        case .show:
            guard let next = d.nextUp else { return "Spill av" }
            let code = Format.episodeCode(season: next.seasonNumber, episode: next.episodeNumber) ?? ""
            return (next.userData.isResumable ? "Fortsett " : "Spill av ") + code
        case .season:
            return "Spill av"
        default:
            return d.userData.isResumable ? "Fortsett \(Format.clock(d.userData.position))" : "Spill av"
        }
    }

    private func play(_ d: ItemDetail, fromStart: Bool) {
        let start: Double? = fromStart ? 0 : nil
        switch d.type {
        case .show:
            if let next = d.nextUp {
                model.play(next.id, startPosition: start)
            } else if let first = episodes.first {
                model.play(first.id, startPosition: start)
            }
        case .season:
            if let next = episodes.first(where: { !$0.userData.played }) ?? episodes.first {
                model.play(next.id, startPosition: start)
            }
        default:
            model.play(d.id, startPosition: start, subtitleChoice: subtitleChoice, audioIndex: audioIndex, mediaSourceId: versionId)
        }
    }

    // MARK: Seasons & episodes

    private func seasonSection(_ d: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if d.type == .show, !seasons.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(seasons) { season in
                            Button { selectedSeasonId = season.id } label: {
                                Text(season.title)
                            }
                            .buttonStyle(TVPillButtonStyle(isSelected: season.id == selectedSeasonId, fontSize: 23))
                        }
                    }
                    .padding(.horizontal, TVChrome.gutter)
                    .padding(.vertical, 14)
                }
                .scrollClipDisabled()
                .focusSection()
            } else {
                Text("Episoder")
                    .font(.sora(31, .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, TVChrome.gutter)
            }
            if episodes.isEmpty {
                ProgressView().padding(.horizontal, TVChrome.gutter)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 36) {
                        ForEach(episodes) { episode in
                            TVThumbCard(item: episode, focusKey: "ep|" + episode.id, focus: $focusedKey, playsOnTap: true,
                                        title: TVFormat.episodeLine(episode), subtitle: episodeSubtitle(episode))
                        }
                    }
                    .padding(.horizontal, TVChrome.gutter)
                    .padding(.vertical, 26)
                }
                .scrollClipDisabled()
                .focusSection()
            }
        }
    }

    private func episodeSubtitle(_ episode: ItemSummary) -> String? {
        if episode.userData.isResumable {
            return [Format.remaining(position: episode.userData.position, runtime: episode.runtime), episode.ratingText]
                .compactMap { $0 }.joined(separator: " · ")
        }
        return [Format.runtime(episode.runtime), episode.ratingText, Format.shortDate(episode.premiereDate)].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Cast

    @ViewBuilder
    private func castSection(_ d: ItemDetail) -> some View {
        let credits = d.cast + d.crew
        if !credits.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Skuespillere og team")
                    .font(.sora(31, .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, TVChrome.gutter)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 40) {
                        ForEach(credits) { credit in
                            PersonCircle(personId: credit.personId, name: credit.name, detail: credit.displayRole,
                                         profileUrl: credit.profileUrl, size: 160)
                        }
                    }
                    .padding(.horizontal, TVChrome.gutter)
                    .padding(.vertical, 26)
                }
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }

    // MARK: Loading & actions

    private func load() async {
        do {
            let d = try await model.api.item(itemId)
            detail = d
            errorMessage = nil
            if d.type == .show {
                if let embedded = d.seasons, !embedded.isEmpty {
                    seasons = embedded
                } else {
                    seasons = (try? await model.api.children(d.id)) ?? []
                }
                if selectedSeasonId == nil || !seasons.contains(where: { $0.id == selectedSeasonId }) {
                    selectedSeasonId = d.nextUp?.seasonId
                        ?? seasons.first(where: { ($0.seasonNumber ?? 0) > 0 })?.id
                        ?? seasons.first?.id
                } else {
                    await loadEpisodes()
                }
            } else if d.type == .season {
                episodes = (try? await model.api.children(d.id)) ?? []
            }
            if d.type == .movie || d.type == .show {
                similar = (try? await model.api.similar(d.id)) ?? []
            }
        } catch is CancellationError {
        } catch {
            if detail == nil { errorMessage = error.localizedDescription }
        }
    }

    private func loadEpisodes() async {
        guard let seasonId = selectedSeasonId else { return }
        if let list = try? await model.api.children(seasonId) {
            episodes = list
        }
    }

    private func togglePlayed(_ d: ItemDetail) async {
        do {
            detail?.userData = try await model.api.setPlayed(d.id, !d.userData.played)
            model.libraryVersion += 1
        } catch {
            notice = error.localizedDescription
        }
    }

    private func toggleFavorite(_ d: ItemDetail) async {
        do {
            detail?.userData = try await model.api.setFavorite(d.id, !d.userData.favorite)
            model.libraryVersion += 1
        } catch {
            notice = error.localizedDescription
        }
    }

    private func refreshMetadata(_ d: ItemDetail) async {
        do {
            detail = try await model.api.refreshMetadata(d.id)
            notice = "Metadata er oppdatert."
        } catch {
            notice = error.localizedDescription
        }
    }
}

/// «Manglende episoder» with «Last ned» per episode (Sonarr, docs/ARR.md).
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
                    .padding(.horizontal, TVChrome.gutter)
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
                        .padding(.horizontal, TVChrome.gutter)
                        .padding(.vertical, 26)
                    }
                    .scrollClipDisabled()
                    if let message = store.message {
                        Text(message)
                            .font(.system(size: 21))
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(.horizontal, TVChrome.gutter)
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
        .padding(.horizontal, TVChrome.gutter)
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
        .padding(.horizontal, TVChrome.gutter)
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
                .padding(.horizontal, TVChrome.gutter)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 36) {
                        ForEach(items) { entry in
                            TVCalendarCard(entry: entry) { requestEntry = $0 }
                        }
                    }
                    .padding(.horizontal, TVChrome.gutter)
                    .padding(.vertical, 26)
                }
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }

    private static let weekdaySymbols = ["Man", "Tir", "Ons", "Tor", "Fre", "Lør", "Søn"]

    private static func longDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nb_NO")
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter.string(from: date)
    }

    private var monthTitle: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nb_NO")
        formatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return formatter.string(from: selected).capitalized(with: Locale(identifier: "nb_NO"))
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
