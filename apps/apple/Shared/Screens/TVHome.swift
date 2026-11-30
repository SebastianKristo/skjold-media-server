#if os(tvOS)
import SwiftUI

// Hjem og bibliotekene (Filmer / Serier) på Apple TV: valg «Anbefalt / Bla gjennom / Kategorier» øverst.
// Anbefalt har helskjerms bakgrunn av kortet i fokus med tittelkunst, én metalinje, omtale (3 linjer) og medvirkende
// til venstre; under kommer radene. Når fokus går ned forbi første rad, glir radene opp over omtalen og bakgrunnen dempes.

enum TVBrowseMode: String, CaseIterable, Identifiable {
    case recommended, browse, categories

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommended: "Anbefalt"
        case .browse: "Bla gjennom"
        case .categories: "Kategorier"
        }
    }
}

/// Home (`kind == nil`) or one library.
struct TVBrowseView: View {
    let kind: LibraryKind?
    @State private var mode: TVBrowseMode = .recommended

    var body: some View {
        Group {
            switch mode {
            case .recommended: TVRecommendedView(kind: kind, mode: $mode)
            case .browse: TVBrowseGrid(kind: kind, mode: $mode)
            case .categories: TVCategoriesView(kind: kind, mode: $mode)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: mode)
    }
}

/// «Anbefalt / Bla gjennom / Kategorier» in a glass capsule; the library name in front of it on Filmer / Serier.
struct TVModeBar: View {
    let kind: LibraryKind?
    @Binding var mode: TVBrowseMode

    var body: some View {
        HStack(spacing: 28) {
            if let kind {
                Text(kind.title)
                    .font(.sora(40, .semibold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
            }
            GlassGroup(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(TVBrowseMode.allCases) { option in
                        Button { mode = option } label: { Text(option.title) }
                            .buttonStyle(TVPillButtonStyle(isSelected: option == mode, fontSize: 24))
                            .accessibilityAddTraits(option == mode ? .isSelected : [])
                    }
                }
                .padding(6)
                .skjoldGlass(in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .tvGutter()
        .padding(.top, TVChrome.barHeight)
        .focusSection()
    }
}

// MARK: - Anbefalt

struct TVRecommendedView: View {
    @Environment(AppModel.self) private var model
    let kind: LibraryKind?
    @Binding var mode: TVBrowseMode

    @State private var rows: [TVRowModel] = []
    @State private var loaded = false
    @State private var errorMessage: String?
    @State private var hero: ItemSummary?
    /// Details for the hero (logo, cast, media badges), keyed by item id (episodes use their show).
    @State private var details: [String: ItemDetail] = [:]
    /// Index of the row that last had focus; past the first row the hero gives way to the rows.
    @State private var focusedRow = 0
    @FocusState private var focusedKey: String?
    @Namespace private var focusNamespace

    private static let heroHeight: CGFloat = 470

    private var heroCollapsed: Bool { focusedRow > 0 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVBackdrop(url: model.api.imageURL(backdropPath, width: ImageWidth.backdrop), dim: heroCollapsed ? 0.55 : 0)
            VStack(alignment: .leading, spacing: 0) {
                TVModeBar(kind: kind, mode: $mode)
                content
            }
        }
        .focusScope(focusNamespace)
        .animation(Motion.respecting(Motion.standard, reduceMotion: Motion.prefersReducedMotion), value: heroCollapsed)
        .task(id: "\(model.libraryVersion)") { await load() }
        .task(id: hero?.id) { await loadHeroDetail() }
        .onChange(of: focusedKey) { _, key in
            guard let key, let found = lookup(key) else { return }
            if let index = rows[found.row].items.firstIndex(where: { $0.id == found.item.id }) {
                TVArtworkLookahead.warm(around: index, in: rows[found.row], api: model.api)
            }
            if found.row != focusedRow { focusedRow = found.row }
            if found.item.id != hero?.id {
                withAnimation(.easeInOut(duration: 0.35)) { hero = found.item }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if !heroCollapsed {
                    TVHeroInfo(item: hero, detail: heroDetail)
                        .tvGutter()
                        .frame(maxWidth: .infinity, minHeight: Self.heroHeight, maxHeight: Self.heroHeight, alignment: .bottomLeading)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 30) {
                        ForEach(rows) { row in
                            TVShelfRow(row: row, focus: $focusedKey, prefersDefault: row.id == rows.first?.id, namespace: focusNamespace)
                        }
                    }
                    .padding(.top, 14)
                    .padding(.bottom, 90)
                }
                .ignoresSafeArea(edges: .bottom)
            }
        } else if let errorMessage {
            ErrorStateView(message: errorMessage) { Task { await load() } }
        } else if loaded {
            ContentUnavailableView(kind == nil ? "Biblioteket er tomt" : "Ingenting her ennå", systemImage: "film.stack",
                                   description: Text("Legg til et bibliotek i serverens administrasjon, så dukker filmer og serier opp her."))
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

    private func lookup(_ key: String) -> (row: Int, item: ItemSummary)? {
        guard let split = key.firstIndex(of: "|") else { return nil }
        let rowId = String(key[..<split])
        let itemId = String(key[key.index(after: split)...])
        guard let index = rows.firstIndex(where: { $0.id == rowId }),
              let item = rows[index].items.first(where: { $0.id == itemId }) else { return nil }
        return (row: index, item: item)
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
            let home = try await model.api.home()
            for featured in home.featured { details[featured.id] = featured }
            if let kind {
                rows = await libraryRows(home, kind: kind)
            } else {
                rows = await homeRows(home)
            }
            if hero == nil || !rows.contains(where: { $0.items.contains(where: { $0.id == hero?.id }) }) {
                hero = rows.first?.items.first
            }
            TVArtworkLookahead.warm(rows: rows, api: model.api)
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            if rows.isEmpty { errorMessage = error.localizedDescription }
        }
        loaded = true
    }

    /// Episodes that came out in the last two weeks and are in the library (newest first).
    private func recentlyReleased() async -> [ItemSummary] {
        let calendar = TVCalendarView.calendar
        let today = calendar.startOfDay(for: Date())
        let from = calendar.date(byAdding: .day, value: -14, to: today) ?? today
        guard let response = try? await model.api.calendar(from: TVCalendarView.isoDay(from), to: TVCalendarView.isoDay(today), mine: false) else {
            return []
        }
        let items = response.days.sorted { $0.date > $1.date }.flatMap(\.libraryItems).filter { $0.type == .episode }
        return TVFormat.dedupe(items)
    }

    private func homeRows(_ home: HomeResponse) async -> [TVRowModel] {
        var popular = home.popular
        if popular.isEmpty, let row = home.rows.first(where: { $0.reason == "popular" }) { popular = row.items }
        if popular.isEmpty {
            var query = ItemQuery()
            query.types = ["movie", "show"]
            query.sort = .rating
            query.ascending = false
            query.limit = 20
            popular = (try? await model.api.items(query))?.items ?? []
        }
        let released = await recentlyReleased()

        var rows: [TVRowModel] = []
        let resume = TVFormat.dedupe(home.continueWatching + home.nextUp)
        if !resume.isEmpty {
            rows.append(TVRowModel(id: "resume", title: "Fortsett å se", style: .poster, playsOnTap: true, items: resume))
        }
        if !released.isEmpty {
            rows.append(TVRowModel(id: "released", title: "Nylig utgitte episoder", style: .thumb, items: released))
        }
        if !popular.isEmpty {
            rows.append(TVRowModel(id: "popular", title: "Populært på serveren", items: popular))
        }
        if !home.recentMovies.isEmpty {
            rows.append(TVRowModel(id: "recentMovies", title: "Nylig lagt til i Filmer", items: home.recentMovies))
        }
        if !home.recentShows.isEmpty {
            rows.append(TVRowModel(id: "recentShows", title: "Nylig lagt til i Serier", items: home.recentShows))
        }
        for (index, row) in home.rows.enumerated() where !row.items.isEmpty && row.reason != "popular" {
            rows.append(TVRowModel(id: "row\(index)", title: row.title, items: row.items))
        }
        if rows.isEmpty, !home.featured.isEmpty {
            rows.append(TVRowModel(id: "featured", title: "Utvalgt", items: home.featured.map(\.summary)))
        }
        return rows
    }

    private func libraryRows(_ home: HomeResponse, kind: LibraryKind) async -> [TVRowModel] {
        let api = model.api
        var base = ItemQuery()
        base.types = [kind.itemType]
        base.limit = 24
        var rated = base
        rated.sort = .rating
        rated.ascending = false
        var unwatched = base
        unwatched.sort = .random
        unwatched.unplayedOnly = true
        var favorites = base
        favorites.favoritesOnly = true
        async let ratedPage = try? api.items(rated)
        async let unwatchedPage = try? api.items(unwatched)
        async let favoritePage = try? api.items(favorites)
        let released = kind == .shows ? await recentlyReleased() : []

        let resumeType: ItemType = kind == .movies ? .movie : .episode
        var rows: [TVRowModel] = []
        let resume = TVFormat.dedupe(home.continueWatching + home.nextUp).filter { $0.type == resumeType }
        if !resume.isEmpty {
            rows.append(TVRowModel(id: "resume", title: "Fortsett å se", style: .poster, playsOnTap: true, items: resume))
        }
        if !released.isEmpty {
            rows.append(TVRowModel(id: "released", title: "Nylig utgitte episoder", style: .thumb, items: released))
        }
        let recent = kind == .movies ? home.recentMovies : home.recentShows
        if !recent.isEmpty {
            rows.append(TVRowModel(id: "recent", title: "Nylig lagt til", items: recent))
        }
        if let items = await ratedPage?.items, !items.isEmpty {
            rows.append(TVRowModel(id: "rated", title: "Høyest vurdert", items: items))
        }
        if let items = await unwatchedPage?.items, !items.isEmpty {
            rows.append(TVRowModel(id: "unwatched", title: "Ikke sett ennå", items: items))
        }
        let ownType: ItemType = kind == .movies ? .movie : .show
        for (index, row) in home.rows.enumerated() {
            let items = row.items.filter { $0.type == ownType }
            if items.count >= 3 { rows.append(TVRowModel(id: "row\(index)", title: row.title, items: items)) }
        }
        if let items = await favoritePage?.items, !items.isEmpty {
            rows.append(TVRowModel(id: "favorites", title: "Favoritter", items: items))
        }
        return rows
    }
}

/// Logo, episode title, one meta line, overview (3 lines), «Medvirkende: …» and quality pills for the focused item.
struct TVHeroInfo: View {
    let item: ItemSummary?
    let detail: ItemDetail?

    var body: some View {
        if let item {
            VStack(alignment: .leading, spacing: 16) {
                TVTitleArt(logo: detail?.logoUrl ?? item.logoUrl, title: item.cardTitle, maxWidth: 620, maxHeight: 150)
                if item.type == .episode, !item.title.isEmpty {
                    Text(item.title)
                        .font(.system(size: 33, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                if item.type == .episode {
                    TVEpisodeMetaLine(item: item)
                } else {
                    TVMetaLine(item: item, genres: item.genres.isEmpty ? detail?.genres : nil)
                }
                if let overview = overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: TVChrome.body))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(3)
                        .frame(maxWidth: 1060, alignment: .leading)
                }
                if !castNames.isEmpty {
                    HStack(spacing: 0) {
                        Text("Medvirkende: ").foregroundStyle(.white.opacity(0.5))
                        Text(castNames).foregroundStyle(.white.opacity(0.82))
                    }
                    .font(.system(size: 24, weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: 1060, alignment: .leading)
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

/// «S1 · E10   16. juni 2026   48 min   [15]» for an episode.
struct TVEpisodeMetaLine: View {
    let item: ItemSummary

    var body: some View {
        HStack(spacing: 22) {
            if let code = TVFormat.dotCode(item) {
                Text(code).foregroundStyle(Brand.goldLight)
            }
            if let date = Format.date(item.premiereDate) { Text(date) }
            if let runtime = Format.runtime(item.runtime) { Text(runtime) }
            if let age = item.officialRating, !age.isEmpty { TVAgeBadge(text: age) }
            if item.userData.isResumable, let left = Format.remaining(position: item.userData.position, runtime: item.runtime) {
                Text(left).foregroundStyle(Brand.goldLight)
            }
        }
        .font(.system(size: 26, weight: .semibold))
        .foregroundStyle(.white.opacity(0.86))
        .lineLimit(1)
    }
}

// MARK: - Bla gjennom

/// Poster grid for the whole library (Hjem: movies and shows together) with sorting chips.
struct TVBrowseGrid: View {
    @Environment(AppModel.self) private var model
    let kind: LibraryKind?
    @Binding var mode: TVBrowseMode

    @State private var items: [ItemSummary] = []
    @State private var total = 0
    @State private var sort: ItemSort = .title
    @State private var unplayedOnly = false
    @State private var isLoading = false
    @State private var loaded = false
    @FocusState private var focusedKey: String?

    private static let sorts: [ItemSort] = [.title, .added, .rating, .year]

    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(TVChrome.posterWidth), spacing: 44, alignment: .top), count: 6)
    }

    private struct LoadKey: Hashable {
        var sort: ItemSort
        var unplayed: Bool
        var version: Int
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 26) {
                TVModeBar(kind: kind, mode: $mode)
                filterBar
                if items.isEmpty && loaded && !isLoading {
                    ContentUnavailableView("Ingen titler", systemImage: kind == .shows ? "tv" : "film",
                                           description: Text(unplayedOnly ? "Du har sett alt her." : "Biblioteket er tomt."))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 50) {
                        ForEach(items) { item in
                            TVPosterCard(item: item, focusKey: item.id, focus: $focusedKey)
                                .onAppear {
                                    if item.id == items.last?.id { Task { await loadMore() } }
                                }
                        }
                    }
                    .tvGutter()
                    .focusSection()
                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    } else if total > 0 {
                        Text(total == 1 ? "1 tittel" : "\(total) titler")
                            .font(.plexMono(20))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.bottom, 80)
        }
        .scrollClipDisabled()
        .background(Brand.background.ignoresSafeArea())
        .task(id: LoadKey(sort: sort, unplayed: unplayedOnly, version: model.libraryVersion)) { await reload() }
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            ForEach(Self.sorts) { option in
                Button { sort = option } label: { Text(option.label) }
                    .buttonStyle(TVPillButtonStyle(isSelected: sort == option, fontSize: 22))
            }
            Rectangle().fill(Color.white.opacity(0.2)).frame(width: 1, height: 34).padding(.horizontal, 10)
            Button { unplayedOnly.toggle() } label: { Label("Usett", systemImage: "eye.slash") }
                .buttonStyle(TVPillButtonStyle(isSelected: unplayedOnly, fontSize: 22))
            Spacer(minLength: 0)
        }
        .tvGutter()
        .focusSection()
    }

    private func query(offset: Int) -> ItemQuery {
        var q = ItemQuery()
        q.types = kind.map { [$0.itemType] } ?? ["movie", "show"]
        q.sort = sort
        q.ascending = sort.defaultAscending
        q.unplayedOnly = unplayedOnly
        q.limit = 70
        q.offset = offset
        return q
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false; loaded = true }
        guard let page = try? await model.api.items(query(offset: 0)) else { return }
        items = page.items
        total = page.total
    }

    private func loadMore() async {
        guard !isLoading, items.count < total else { return }
        isLoading = true
        defer { isLoading = false }
        guard let page = try? await model.api.items(query(offset: items.count)) else { return }
        let known = Set(items.map(\.id))
        items += page.items.filter { !known.contains($0.id) }
        total = page.total
    }
}

// MARK: - Kategorier

/// Genre tiles (16:9 artwork, name in Sora). Opens the library filtered on the genre.
struct TVCategoriesView: View {
    @Environment(AppModel.self) private var model
    let kind: LibraryKind?
    @Binding var mode: TVBrowseMode

    private struct GenreSection: Identifiable {
        let kind: LibraryKind
        let genres: [Genre]
        var id: String { kind.rawValue }
    }

    @State private var sections: [GenreSection] = []
    @State private var loaded = false

    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(360), spacing: 40, alignment: .top), count: 4)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 30) {
                TVModeBar(kind: kind, mode: $mode)
                if !loaded {
                    LoadingView().frame(height: 400)
                } else if sections.allSatisfy({ $0.genres.isEmpty }) {
                    ContentUnavailableView("Ingen kategorier", systemImage: "square.grid.2x2",
                                           description: Text("Sjangrene dukker opp når biblioteket er skannet."))
                        .frame(maxWidth: .infinity)
                }
                ForEach(sections) { section in
                    if !section.genres.isEmpty {
                        VStack(alignment: .leading, spacing: 18) {
                            if kind == nil {
                                Text(section.kind.title)
                                    .font(.sora(31, .semibold))
                                    .foregroundStyle(.white)
                                    .tvGutter()
                                    .accessibilityAddTraits(.isHeader)
                            }
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                                ForEach(section.genres) { genre in
                                    tile(genre, kind: section.kind)
                                }
                            }
                            .tvGutter()
                        }
                        .focusSection()
                    }
                }
            }
            .padding(.bottom, 80)
        }
        .scrollClipDisabled()
        .background(Brand.background.ignoresSafeArea())
        .task { await load() }
    }

    private func tile(_ genre: Genre, kind: LibraryKind) -> some View {
        NavigationLink(value: Route.library(kind, genre: genre.name)) {
            ZStack(alignment: .bottomLeading) {
                ArtworkView(url: model.api.imageURL(genre.backdropUrl, width: ImageWidth.thumb), aspectRatio: 16.0 / 9.0,
                            cornerRadius: 16, placeholderSymbol: "film.stack")
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 4) {
                    Text(genre.name)
                        .font(.sora(30, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let count = genre.count, count > 0 {
                        Text(count == 1 ? "1 tittel" : "\(count) titler")
                            .font(.plexMono(17, medium: true))
                            .foregroundStyle(Brand.goldLight)
                    }
                }
                .padding(20)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.card)
        .accessibilityLabel(genre.name)
    }

    private func load() async {
        let kinds: [LibraryKind] = kind.map { [$0] } ?? [.movies, .shows]
        var result: [GenreSection] = []
        for k in kinds {
            let genres = (try? await model.api.genres(type: k.itemType)) ?? []
            result.append(GenreSection(kind: k, genres: genres.sorted { ($0.count ?? 0) > ($1.count ?? 0) }))
        }
        sections = result
        loaded = true
    }
}
#endif
