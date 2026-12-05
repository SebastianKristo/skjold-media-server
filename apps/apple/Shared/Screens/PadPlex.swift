#if os(iOS)
import SwiftUI

// iPad som Plex (eierens ønske 1.12.2026): «Se alle»-arket, søkearket og fargebakgrunnen på detaljsiden.
// Målene er tatt med PIL fra eierens skjermbilder av Plex på samme iPad (2420 × 1668 px = 1210 × 834 pt).
// Fanene står fortsatt øverst (RegularTabs); Plex har dem nederst.

// MARK: - Fargebakgrunnen på detaljsiden

/// Fargefeltet (ArtworkTint.field) og paletten det er laget av. Lik når paletten er lik.
struct TintField: Equatable {
    let palette: CornerPalette
    let image: CGImage

    static func == (lhs: TintField, rhs: TintField) -> Bool { lhs.palette == rhs.palette }
}

/// Den faste bakgrunnen bak hele detaljsiden: fargefeltet strukket over skjermen. Det ruller ikke med innholdet
/// (som hos Plex: bakgrunnsbildet ruller bort, fargen blir liggende). Et nytt felt tones inn over det gamle.
struct PadTintBackground: View {
    let field: TintField?

    var body: some View {
        ZStack {
            // Før fargen er klar: kullsvart som resten av iPad-appen
            Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255)
            if let field {
                Image(decorative: field.image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .id(field.palette)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Hvor langt toppen av detaljsiden er rullet (negativ når den er rullet opp).
struct PadScrollOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    /// Det minste tallet vinner. Søsken uten verdi bidrar med standardverdien 0. Med «siste vinner» overskrev
    /// seksjonene under hodet verdien fra hodet med 0, og navnet øverst kom aldri fram (personsiden, 1.12.2026).
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

// MARK: - Nylig lagt til (Plex-gruppering)

/// Ett kort i «Nylig lagt til»: en episode («S2 • E8» + episodetittelen), en hel sesong («Sesong 3») eller en film
/// (datoen den ble lagt til).
struct RecentEntry: Identifiable, Hashable {
    var item: ItemSummary
    var line1: String?
    var line2: String?
    var id: String { item.id }
}

enum RecentlyAdded {
    /// Seriene som hos Plex: de nyeste episodene (`/api/items?type=episode&sort=added&order=desc`), samlet per sesong.
    /// Episoder i samme sesong som ble lagt til innen et døgn fra hverandre blir ett kort («Sesong 3», med antallet
    /// usette i hjørnet); en enkelt episode blir et episodekort («S2 • E8» og episodetittelen). Plakaten er sesongens.
    static func shows(_ api: APIClient, episodes limit: Int) async throws -> [RecentEntry] {
        var query = ItemQuery()
        query.types = ["episode"]
        query.sort = .added
        query.ascending = false
        query.limit = limit
        return group(try await api.items(query).items)
    }

    /// Filmene, nyeste først, med datoen de ble lagt til («21. november 2026»).
    static func movies(_ api: APIClient, limit: Int, offset: Int) async throws -> (entries: [RecentEntry], total: Int) {
        var query = ItemQuery()
        query.types = ["movie"]
        query.sort = .added
        query.ascending = false
        query.limit = limit
        query.offset = offset
        let page = try await api.items(query)
        return (page.items.map { RecentEntry(item: $0, line1: Format.date($0.addedAt), line2: nil) }, page.total)
    }

    static func group(_ episodes: [ItemSummary]) -> [RecentEntry] {
        struct Batch {
            var episodes: [ItemSummary]
            var oldest: Date?
        }
        var batches: [Batch] = []
        var open: [String: Int] = [:]
        for episode in episodes {
            let key = episode.seasonId ?? episode.showId ?? episode.id
            let added = date(episode.addedAt)
            if let index = open[key], let oldest = batches[index].oldest, let added, oldest.timeIntervalSince(added) < 86_400 {
                batches[index].episodes.append(episode)
                batches[index].oldest = added
            } else {
                open[key] = batches.count
                batches.append(Batch(episodes: [episode], oldest: added))
            }
        }
        return batches.compactMap { (batch: Batch) -> RecentEntry? in
            guard let first = batch.episodes.first else { return nil }
            if batch.episodes.count == 1 || first.seasonId == nil {
                let code: String? = {
                    guard let s = first.seasonNumber, let e = first.episodeNumber else { return nil }
                    if let end = first.episodeEnd, end > e { return "S\(s) • E\(e)–\(end)" }
                    return "S\(s) • E\(e)"
                }()
                return RecentEntry(item: first, line1: code, line2: first.title.isEmpty ? nil : first.title)
            }
            var season = first
            season.id = first.seasonId ?? first.id
            season.type = .season
            season.title = first.showTitle ?? first.title
            season.episodeNumber = nil
            season.episodeEnd = nil
            let unplayed = batch.episodes.filter { !$0.userData.played }.count
            season.unplayedCount = unplayed
            season.userData.played = unplayed == 0
            season.userData.position = 0
            season.userData.progress = 0
            return RecentEntry(item: season, line1: first.seasonNumber.map { "Sesong \($0)" }, line2: nil)
        }
    }

    private static func date(_ iso: String?) -> Date? {
        guard let iso else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }
}

// MARK: - «Se alle»-arket

enum PadSeeAllKind: String, Identifiable {
    case shows, movies
    var id: String { rawValue }
    var title: String { self == .shows ? "Nylig lagt til i Serier" : "Nylig lagt til i Filmer" }
}

/// Rund ✕ oppe til venstre i fullskjermsarkene (glass i verktøylinjen på iPadOS 26).
struct PadCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
        }
        .tint(.white)
        .accessibilityLabel("Lukk")
    }
}

/// Tilbake på iPad-detaljsiden (Plex): hvit ‹ i den runde glassknappen i verktøylinjen (44 pt), ikke appens gullfarge.
struct PadBackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
        }
        .tint(.white)
        .accessibilityLabel("Tilbake")
    }
}

/// Rutenettet i arkene: plakatene er 157 brede med 28 mellom kolonnene og 17 mellom radene, venstrestilt med marg 48
/// (6 kolonner på en iPad på tvers, som hos Plex).
enum PadGrid {
    static let columns = [GridItem(.adaptive(minimum: 157, maximum: 157), spacing: 28, alignment: .top)]
    static let rowSpacing: CGFloat = 17
    /// Plakatene starter 102 fra toppen av skjermen: 16 under navigasjonslinjen (målt i simulatoren: arket har en
    /// høyere navigasjonslinje enn 74).
    static let top: CGFloat = 16
}

/// «Nylig lagt til i Serier/Filmer» som fullskjermsark: rund ✕, tittelen midtstilt og plakatene i et rutenett.
/// Serier: tittel, «S2 • E8» og episodetittelen (eller «Sesong 3»); filmer: tittel og datoen den ble lagt til.
struct PadSeeAllSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let kind: PadSeeAllKind

    var body: some View {
        TabRoot {
            PadSeeAllGrid(kind: kind)
                .navigationTitle(kind.title)
                .navigationBarTitleDisplayMode(.inline)
                // Plex: tittelen 16 pt halvfet midt i toppen (systemets er 17)
                .padScrolledTitle(kind.title, visible: true)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { PadCloseButton { dismiss() } }
                }
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct PadSeeAllGrid: View {
    @Environment(AppModel.self) private var model
    let kind: PadSeeAllKind

    @State private var entries: [RecentEntry] = []
    @State private var total = 0
    @State private var loaded = false
    @State private var loadingMore = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if let errorMessage, entries.isEmpty {
                ErrorStateView(message: errorMessage) { Task { await load() } }
                    .padding(.top, 80)
            } else if !loaded {
                LoadingView().frame(height: 320)
            } else if entries.isEmpty {
                ContentUnavailableView("Ingenting her ennå", systemImage: kind == .shows ? "tv" : "film",
                                       description: Text("Nye titler dukker opp her når de legges til på serveren."))
                    .padding(.top, 80)
            } else {
                LazyVGrid(columns: PadGrid.columns, alignment: .leading, spacing: PadGrid.rowSpacing) {
                    ForEach(entries) { entry in
                        PadPosterCard(item: entry.item, subtitle: entry.line1, detail: entry.line2)
                            .onAppear {
                                if kind == .movies, entry.id == entries.last?.id { Task { await loadMore() } }
                            }
                    }
                }
                .padding(.horizontal, PhoneMetrics.gutter)
                .padding(.top, PadGrid.top)
                .padding(.bottom, 40)
            }
        }
        .background { PhoneCanvas() }
        .task(id: model.libraryVersion) { await load() }
    }

    private func load() async {
        do {
            switch kind {
            case .shows:
                entries = try await RecentlyAdded.shows(model.api, episodes: 400)
            case .movies:
                let page = try await RecentlyAdded.movies(model.api, limit: 60, offset: 0)
                entries = page.entries
                total = page.total
            }
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        loaded = true
    }

    private func loadMore() async {
        guard kind == .movies, !loadingMore, entries.count < total else { return }
        loadingMore = true
        defer { loadingMore = false }
        if let page = try? await RecentlyAdded.movies(model.api, limit: 60, offset: entries.count) {
            let known = Set(entries.map(\.id))
            entries += page.entries.filter { !known.contains($0.id) }
        }
    }
}

// MARK: - Søkearket

enum PadSearchScope: String, CaseIterable, Identifiable {
    case media, people
    var id: String { rawValue }
    var title: String { self == .media ? "Media" : "Personer" }
}

enum PadSearchFilter: String, CaseIterable, Identifiable {
    case all, movies, shows, episodes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "Alt"
        case .movies: "Filmer"
        case .shows: "Serier"
        case .episodes: "Episoder"
        }
    }
}

/// Søk som fullskjermsark (Plex på iPad): ✕ og «Søk» øverst, fanene Media/Personer, søkefeltet i full bredde med
/// filterknapp, «Nylige søk» som brikker med «Slett historikk» i gull, «Populære søk» som plakatrad, og treffene i
/// det samme rutenettet som «Se alle».
struct PadSearchSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TabRoot {
            PadSearchContent()
                .navigationTitle("Søk")
                .navigationBarTitleDisplayMode(.inline)
                .padScrolledTitle("Søk", visible: true)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { PadCloseButton { dismiss() } }
                }
        }
        .environment(\.colorScheme, .dark)
    }
}

/// Søk som fane på iPad (forstørrelsesglasset i systemets fanelinje, `Tab(role: .search)` i PadTabs.swift): det samme
/// innholdet som arket, i fanens egen stakk, så treffene åpnes i søkefanen og ‹ / sveip går tilbake til søket. Den
/// samme raden med logoen og ikonene som de andre fanene (PadTabChrome), uten navigasjonslinje under fanelinjen.
struct PadSearchTab: View {
    var body: some View {
        TabRoot(routeTab: .search) {
            PadSearchContent()
                .navigationTitle("Søk")
                .modifier(PadTabChrome())
        }
        .environment(\.colorScheme, .dark)
    }
}

private enum PadSearchHistory {
    static let key = "pad.search.recent"

    static func decode(_ raw: String) -> [String] {
        (try? JSONDecoder().decode([String].self, from: Data(raw.utf8))) ?? []
    }

    static func encode(_ list: [String]) -> String {
        (try? JSONEncoder().encode(list)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

private struct PadSearchContent: View {
    @Environment(AppModel.self) private var model
    @AppStorage(PadSearchHistory.key) private var recentRaw = ""
    @State private var scope: PadSearchScope = .media
    @State private var filter: PadSearchFilter = .all
    @State private var query = ""
    @State private var results: SearchResults?
    @State private var searching = false
    @State private var errorMessage: String?
    @State private var popular: [ItemSummary] = []
    @FocusState private var focused: Bool

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }
    private var recent: [String] { PadSearchHistory.decode(recentRaw) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PadSearchTabs(scope: $scope)
                    .padding(.horizontal, PhoneMetrics.gutter)
                    .padding(.top, PadGrid.top)
                PadSearchField(text: $query, filter: $filter, focused: $focused) { remember(trimmed) }
                    .padding(.horizontal, PhoneMetrics.gutter)
                    .padding(.top, 16)
                if trimmed.isEmpty {
                    AnyView(suggestions)
                } else {
                    AnyView(resultsView)
                }
            }
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { PhoneCanvas() }
        .task(id: query) { await search() }
        .task { await loadPopular() }
        .onAppear { focused = true }
    }

    // MARK: Forslag (tomt søkefelt)

    /// Plex: «Nylige søk» 36 under feltet (overskriften 40 fra kanten), brikkene 15 under, «Populære søk» 28 under
    /// brikkene og plakatene 7 under overskriften.
    @ViewBuilder
    private var suggestions: some View {
        let history = recent
        VStack(alignment: .leading, spacing: 0) {
            if !history.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Text("Nylige søk")
                        .font(.padHeading)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    Button("Slett historikk") { recentRaw = "" }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PadPlexColor.yellow)
                        .skjoldPlainButton()
                }
                .padding(.leading, 40)
                .padding(.trailing, 42)
                .padding(.top, 36)
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassGroup(spacing: 8.5) {
                        HStack(spacing: 8.5) {
                            ForEach(history, id: \.self) { text in
                                Button { query = text } label: {
                                    Text(text)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                        .frame(height: 25.5)
                                        .skjoldGlass(.clear, in: Capsule(), tint: Color.white.opacity(0.10), interactive: true)
                                }
                                .skjoldPlainButton()
                                .accessibilityLabel("Søk etter \(text)")
                            }
                        }
                        .padding(.horizontal, 40)
                    }
                }
                .scrollClipDisabled()
                .padding(.top, 15)
            }
            if !popular.isEmpty {
                Text("Populære søk")
                    .font(.padHeading)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, 40)
                    .padding(.top, history.isEmpty ? 36 : 28)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 31) {
                        ForEach(popular) { PadPosterCard(item: $0) }
                    }
                    .padding(.horizontal, PhoneMetrics.gutter)
                }
                .scrollClipDisabled()
                .padding(.top, 7)
            }
        }
    }

    // MARK: Treff

    @ViewBuilder
    private var resultsView: some View {
        if let results {
            VStack(alignment: .leading, spacing: 36) {
                switch scope {
                case .media:
                    let sections = mediaSections(results)
                    ForEach(sections, id: \.title) { section in
                        gridSection(section.title) {
                            ForEach(section.items) { item in
                                PadPosterCard(item: item, subtitle: subtitle(for: item))
                            }
                        }
                    }
                    if model.arrEnabled {
                        NotInLibrarySection(query: trimmed) { _ in }
                    }
                    if sections.isEmpty && !searching {
                        ContentUnavailableView.search(text: trimmed).padding(.top, 40)
                    }
                case .people:
                    if results.people.isEmpty {
                        if !searching { ContentUnavailableView.search(text: trimmed).padding(.top, 40) }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135, maximum: 135), spacing: 16, alignment: .top)],
                                  alignment: .leading, spacing: 24) {
                            ForEach(results.people) { person in
                                PadPersonCircle(personId: person.id, name: person.name, role: person.knownFor,
                                                profileUrl: person.profileUrl)
                            }
                        }
                        .padding(.horizontal, PhoneMetrics.gutter)
                    }
                }
            }
            .padding(.top, 36)
        } else if let errorMessage {
            ErrorStateView(message: errorMessage).padding(.top, 60)
        } else {
            LoadingView().frame(height: 240)
        }
    }

    private struct MediaSection {
        let title: String
        let items: [ItemSummary]
    }

    private func mediaSections(_ r: SearchResults) -> [MediaSection] {
        var sections: [MediaSection] = []
        if filter == .all || filter == .movies, !r.movies.isEmpty { sections.append(MediaSection(title: "Filmer", items: r.movies)) }
        if filter == .all || filter == .shows, !r.shows.isEmpty { sections.append(MediaSection(title: "Serier", items: r.shows)) }
        if filter == .all || filter == .episodes, !r.episodes.isEmpty { sections.append(MediaSection(title: "Episoder", items: r.episodes)) }
        return sections
    }

    private func subtitle(for item: ItemSummary) -> String? {
        switch item.type {
        case .episode:
            guard let s = item.seasonNumber, let e = item.episodeNumber else { return item.title }
            return "S\(s) • E\(e)"
        case .show:
            return item.year.map(String.init)
        default:
            return item.year.map(String.init)
        }
    }

    private func gridSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title)
                .font(.padHeading)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, PhoneMetrics.gutter)
            LazyVGrid(columns: PadGrid.columns, alignment: .leading, spacing: PadGrid.rowSpacing) {
                content()
            }
            .padding(.horizontal, PhoneMetrics.gutter)
        }
    }

    // MARK: Lasting

    private func search() async {
        let text = trimmed
        guard !text.isEmpty else {
            results = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        searching = true
        do {
            let found = try await model.api.search(text)
            results = found
            errorMessage = nil
            searching = false
            // Som hos Plex huskes det du har søkt på (også halve ord) når du stopper opp og får treff.
            if !found.isEmpty {
                try? await Task.sleep(for: .milliseconds(1200))
                if !Task.isCancelled { remember(text) }
            }
        } catch is CancellationError {
            searching = false
        } catch {
            searching = false
            errorMessage = error.localizedDescription
            results = nil
        }
    }

    private func remember(_ text: String) {
        guard !text.isEmpty else { return }
        var list = recent
        // Fortsatte du å skrive på det forrige søket, erstattes det («fbi» etter «fb»)
        if let first = list.first, text.lowercased().hasPrefix(first.lowercased()) || first.lowercased().hasPrefix(text.lowercased()) {
            list.removeFirst()
        }
        list.removeAll { $0.caseInsensitiveCompare(text) == .orderedSame }
        list.insert(text, at: 0)
        recentRaw = PadSearchHistory.encode(Array(list.prefix(10)))
    }

    private func loadPopular() async {
        guard popular.isEmpty, let home = try? await model.api.home() else { return }
        let list = home.popular.isEmpty ? PhoneFormat.dedupe(home.recentMovies + home.recentShows) : home.popular
        popular = Array(list.prefix(12))
    }
}

/// «Media» og «Personer»: tekst 15 pt med 22 på hver side, den valgte i en kapsel (37,5 høy).
private struct PadSearchTabs: View {
    @Binding var scope: PadSearchScope

    var body: some View {
        GlassGroup(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(PadSearchScope.allCases) { option in
                    let selected = option == scope
                    Button { scope = option } label: {
                        Text(option.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white.opacity(selected ? 1 : 0.85))
                            .padding(.horizontal, 22)
                            .frame(height: 37.5)
                            .background {
                                if selected {
                                    Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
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

/// Søkefeltet: hvit kapsel i full bredde (39,5 høy), forstørrelsesglass og filterknapp 13 inn fra kantene.
private struct PadSearchField: View {
    @Binding var text: String
    @Binding var filter: PadSearchFilter
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void

    private static let placeholder = Color(red: 81 / 255, green: 83 / 255, blue: 87 / 255)

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Self.placeholder)
                .padding(.leading, 13)
            TextField("", text: $text, prompt: Text("Søk etter titler, personer og mer").foregroundStyle(Self.placeholder))
                .font(.system(size: 15))
                .foregroundStyle(.black)
                .tint(Color(red: 0xB8 / 255, green: 0x85 / 255, blue: 0x2A / 255))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused(focused)
                .onSubmit(onSubmit)
                .padding(.leading, 10)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Self.placeholder)
                        .frame(width: 30, height: 39)
                }
                .skjoldPlainButton()
                .accessibilityLabel("Tøm søket")
            }
            Menu {
                Picker("Vis", selection: $filter) {
                    ForEach(PadSearchFilter.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Image(systemName: filter == .all ? "slider.horizontal.3" : "line.3.horizontal.decrease")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(filter == .all ? Color.black.opacity(0.8) : Color(red: 0xB8 / 255, green: 0x85 / 255, blue: 0x2A / 255))
                    .frame(width: 40, height: 39)
                    .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            .accessibilityLabel("Filter, \(filter.title)")
        }
        .frame(height: 39.5)
        .background(Capsule().fill(Color.white))
    }
}
#endif

#if os(iOS)
extension View {
    /// iPad-detaljsiden: seriens navn midt i toppen (16 pt halvfet) når logoen er rullet bort, som hos Plex.
    @ViewBuilder
    func padScrolledTitle(_ title: String?, visible: Bool) -> some View {
        if let title {
            if #available(iOS 26, *) {
                toolbar {
                    ToolbarItem(placement: .principal) { PadScrolledTitle(title: title, visible: visible) }
                        .sharedBackgroundVisibility(.hidden)
                }
            } else {
                toolbar {
                    ToolbarItem(placement: .principal) { PadScrolledTitle(title: title, visible: visible) }
                }
            }
        } else {
            self
        }
    }
}

private struct PadScrolledTitle: View {
    let title: String
    let visible: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .opacity(visible ? 1 : 0)
            .accessibilityHidden(!visible)
    }
}
#endif
