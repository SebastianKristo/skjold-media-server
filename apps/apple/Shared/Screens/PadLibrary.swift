#if !os(tvOS)
import SwiftUI

// Biblioteksidene Filmer og Serier som Plex på iPad (eierens ønske 1.12.2026): toppfelt med tittel og servernavn
// midtstilt, fanene «Anbefalt / Bla gjennom / Kategorier» og radene, rutenettet og sjangerflisene under.
// Målene er tatt med PIL fra eierens skjermbilder av Plex på samme iPad (2420 × 1668 px = 1210 × 834 pt).
// Bare oppsett, mål og farger er tatt med – ingen logoer, navn eller grafikk.
//
// Siden følger safe area og vet ikke hvor fanelinjen står (systemets fanelinje øverst fra 3.12.2026).

// MARK: - Fanene

enum LibraryTab: String, CaseIterable, Identifiable {
    case recommended, browse, categories

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommended: "Anbefalt"
        case .browse: "Bla gjennom"
        case .categories: "Kategorier"
        }
    }

    /// Navnet i testkroken (`-SkjoldOpen library:shows:bla`).
    init(launchName: String) {
        switch launchName {
        case "bla", "browse": self = .browse
        case "kategorier", "categories": self = .categories
        default: self = .recommended
        }
    }
}

// MARK: - Sjangerflisene (iPad og iPhone)

/// En flis i «Kategorier»: sjangerens dempede farge over et svakt bakgrunnsbilde og navnet midt på. Uten bilde er flisen
/// nesten svart med bare teksten, som hos Plex.
struct GenreTile: View {
    @Environment(AppModel.self) private var model
    let genre: Genre
    var height: CGFloat = 88
    var radius: CGFloat = 7
    var fontSize: CGFloat = 13.5

    /// Plex: flisene uten bilde er (10, 10, 10).
    static let plain = Color(white: 10 / 255)

    var body: some View {
        ZStack {
            if genre.backdropUrl != nil {
                GenreTile.color(for: genre)
                // Bildet skimtes så vidt (Plex: standardavvik 2–7 i flisene): gråtoner i myk-lys-blanding beholder fargen
                RemoteImage(url: model.api.imageURL(genre.backdropUrl, width: ImageWidth.thumb), contentMode: .fill, placeholderSymbol: nil)
                    .saturation(0)
                    .opacity(0.45)
                    .blendMode(.softLight)
                    .allowsHitTesting(false)
            } else {
                GenreTile.plain
            }
            Text(genre.name)
                .font(.system(size: fontSize, weight: .regular))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(genre.count.map { "\(genre.name), \($0) titler" } ?? genre.name)
        .accessibilityAddTraits(.isButton)
    }

    /// Serverens farge, ellers en fast farge fra navnet (eldre servere).
    static func color(for genre: Genre) -> Color {
        if let color = Color(hexString: genre.color) { return color }
        let fallback = ["#386270", "#723E6C", "#446835", "#7D5D2E", "#31405D", "#764530", "#705F42", "#75463E", "#393A6C", "#652D21", "#2B4938", "#53243D"]
        var hash: UInt32 = 0
        for scalar in genre.name.lowercased().unicodeScalars { hash = hash &* 31 &+ scalar.value }
        return Color(hexString: fallback[Int(hash % UInt32(fallback.count))]) ?? plain
    }

    /// Plex-rekkefølgen: sjangrene med bilde alfabetisk, deretter de uten bilde alfabetisk.
    static func sorted(_ genres: [Genre]) -> [Genre] {
        genres.sorted { a, b in
            let ia = a.backdropUrl != nil, ib = b.backdropUrl != nil
            if ia != ib { return ia }
            return a.name.localizedCompare(b.name) == .orderedAscending
        }
    }
}

/// «1 sesong» / «3 sesonger» under seriene, året under filmene.
enum LibraryCardText {
    static func subtitle(_ item: ItemSummary) -> String? {
        if item.type == .show, let seasons = item.childCount, seasons > 0 {
            return seasons == 1 ? "1 sesong" : "\(seasons) sesonger"
        }
        return nil
    }
}

/// «Se alle» fra en rad: spørrestrengen fra serveren («?tab=library&sort=added&order=desc&genre=Drama») som ItemQuery.
enum LibrarySeeAll {
    static func query(_ seeAll: String, kind: LibraryKind) -> ItemQuery {
        var query = ItemQuery()
        query.types = [kind.itemType]
        let items = URLComponents(string: "x:///" + seeAll)?.queryItems ?? []
        var order: String?
        for item in items {
            switch item.name {
            case "sort": if let value = item.value, let sort = ItemSort(rawValue: value) { query.sort = sort }
            case "order": order = item.value
            case "genre": query.genre = item.value
            case "unplayed": query.unplayedOnly = item.value == "1"
            case "favorite": query.favoritesOnly = item.value == "1"
            default: break
            }
        }
        query.ascending = order.map { $0 == "asc" } ?? query.sort.defaultAscending
        return query
    }
}
#endif

#if os(iOS)

// MARK: - Testkroken

/// Biblioteksiden testkroken skal åpne (fane og rad). Leses én gang av siden for riktig type.
@MainActor
enum PadLibraryLaunch {
    static var pending: (shows: Bool, tab: String, row: String?)?

    static func take(_ kind: LibraryKind) -> (tab: LibraryTab, row: String?)? {
        guard let p = pending, p.shows == (kind == .shows) else { return nil }
        pending = nil
        return (LibraryTab(launchName: p.tab), p.row)
    }
}

// MARK: - Mål

/// Plex-målene for biblioteksiden (pt).
enum PadLibraryMetrics {
    /// Toppfeltet under statuslinjen: kanten der innholdet ruller inn under står 89,5 fra skjermkanten.
    static let barHeight: CGFloat = 65.5
    /// Tittelens øverste kant i feltet (versalene starter 41 fra skjermkanten).
    static let titleTop: CGFloat = 11.8
    /// Til venstre for tittelen (‹ slutter 68,5 fra kanten); tittelen står midt mellom dette og ikonene til høyre.
    static let leading: CGFloat = 67
    /// Plassen ikonene til høyre tar (søk, Cast, favoritter og profilbildet).
    static let trailing: CGFloat = 225
    /// «Anbefalt / Bla gjennom / Kategorier»: 8,5 under Plex-hodet (åpnet fra en annen side); på fanen selv står
    /// kapselen 98 fra skjermkanten, rett under raden med fanelinjen (systemet gir innholdet plass ned til 94).
    static let tabsTop: CGFloat = 8.5
    static let rootTabsTop: CGFloat = 4
    static let tabHeight: CGFloat = 37.5
    /// Fra fanene til første radoverskrift (versalene 191,5 ned), til filterpillene og til flisene (184 ned). Justert mot
    /// simulatorbildene 1.12.2026.
    static let firstHeader: CGFloat = 53
    static let gridTop: CGFloat = 48.5
    static let categoriesTop: CGFloat = 48.5
    /// Mellom radene i «Anbefalt» og fra overskriften til plakatene.
    static let rowSpacing: CGFloat = 36
    static let headerToPosters: CGFloat = 16
    /// Filterpillene: 28 høye, 8 mellom, 16 ned til plakatene.
    static let pillHeight: CGFloat = 28
    static let pillsToGrid: CGFloat = 16
    /// Sjangerflisene: 157 × 88, 28 mellom kolonnene og 4 mellom radene.
    static let tileHeight: CGFloat = 88
    static let tileRowSpacing: CGFloat = 4
}

// MARK: - Siden

/// Filmer eller Serier på iPad. Som fane (rot) under appens navigasjonsrad; åpnet fra en sjangerflis (`genre`) med Plex-hodet
/// (‹, tittel og servernavn midtstilt) og bare rutenettet.
struct PadLibraryView: View {
    @Environment(AppModel.self) private var model
    let kind: LibraryKind
    var genre: String?
    var pushed = false

    @State private var tab: LibraryTab = .recommended
    @State private var sheet: PhoneSheet?
    @State private var scrollTarget: String?

    var body: some View {
        let page = ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if genre == nil {
                        PadLibraryTabs(selection: $tab)
                            .padding(.leading, PhoneMetrics.gutter)
                            .padding(.top, pushed ? PadLibraryMetrics.tabsTop : PadLibraryMetrics.rootTabsTop)
                    }
                    content
                }
                .padding(.bottom, 40)
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(nil) { proxy.scrollTo(target, anchor: .top) }
            }
        }
        .background { PhoneCanvas() }
        .onAppear {
            if let launch = PadLibraryLaunch.take(kind) {
                tab = launch.tab
                if let row = launch.row {
                    Task {
                        try? await Task.sleep(for: .milliseconds(1500))
                        scrollTarget = row
                    }
                }
            }
        }
        if pushed {
            // Åpnet fra en annen side (sjangerflisene): Plex-hodet med ‹ og tittelen og servernavnet midtstilt
            AnyView(
                page
                    .toolbar(.hidden, for: .navigationBar)
                    // Fanelinjen øverst skjules på sider lenger inn (som detaljsiden), ellers ligger den over hodet
                    .toolbar(.hidden, for: .tabBar)
                    .modifier(PadLibraryBar {
                        PadLibraryHeader(title: genre ?? kind.title, showsBack: true, sheet: $sheet)
                    })
                    .modifier(PhoneSheetHost(sheet: $sheet))
            )
        } else {
            // Fanen selv: appens felles navigasjonsrad (PadTabChrome – logoen og ikonene ved systemets fanelinje), som på
            // Hjem. Siden følger safe area og vet ikke hvor fanelinjen står.
            AnyView(page.modifier(PadHardScrollEdge()))
        }
    }

    /// AnyView i grensen mellom de store delene (dype generiske typer har krasjet demangleren på iPad).
    private var content: AnyView {
        if let genre {
            return AnyView(PadLibraryBrowse(kind: kind, genre: genre).padding(.top, PadLibraryMetrics.tabsTop + 8))
        }
        switch tab {
        case .recommended:
            return AnyView(PadLibraryRecommended(kind: kind).id("\(kind.rawValue)-anbefalt"))
        case .browse:
            return AnyView(PadLibraryBrowse(kind: kind, genre: nil).id("\(kind.rawValue)-bla").padding(.top, PadLibraryMetrics.gridTop))
        case .categories:
            return AnyView(PadLibraryCategories(kind: kind).id("\(kind.rawValue)-kategorier").padding(.top, PadLibraryMetrics.categoriesTop))
        }
    }
}

/// Hard rullekant under navigasjonsraden (iPadOS 26), som hos Plex: innholdet blir uskarpt under raden.
private struct PadHardScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            content
        }
    }
}

/// Toppfeltet som en bar over innholdet: på iPadOS 26 med systemets harde rullekant (innholdet blir uskarpt under
/// feltet, som hos Plex), ellers et vanlig innfelt område med materiale.
private struct PadLibraryBar<Bar: View>: ViewModifier {
    let bar: Bar

    init(@ViewBuilder bar: () -> Bar) {
        self.bar = bar()
    }

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .scrollEdgeEffectStyle(.hard, for: .top)
                .safeAreaBar(edge: .top, spacing: 0) { bar }
        } else {
            content.safeAreaInset(edge: .top, spacing: 0) { bar }
        }
    }
}

/// ‹ (bare når siden er åpnet fra en annen), tittelen og servernavnet midt mellom ‹ og ikonene, og ikonene til høyre.
private struct PadLibraryHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    let showsBack: Bool
    @Binding var sheet: PhoneSheet?

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                if showsBack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .skjoldPlainButton()
                    .accessibilityLabel("Tilbake")
                    // ‹ midt på 63,75 fra kanten og 57 ned (33 ned i feltet)
                    .padding(.leading, 41.75)
                    .offset(y: 0.5)
                }
            }
            .frame(width: PadLibraryMetrics.leading, alignment: .leading)
            VStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if let server = model.serverInfo?.name, !server.isEmpty {
                    Text(server)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }
            }
            .padding(.top, PadLibraryMetrics.titleTop)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Color.clear.frame(width: PadLibraryMetrics.trailing)
        }
        .frame(height: PadLibraryMetrics.barHeight)
        .overlay(alignment: .trailing) {
            // PhoneHeaderActions er målt i navigasjonslinjen, som har 24 pt marg til høyre
            PhoneHeaderActions(sheet: $sheet, part: .padRow)
                .padding(.trailing, 24)
                .offset(y: -0.5)
        }
    }
}

/// «Anbefalt / Bla gjennom / Kategorier»: tekst 16 pt halvfet, den valgte i en tynn kapsel (37,5 høy, 16 inn, 5 mellom).
private struct PadLibraryTabs: View {
    @Binding var selection: LibraryTab

    var body: some View {
        GlassGroup(spacing: 5) {
            HStack(spacing: 5) {
                ForEach(LibraryTab.allCases) { option in
                    let selected = option == selection
                    Button { selection = option } label: {
                        Text(option.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white.opacity(selected ? 1 : 0.83))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 16)
                            .frame(height: PadLibraryMetrics.tabHeight)
                            .background {
                                if selected {
                                    Capsule().strokeBorder(Color.white.opacity(0.3), lineWidth: 1)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .skjoldPlainButton()
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - Anbefalt

private struct PadLibraryRecommended: View {
    @Environment(AppModel.self) private var model
    let kind: LibraryKind

    @State private var rows: [LibraryRow] = []
    @State private var recentEntries: [RecentEntry] = []
    @State private var loaded = false
    @State private var errorMessage: String?
    @State private var seeAllRecent: PadSeeAllKind?
    @State private var seeAllRow: PadRowSheetContent?
    /// Når radene sist ble lastet (LoadStamp): ingen ny lasting når man kommer tilbake fra en underside.
    @State private var stamp = LoadStamp()

    var body: some View {
        VStack(alignment: .leading, spacing: PadLibraryMetrics.rowSpacing) {
            if let errorMessage, rows.isEmpty {
                ErrorStateView(message: errorMessage) { Task { await load() } }
                    .frame(maxWidth: .infinity)
            } else if !loaded {
                LoadingView().frame(height: 320)
            } else if rows.isEmpty {
                ContentUnavailableView(kind == .movies ? "Ingen filmer ennå" : "Ingen serier ennå",
                                       systemImage: kind == .movies ? "film" : "tv",
                                       description: Text("Titlene dukker opp her når de legges til på serveren."))
                    .frame(maxWidth: .infinity)
            } else {
                ForEach(rows) { row in
                    AnyView(rowView(row)).id(row.key)
                }
            }
        }
        .padding(.top, PadLibraryMetrics.firstHeader)
        .fullScreenCover(item: $seeAllRecent) { kind in
            PadSeeAllSheet(kind: kind).environment(model)
        }
        .fullScreenCover(item: $seeAllRow) { content in
            PadRowSheet(content: content).environment(model)
        }
        .task(id: model.libraryVersion) {
            guard !stamp.isFresh(model.libraryVersion) else { return }
            await load()
        }
    }

    @ViewBuilder
    private func rowView(_ row: LibraryRow) -> some View {
        if row.key == "added", kind == .shows, !recentEntries.isEmpty {
            // Som på Hjem: de nyeste episodene samlet per sesong («S2 • E8» / «Sesong 3»)
            let lines = Dictionary(recentEntries.map { ($0.item.id, $0.line1) }, uniquingKeysWith: { first, _ in first })
            PadRow(title: row.title, action: { seeAllRecent = .shows }, items: recentEntries.prefix(24).map(\.item),
                   cardSubtitle: { lines[$0.id] ?? nil }, headerSpacing: PadLibraryMetrics.headerToPosters)
        } else {
            PadRow(title: row.title, action: { open(row) }, items: row.items,
                   cardSubtitle: { LibraryCardText.subtitle($0) }, headerSpacing: PadLibraryMetrics.headerToPosters)
                .environment(\.itemRowKey, row.key)
        }
    }

    private func open(_ row: LibraryRow) {
        if row.key == "added" {
            seeAllRecent = kind == .shows ? .shows : .movies
        } else if let seeAll = row.seeAll {
            seeAllRow = PadRowSheetContent(title: row.title, kind: kind, query: LibrarySeeAll.query(seeAll, kind: kind), items: row.items)
        } else {
            seeAllRow = PadRowSheetContent(title: row.title, kind: kind, query: nil, items: row.items)
        }
    }

    private func load() async {
        let api = model.api
        let version = model.libraryVersion
        async let rowList = api.libraryRows(type: kind.itemType)
        async let recent = Self.recentShows(api, kind: kind)
        var ok = false
        do {
            rows = try await rowList
            errorMessage = nil
            ok = true
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        recentEntries = await recent
        loaded = true
        if ok { stamp.mark(version) }
    }

    private static func recentShows(_ api: APIClient, kind: LibraryKind) async -> [RecentEntry] {
        guard kind == .shows else { return [] }
        return (try? await RecentlyAdded.shows(api, episodes: 150)) ?? []
    }
}

/// Innholdet i «Se alle»-arket fra en rad: radens elementer, eller en spørring som henter hele listen.
struct PadRowSheetContent: Identifiable {
    let title: String
    let kind: LibraryKind
    let query: ItemQuery?
    let items: [ItemSummary]
    var id: String { title }
}

/// «Se alle» som fullskjermsark: ✕, tittelen midtstilt og plakatene i rutenettet (samme som «Nylig lagt til»-arket).
struct PadRowSheet: View {
    @Environment(\.dismiss) private var dismiss
    let content: PadRowSheetContent

    var body: some View {
        TabRoot {
            PadRowSheetGrid(content: content)
                .navigationTitle(content.title)
                .navigationBarTitleDisplayMode(.inline)
                .padScrolledTitle(content.title, visible: true)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { PadCloseButton { dismiss() } }
                }
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct PadRowSheetGrid: View {
    @Environment(AppModel.self) private var model
    let content: PadRowSheetContent
    @State private var items: [ItemSummary] = []
    @State private var total = 0
    @State private var loadingMore = false

    var body: some View {
        ScrollView {
            LazyVGrid(columns: PadGrid.columns, alignment: .leading, spacing: PadGrid.rowSpacing) {
                ForEach(items) { item in
                    PadPosterCard(item: item, subtitle: LibraryCardText.subtitle(item))
                        .onAppear {
                            if GridPaging.isNearEnd(item, in: items) { Task { await loadMore() } }
                            GridPaging.prefetchPosters(after: item, in: items, api: model.api)
                        }
                }
            }
            .padding(.horizontal, PhoneMetrics.gutter)
            .padding(.top, PadGrid.top)
            .padding(.bottom, 40)
        }
        .background { PhoneCanvas() }
        .task {
            // `.task` kjører igjen når arket vises etter en underside: start bare fra radens elementer første gang,
            // ellers ville rutenettet hoppet tilbake til toppen.
            guard total == 0 else { return }
            items = content.items
            await loadMore()
        }
    }

    private func loadMore() async {
        guard var query = content.query, !loadingMore else { return }
        if total > 0, items.count >= total { return }
        loadingMore = true
        defer { loadingMore = false }
        query.limit = 60
        query.offset = total == 0 ? 0 : items.count
        guard let page = try? await model.api.items(query) else { return }
        if total == 0 {
            items = page.items
        } else {
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
        }
        total = max(page.total, 1)
    }
}

// MARK: - Bla gjennom

/// Filterpillene («Serier», «Alle», «Tittel», ⋮), antallet til høyre og rutenettet (157 brede plakater, 6 kolonner).
private struct PadLibraryBrowse: View {
    @Environment(AppModel.self) private var model
    let kind: LibraryKind
    let genre: String?

    private enum Filter: Hashable {
        case all, unplayed, favorites, genre(String)

        var title: String {
            switch self {
            case .all: "Alle"
            case .unplayed: "Usette"
            case .favorites: "Favoritter"
            case .genre(let name): name
            }
        }
    }

    @State private var episodes = false
    @State private var filter: Filter = .all
    @State private var sort: ItemSort = .title
    @State private var ascending = true
    @State private var genres: [Genre] = []
    @State private var items: [ItemSummary] = []
    @State private var total = 0
    @State private var isLoading = false
    @State private var loaded = false
    /// Når rutenettet sist ble lastet, og for hvilket filter (LoadStamp): tilbake fra en underside beholder listen
    /// (og alle sidene som alt er hentet) i stedet for å starte på side 1 igjen.
    @State private var stamp = LoadStamp()

    private var key: String { "\(episodes)-\(filter.title)-\(sort.rawValue)-\(ascending)-\(model.libraryVersion)" }

    var body: some View {
        VStack(alignment: .leading, spacing: PadLibraryMetrics.pillsToGrid) {
            AnyView(pills)
            AnyView(grid)
        }
        .onChange(of: sort) { _, value in ascending = value.defaultAscending }
        .task(id: key) {
            guard !stamp.isFresh(model.libraryVersion, key: key) else { return }
            await reload()
        }
        .task { await loadGenres() }
    }

    private var pills: some View {
        HStack(spacing: 8) {
            GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    Menu {
                        Picker("Vis", selection: $episodes) {
                            Text(kind.title).tag(false)
                            if kind == .shows { Text("Episoder").tag(true) }
                        }
                    } label: {
                        PadPill(title: episodes ? "Episoder" : kind.title, systemImage: nil)
                    }
                    .skjoldPlainButton()
                    .accessibilityLabel("Vis \(episodes ? "episoder" : kind.title.lowercased())")
                    if genre == nil {
                        Menu {
                            Picker("Filter", selection: $filter) {
                                Text("Alle").tag(Filter.all)
                                Text("Usette").tag(Filter.unplayed)
                                Text("Favoritter").tag(Filter.favorites)
                            }
                            if !genres.isEmpty {
                                Menu("Sjanger") {
                                    Picker("Sjanger", selection: $filter) {
                                        ForEach(genres) { Text($0.name).tag(Filter.genre($0.name)) }
                                    }
                                }
                            }
                        } label: {
                            PadPill(title: filter.title, systemImage: "line.3.horizontal.decrease")
                        }
                        .skjoldPlainButton()
                        .accessibilityLabel("Filter: \(filter.title)")
                    }
                    Menu {
                        Picker("Sorter etter", selection: $sort) {
                            ForEach(ItemSort.allCases) { Text($0.label).tag($0) }
                        }
                        Picker("Rekkefølge", selection: $ascending) {
                            Text("Stigende").tag(true)
                            Text("Synkende").tag(false)
                        }
                    } label: {
                        PadPill(title: sort.label, systemImage: "arrow.down.to.line.compact")
                    }
                    .skjoldPlainButton()
                    .accessibilityLabel("Sorter: \(sort.label)")
                    Menu {
                        Button { Task { await reload() } } label: { Label("Oppdater", systemImage: "arrow.clockwise") }
                        LibraryScanMenuItems(kind: kind)
                    } label: {
                        Image(systemName: "ellipsis")
                            .rotationEffect(.degrees(90))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: PadLibraryMetrics.pillHeight, height: PadLibraryMetrics.pillHeight)
                            .skjoldGlass(.clear, in: Circle(), tint: Color.white.opacity(0.10), interactive: true)
                    }
                    .skjoldPlainButton()
                    .accessibilityLabel("Flere valg")
                }
            }
            Spacer(minLength: 12)
            if total > 0 {
                // Antallet i en mørk kapsel, 57 fra høyre kant
                Text("\(total)")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 36, minHeight: PadLibraryMetrics.pillHeight)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .accessibilityLabel(total == 1 ? "1 tittel" : "\(total) titler")
            }
        }
        .padding(.leading, PhoneMetrics.gutter + 8)
        .padding(.trailing, 57)
    }

    @ViewBuilder
    private var grid: some View {
        if loaded && items.isEmpty {
            ContentUnavailableView("Ingen treff", systemImage: kind == .movies ? "film" : "tv",
                                   description: Text("Prøv et annet filter."))
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else if !loaded {
            LoadingView().frame(height: 320)
        } else {
            LazyVGrid(columns: PadGrid.columns, alignment: .leading, spacing: PadGrid.rowSpacing) {
                ForEach(items) { item in
                    PadPosterCard(item: item, subtitle: LibraryCardText.subtitle(item))
                        .onAppear {
                            if GridPaging.isNearEnd(item, in: items) { Task { await loadMore() } }
                            GridPaging.prefetchPosters(after: item, in: items, api: model.api)
                        }
                }
            }
            .padding(.horizontal, PhoneMetrics.gutter)
        }
    }

    private func query(offset: Int) -> ItemQuery {
        var q = ItemQuery()
        q.types = [episodes ? "episode" : kind.itemType]
        q.sort = sort
        q.ascending = ascending
        q.genre = genre
        switch filter {
        case .all: break
        case .unplayed: q.unplayedOnly = true
        case .favorites: q.favoritesOnly = true
        case .genre(let name): q.genre = name
        }
        q.limit = 60
        q.offset = offset
        return q
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        let version = model.libraryVersion
        let loadKey = key
        do {
            let page = try await model.api.items(query(offset: 0))
            items = page.items
            total = page.total
            stamp.mark(version, key: loadKey)
        } catch is CancellationError {
            return
        } catch {
            items = []
            total = 0
        }
        loaded = true
    }

    private func loadMore() async {
        guard !isLoading, items.count < total else { return }
        isLoading = true
        defer { isLoading = false }
        if let page = try? await model.api.items(query(offset: items.count)) {
            let known = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !known.contains($0.id) })
            total = page.total
        }
    }

    private func loadGenres() async {
        guard genre == nil, genres.isEmpty else { return }
        genres = ((try? await model.api.genres(type: kind.itemType)) ?? [])
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
}

/// En filterpille: 28 høy, tekst 13,5 pt halvfet, valgfritt ikon foran, i lyst glass (Plex: grå 60 over 38).
private struct PadPill: View {
    let title: String
    let systemImage: String?

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
            }
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(.white)
        // Plex: 16,5 inn til teksten, 13 inn til ikonet (og 12,5 etter teksten i pillene med ikon)
        .padding(.leading, systemImage == nil ? 16.5 : 13)
        .padding(.trailing, systemImage == nil ? 16.5 : 12.5)
        .frame(height: PadLibraryMetrics.pillHeight)
        .contentShape(Capsule())
        .skjoldGlass(.clear, in: Capsule(), tint: Color.white.opacity(0.10), interactive: true)
    }
}

// MARK: - Kategorier

/// Sjangrene som fargede fliser (157 × 88) i seks kolonner; et trykk åpner rutenettet for sjangeren.
private struct PadLibraryCategories: View {
    @Environment(AppModel.self) private var model
    let kind: LibraryKind
    @State private var genres: [Genre] = []
    @State private var loaded = false
    /// Når sjangrene sist ble hentet (LoadStamp): ingen ny lasting når man kommer tilbake fra et rutenett.
    @State private var stamp = LoadStamp()

    private let columns = [GridItem(.adaptive(minimum: 157, maximum: 157), spacing: 28, alignment: .top)]

    var body: some View {
        Group {
            if loaded && genres.isEmpty {
                ContentUnavailableView("Ingen kategorier", systemImage: "square.grid.2x2",
                                       description: Text("Sjangrene dukker opp når titlene har fått metadata."))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
            } else if !loaded {
                LoadingView().frame(height: 320)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: PadLibraryMetrics.tileRowSpacing) {
                    ForEach(genres) { genre in
                        NavigationLink(value: Route.library(kind, genre: genre.name)) {
                            GenreTile(genre: genre, height: PadLibraryMetrics.tileHeight)
                        }
                        .skjoldCardPress()
                    }
                }
                .padding(.horizontal, PhoneMetrics.gutter)
            }
        }
        .task(id: model.libraryVersion) {
            let version = model.libraryVersion
            guard !stamp.isFresh(version) else { return }
            if let list = try? await model.api.genres(type: kind.itemType) {
                genres = GenreTile.sorted(list)
                stamp.mark(version)
            } else if !Task.isCancelled {
                genres = []
            }
            loaded = true
        }
    }
}
#endif
