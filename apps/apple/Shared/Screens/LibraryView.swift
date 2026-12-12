import SwiftUI

/// Poster grid for movies or shows with genre chips, unwatched / favourites filters and sorting.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    let kind: LibraryKind
    /// Åpnet fra en annen side (iPad: ‹ i toppfeltet).
    var pushed = false

    @State private var items: [ItemSummary] = []
    @State private var total = 0
    @State private var genres: [Genre] = []
    @State private var genre: String?
    @State private var sort: ItemSort = .title
    @State private var ascending = true
    @State private var unplayedOnly = false
    @State private var favoritesOnly = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// Når rutenettet sist ble lastet, og for hvilket filter (LoadStamp): tilbake fra en underside beholder listen
    /// (og alle sidene som alt er hentet) i stedet for å starte på side 1 igjen. Dra for å oppdatere laster alltid.
    @State private var stamp = LoadStamp()

    init(kind: LibraryKind, initialGenre: String? = nil, pushed: Bool = false) {
        self.kind = kind
        self.pushed = pushed
        _genre = State(initialValue: initialGenre)
    }

    private struct FilterKey: Hashable {
        var genre: String?
        var sort: ItemSort
        var ascending: Bool
        var unplayed: Bool
        var favorites: Bool
        var version: Int
    }

    private var filterKey: FilterKey {
        FilterKey(genre: genre, sort: sort, ascending: ascending, unplayed: unplayedOnly,
                  favorites: favoritesOnly, version: model.libraryVersion)
    }

    private var columns: [GridItem] {
        #if os(iOS)
        // iPad: samme rutenett som «Se alle»-arket (Plex: 157 pt brede plakater, 28 mellom kolonnene, 17 mellom radene)
        if PhoneMetrics.regular {
            return PadGrid.columns
        }
        #endif
        return [GridItem(.adaptive(minimum: layout.posterWidth, maximum: layout.posterWidth * 1.35), spacing: layout.cardSpacing, alignment: .top)]
    }

    /// Sidemargen: på iOS den samme som resten av appen (PhoneMetrics), så tittel, filtre og plakater står på linje.
    private var gutter: CGFloat {
        #if os(iOS)
        PhoneMetrics.gutter
        #else
        layout.gutter
        #endif
    }

    private var pageTitle: String { genre ?? kind.title }

    var body: some View {
        #if os(iOS)
        // iPad: som Plex – «Anbefalt / Bla gjennom / Kategorier» (PadLibrary.swift). iPhone har LibrariesView.
        if PhoneMetrics.regular {
            AnyView(PadLibraryView(kind: kind, genre: genre, pushed: pushed))
        } else {
            AnyView(standardBody)
        }
        #else
        standardBody
        #endif
    }

    private var standardBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                #if os(iOS)
                // Egen tittel i stedet for systemets store tittel, som står med en annen marg enn innholdet
                Text(pageTitle)
                    .font(.system(size: 34, weight: .bold))
                    .lineLimit(1)
                    .padding(.horizontal, gutter)
                    .accessibilityAddTraits(.isHeader)
                #endif
                filterBar

                if let errorMessage, items.isEmpty {
                    ErrorStateView(message: errorMessage) { Task { await reload() } }
                        .padding(.top, 40)
                } else if items.isEmpty && !isLoading {
                    ContentUnavailableView(emptyTitle, systemImage: kind == .movies ? "film" : "tv",
                                           description: Text("Prøv å endre filtrene."))
                        .padding(.top, 40)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: gridRowSpacing) {
                        StaggeredForEach(items) { item in
                            card(item)
                                .onAppear {
                                    if GridPaging.isNearEnd(item, in: items) { Task { await loadMore() } }
                                    GridPaging.prefetchPosters(after: item, in: items, api: model.api)
                                }
                        }
                    }
                    .padding(.horizontal, gutter)
                    #if os(tvOS)
                    .focusSection()
                    #endif

                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    } else if total > 0 {
                        Text(total == 1 ? "1 tittel" : "\(total) titler")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 24)
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .scrollClipDisabled()
        #if os(iOS)
        .background { PhoneCanvas() }
        #else
        .background(Theme.background.ignoresSafeArea())
        #endif
        .navigationTitle(pageTitle)
        #if os(iOS)
        // Tittelen står i innholdet; sorteringen er første knapp i filterraden (ikke oppe i toppen)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
        }
        #elseif os(macOS)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { sortMenu }
        }
        #endif
        .task { await loadGenres() }
        .task(id: filterKey) {
            guard !stamp.isFresh(model.libraryVersion, key: filterKey) else { return }
            await reload()
        }
        .skjoldRefreshable { await reload() }
    }

    @ViewBuilder
    private func card(_ item: ItemSummary) -> some View {
        #if os(iOS)
        if PhoneMetrics.regular {
            PadPosterCard(item: item)
        } else {
            PosterCard(item: item)
        }
        #else
        PosterCard(item: item)
        #endif
    }

    private var gridRowSpacing: CGFloat {
        #if os(iOS)
        if PhoneMetrics.regular { return PadGrid.rowSpacing }
        #endif
        return layout.cardSpacing * 1.6
    }

    private var emptyTitle: String {
        if unplayedOnly || favoritesOnly || genre != nil { return "Ingen treff" }
        return kind == .movies ? "Ingen filmer ennå" : "Ingen serier ennå"
    }

    // MARK: Filter bar

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                #if os(tvOS)
                sortMenu
                #elseif os(iOS)
                sortChip
                LibraryAdminChip(kind: kind)
                #endif
                FilterChip(title: "Usett", systemImage: "eye.slash", isOn: unplayedOnly) { unplayedOnly.toggle() }
                FilterChip(title: "Favoritter", systemImage: "heart", isOn: favoritesOnly) { favoritesOnly.toggle() }
                if !genres.isEmpty {
                    Divider().frame(height: 22)
                    FilterChip(title: "Alle sjangre", systemImage: nil, isOn: genre == nil) { genre = nil }
                    ForEach(genres) { item in
                        FilterChip(title: item.name, systemImage: nil, isOn: genre == item.name) {
                            genre = (genre == item.name) ? nil : item.name
                        }
                    }
                }
            }
            .padding(.horizontal, gutter)
            #if os(tvOS)
            .padding(.vertical, 20)
            #endif
            }
        }
        .scrollClipDisabled()
        #if os(tvOS)
        .focusSection()
        #endif
    }

    #if os(iOS)
    /// Sorteringen som en brikke først i filterraden, med valgt rekkefølge som tekst («Tittel», «Nylig lagt til» …).
    private var sortChip: some View {
        Menu {
            sortOptions
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                Text(sort.label).lineLimit(1).fixedSize()
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(Color.primary)
            .contentShape(Capsule())
            .skjoldGlass(in: Capsule(), interactive: true)
        }
        .skjoldPlainButton()
        .accessibilityLabel("Sorter: \(sort.label)")
        .onChange(of: sort) { _, newValue in
            ascending = newValue.defaultAscending
        }
    }
    #endif

    @ViewBuilder
    private var sortOptions: some View {
        Picker("Sorter etter", selection: $sort) {
            ForEach(ItemSort.allCases) { option in
                Text(option.label).tag(option)
            }
        }
        Picker("Rekkefølge", selection: $ascending) {
            Text("Stigende").tag(true)
            Text("Synkende").tag(false)
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sorter etter", selection: $sort) {
                ForEach(ItemSort.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            Picker("Rekkefølge", selection: $ascending) {
                Text("Stigende").tag(true)
                Text("Synkende").tag(false)
            }
        } label: {
            Label("Sorter", systemImage: "arrow.up.arrow.down")
        }
        .onChange(of: sort) { _, newValue in
            ascending = newValue.defaultAscending
        }
    }

    // MARK: Loading

    private func query(offset: Int) -> ItemQuery {
        var q = ItemQuery()
        q.types = [kind.itemType]
        q.genre = genre
        q.sort = sort
        q.ascending = ascending
        q.unplayedOnly = unplayedOnly
        q.favoritesOnly = favoritesOnly
        q.limit = 100
        q.offset = offset
        return q
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        let key = filterKey
        do {
            let page = try await model.api.items(query(offset: 0))
            items = page.items
            total = page.total
            errorMessage = nil
            stamp.mark(key.version, key: key)
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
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
        guard genres.isEmpty else { return }
        genres = ((try? await model.api.genres(type: kind.itemType)) ?? [])
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
}

struct FilterChip: View {
    let title: String
    let systemImage: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: isOn ? systemImage + ".fill" : systemImage) }
                // Hele teksten alltid («Usett», ikke «Us…»)
                Text(title).lineLimit(1).fixedSize()
            }
            .font(.subheadline.weight(.medium))
            #if !os(tvOS)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(isOn ? Color.black : Color.primary)
            .contentShape(Capsule())
            .skjoldGlass(in: Capsule(), tint: isOn ? Theme.accent : nil, interactive: true)
            .animation(.spring(duration: 0.3), value: isOn)
            #endif
        }
        #if os(tvOS)
        .buttonStyle(.bordered)
        .tint(isOn ? Theme.accent : nil)
        #else
        .skjoldPlainButton()
        #endif
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
