#if os(macOS)
import SwiftUI

// Biblioteksidene (web/src/pages/LibraryPage.tsx, styles/library.css): Silo-hodet med stien «BIBLIOTEK / FILMER» i
// IBM Plex Mono, «Bland» og fanene «Anbefalt / Bibliotek / Samlinger» i en glasskapsel. Anbefalt = rader med
// «UTFORSK ALLE»; Bibliotek = sortering, Filtre, plakatstørrelse og et rutenett i full bredde med A–Å-skinne.

struct MacLibraryPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let library: MacLibraryRef
    let tab: MacLibraryTab
    let filters: MacLibraryFilters
    @State private var shuffling = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    switch tab {
                    case .recommended:
                        MacRecommendedTab(library: library)
                    case .library:
                        MacLibraryGrid(library: library, filters: filters, proxy: proxy)
                    case .collections:
                        MacCollectionsGrid()
                            .padding(.horizontal, WebUI.gutter)
                    case .categories:
                        MacCategoriesTab(library: library)
                    }
                }
                .padding(.bottom, 40)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 20) {
            HStack(spacing: 0) {
                Text("Bibliotek")
                    .foregroundStyle(WebUI.text3)
                Text("/")
                    .foregroundStyle(WebUI.text3)
                    .padding(.horizontal, 8)
                Text(library.name)
                    .foregroundStyle(WebUI.text)
            }
            .font(.webMono(WebUI.fsCaption))
            .tracking(1.9)
            .textCase(.uppercase)
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Bibliotek, \(library.name)")
            MacLibraryMenu(library: library)
            Spacer(minLength: 12)
            Button {
                Task { await shuffle() }
            } label: {
                HStack(spacing: 8) {
                    if shuffling {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "shuffle").font(.system(size: 14, weight: .semibold))
                    }
                    Text("Bland")
                }
            }
            .buttonStyle(WebButtonStyle(pill: true))
            .skjoldGlass(.clear, in: Capsule(), interactive: true)
            .disabled(shuffling)
            MacCapsuleTabs(options: MacLibraryTab.visible.map { ($0, $0.title) }, selected: tab) { next in
                router.replace(.library(library, tab: next, filters: next == .library ? filters : .none))
            }
        }
        .frame(minHeight: 72)
        .padding(.vertical, 8)
        .padding(.horizontal, WebUI.gutter)
    }

    /// «Bland»: en tilfeldig tittel fra det som vises (filtrene i Bibliotek-fanen gjelder).
    private func shuffle() async {
        shuffling = true
        defer { shuffling = false }
        var q = MacItemQuery()
        q.libraryId = library.id
        q.types = [library.kind.itemType]
        if tab == .library {
            q.genre = filters.genre
            q.unplayed = filters.unplayed
            q.favorite = filters.favorite
        }
        q.sort = "random"
        q.limit = 1
        do {
            if let item = try await model.api.macItems(q).items.first {
                MacPlayback.play(item, model: model)
            } else {
                router.show("Fant ingenting å spille av", tone: .error)
            }
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }
}

// MARK: - Anbefalt

private struct MacRecommendedTab: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let library: MacLibraryRef
    private var size = MacPosterSize()
    @State private var rows: [MacRecommendedRow]?
    @State private var error: String?

    init(library: MacLibraryRef) {
        self.library = library
    }

    var body: some View {
        Group {
            if let rows {
                if rows.isEmpty {
                    WebEmptyState(systemImage: library.kind == .movies ? "film" : "tv", title: "Ingenting her ennå",
                                  message: "Biblioteket er tomt eller blir fortsatt skannet.")
                } else {
                    // Anbefalt har litt større plakater (1,12 × plakatstørrelsen).
                    let width = size.width * 1.12
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            MacShelf(title: row.title, items: row.items, cardWidth: width,
                                     extra: row.seeAll.map { AnyView(explore($0)) }) { item in
                                MacPosterCard(item: item).frame(width: width)
                            }
                            .padding(.top, index == 0 ? -22 : 0)
                        }
                    }
                }
            } else if let error {
                WebErrorState(message: error) { Task { await load() } }
            } else {
                WebLoader()
            }
        }
        .task(id: "\(library.id ?? library.kind.rawValue)-\(model.libraryVersion)") { await load() }
    }

    private func explore(_ seeAll: String) -> some View {
        Button {
            router.go(.library(library, tab: .library, filters: Self.filters(from: seeAll)))
        } label: {
            Text("Utforsk alle")
                .font(.webMono(WebUI.fsCaption))
                .tracking(1.7)
                .textCase(.uppercase)
                .foregroundStyle(WebUI.text2)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .skjoldPlainButton()
    }

    /// «?tab=library&sort=added&order=desc» → filtrene.
    static func filters(from query: String) -> MacLibraryFilters {
        let items = URLComponents(string: "x:" + (query.hasPrefix("?") ? query : "?" + query))?.queryItems ?? []
        var f = MacLibraryFilters.none
        for item in items {
            switch item.name {
            case "genre": f.genre = item.value
            case "sort": f.sort = item.value
            case "order": f.order = item.value
            case "unplayed": f.unplayed = item.value == "1"
            case "favorite": f.favorite = item.value == "1"
            default: break
            }
        }
        return f
    }

    private func load() async {
        do {
            rows = try await model.api.macRecommended(type: library.kind.itemType, libraryId: library.id).filter { !$0.items.isEmpty }
            error = nil
        } catch is CancellationError {
        } catch {
            if rows == nil { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Bibliotek

struct MacSortOption: Identifiable {
    let key: String
    let label: String
    let order: String
    var id: String { key }

    static let all: [MacSortOption] = [
        .init(key: "title", label: "Tittel", order: "asc"),
        .init(key: "added", label: "Lagt til", order: "desc"),
        .init(key: "premiere", label: "Utgitt", order: "desc"),
        .init(key: "rating", label: "Vurdering", order: "desc"),
        .init(key: "runtime", label: "Spilletid", order: "desc"),
        .init(key: "played", label: "Sist sett", order: "desc"),
        .init(key: "random", label: "Tilfeldig", order: "asc"),
    ]

    static func find(_ key: String?) -> MacSortOption {
        all.first { $0.key == key } ?? (key == "year" ? .init(key: "year", label: "Utgivelsesår", order: "desc") : all[0])
    }
}

/// A–Å-skinnen: «#», A–Z, Æ Ø Å.
private let macRail: [String] = ["#"] + "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init) + ["Æ", "Ø", "Å"]

private struct MacLibraryGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let library: MacLibraryRef
    let filters: MacLibraryFilters
    let proxy: ScrollViewProxy
    private var size = MacPosterSize()

    @State private var items: [ItemSummary] = []
    @State private var total: Int?
    @State private var loading = false
    @State private var error: String?
    @State private var genres: [Genre] = []
    @State private var letters: [MacLetterIndex]?
    @State private var activeLetter: String?
    @State private var showFilters = false
    @State private var generation = 0

    init(library: MacLibraryRef, filters: MacLibraryFilters, proxy: ScrollViewProxy) {
        self.library = library
        self.filters = filters
        self.proxy = proxy
    }

    private var sort: MacSortOption { MacSortOption.find(filters.sort) }
    private var order: String { filters.order ?? sort.order }
    private var activeFilters: Int { (filters.genre != nil ? 1 : 0) + (filters.unplayed || filters.favorite ? 1 : 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
            if showFilters { filterPanel }
            HStack(alignment: .top, spacing: 14) {
                gridBody
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                if let letters, sort.key == "title" {
                    rail(letters)
                }
            }
        }
        .padding(.horizontal, WebUI.gutter)
        .task(id: "\(library.id ?? library.kind.rawValue)-\(library.kind.rawValue)") {
            genres = (try? await model.api.macGenres(type: library.kind.itemType, libraryId: library.id)) ?? []
        }
        .task(id: QueryKey(filters: filters, version: model.libraryVersion)) { await reload() }
    }

    private struct QueryKey: Hashable {
        let filters: MacLibraryFilters
        let version: Int
    }

    // MARK: Kontrollraden

    private var controls: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(MacSortOption.all) { option in
                    Button {
                        update { $0.sort = option.key == "title" ? nil : option.key; $0.order = nil }
                    } label: {
                        if option.key == sort.key { Label(option.label, systemImage: "checkmark") } else { Text(option.label) }
                    }
                }
            } label: {
                MacSelectLabel(prefix: "Sorter", title: sort.label)
            }
            .menuStyle(.button)
            .skjoldPlainButton()
            .menuIndicator(.hidden)
            .fixedSize()
            if sort.key != "random" {
                Menu {
                    Button {
                        update { $0.order = sort.order == "asc" ? nil : "asc" }
                    } label: { if order == "asc" { Label("Stigende", systemImage: "checkmark") } else { Text("Stigende") } }
                    Button {
                        update { $0.order = sort.order == "desc" ? nil : "desc" }
                    } label: { if order == "desc" { Label("Synkende", systemImage: "checkmark") } else { Text("Synkende") } }
                } label: {
                    MacSelectLabel(prefix: nil, title: order == "asc" ? "Stigende" : "Synkende")
                }
                .menuStyle(.button)
                .skjoldPlainButton()
                .menuIndicator(.hidden)
                .fixedSize()
            }
            Button {
                withAnimation(.easeOut(duration: 0.2)) { showFilters.toggle() }
            } label: {
                MacSelectLabel(prefix: nil, title: "Filtre", systemImage: "slider.horizontal.3", caret: false,
                               isOn: showFilters || activeFilters > 0, badge: activeFilters > 0 ? activeFilters : nil)
            }
            .skjoldPlainButton()
            if activeFilters > 0 {
                Button("Nullstill") {
                    update { $0.genre = nil; $0.unplayed = false; $0.favorite = false }
                }
                .buttonStyle(.webGhost)
            }
            Spacer(minLength: 8)
            if let total {
                Text(total.formatted(.number.locale(Locale(identifier: "nb_NO"))))
                    .font(.webMono(WebUI.fsCaption))
                    .foregroundStyle(WebUI.text2)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(WebUI.fill))
            }
            WebSizeSlider()
        }
        .padding(.top, 4)
        .padding(.bottom, 16)
    }

    private var filterPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            filterGroup("Vis") {
                WebChip(title: "Alle", isActive: !filters.unplayed && !filters.favorite) {
                    update { $0.unplayed = false; $0.favorite = false }
                }
                WebChip(title: "Usett", isActive: filters.unplayed) {
                    update { $0.unplayed.toggle(); $0.favorite = false }
                }
                WebChip(title: "Favoritter", isActive: filters.favorite) {
                    update { $0.favorite.toggle(); $0.unplayed = false }
                }
            }
            if !genres.isEmpty {
                filterGroup("Sjanger") {
                    WebChip(title: "Alle", isActive: filters.genre == nil) { update { $0.genre = nil } }
                    ForEach(genres) { genre in
                        WebChip(title: genre.name, count: genre.count, isActive: filters.genre == genre.name) {
                            update { $0.genre = $0.genre == genre.name ? nil : genre.name }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
        .padding(.top, -4)
        .padding(.bottom, 18)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func filterGroup<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.webMono(WebUI.fsLabel))
                .tracking(1.5)
                .textCase(.uppercase)
                .foregroundStyle(WebUI.text3)
                .frame(width: 72, alignment: .leading)
                .padding(.top, 8)
            MacFlowLayout(spacing: 8) { content() }
                .padding(.bottom, 8)
        }
    }

    // MARK: Rutenettet

    @ViewBuilder
    private var gridBody: some View {
        if items.isEmpty {
            if loading {
                WebLoader()
            } else if let error {
                WebErrorState(message: error) { Task { await reload() } }
            } else if total == 0 {
                WebEmptyState(systemImage: library.kind == .movies ? "film" : "tv", title: "Ingen treff",
                              message: activeFilters > 0 ? "Prøv å fjerne noen filtre." : "Ingen titler i \(library.name) ennå.")
            }
        } else {
            VStack(spacing: 16) {
                MacPosterGrid(minWidth: size.width) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        MacPosterCard(item: item)
                            .id(index)
                            .onAppear {
                                if index >= items.count - 12 { Task { await loadMore() } }
                            }
                    }
                }
                if loading { ProgressView().controlSize(.small).padding(16) }
            }
        }
    }

    private func rail(_ letters: [MacLetterIndex]) -> some View {
        let byLetter = Dictionary(letters.map { ($0.letter, $0) }, uniquingKeysWith: { a, _ in a })
        return VStack(spacing: 0) {
            ForEach(macRail, id: \.self) { letter in
                let hit = byLetter[letter]
                Button {
                    Task { await jump(letter) }
                } label: {
                    Text(letter)
                        .font(.webMono(WebUI.fsLabel))
                        .foregroundStyle(activeLetter == letter ? WebUI.accent : WebUI.text2)
                        .frame(width: 26, height: 22)
                        .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .disabled(hit == nil)
                .opacity(hit == nil ? 0.28 : 1)
                .help(hit.map { "\(letter) – \($0.count)" } ?? letter)
            }
        }
        .padding(.vertical, 6)
        .background(Capsule().fill(Color.white.opacity(0.04)))
        .frame(width: 28)
    }

    // MARK: Lasting

    private func query(offset: Int, limit: Int) -> MacItemQuery {
        var q = MacItemQuery()
        q.libraryId = library.id
        q.types = [library.kind.itemType]
        q.genre = filters.genre
        q.sort = sort.key
        q.order = order
        q.unplayed = filters.unplayed
        q.favorite = filters.favorite
        q.limit = limit
        q.offset = offset
        return q
    }

    private func reload() async {
        generation += 1
        let gen = generation
        items = []
        total = nil
        activeLetter = nil
        letters = nil
        error = nil
        loading = true
        do {
            let page = try await model.api.macItems(query(offset: 0, limit: 60))
            guard gen == generation else { return }
            items = page.items
            total = page.total
        } catch is CancellationError {
            return
        } catch {
            if gen == generation { self.error = error.localizedDescription }
        }
        if gen == generation { loading = false }
        if sort.key == "title" {
            letters = try? await model.api.macLetters(query(offset: 0, limit: 0))
        }
    }

    @discardableResult
    private func loadMore(limit: Int = 60) async -> Bool {
        guard !loading, let total, items.count < total else { return false }
        let gen = generation
        loading = true
        defer { if gen == generation { loading = false } }
        guard let page = try? await model.api.macItems(query(offset: items.count, limit: limit)), gen == generation else { return false }
        let known = Set(items.map(\.id))
        items += page.items.filter { !known.contains($0.id) }
        self.total = page.total
        return !page.items.isEmpty
    }

    /// Hopper til første tittel på bokstaven (laster sidene frem dit først).
    private func jump(_ letter: String) async {
        guard let hit = letters?.first(where: { $0.letter == letter }) else { return }
        activeLetter = letter
        while items.count <= hit.offset, let total, items.count < total {
            let more = await loadMore(limit: min(500, hit.offset - items.count + 60))
            if !more { break }
        }
        try? await Task.sleep(for: .milliseconds(60))
        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(hit.offset, anchor: .top) }
    }

    private func update(_ change: (inout MacLibraryFilters) -> Void) {
        var next = filters
        change(&next)
        router.replace(.library(library, tab: .library, filters: next))
    }
}

/// `.lib-select`: kapsel med etikett, verdi og ▾ (sortering, rekkefølge, filtre).
struct MacSelectLabel: View {
    var prefix: String?
    var title: String
    var systemImage: String? = nil
    var caret = true
    var isOn = false
    var badge: Int? = nil
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 13, weight: .semibold)) }
            if let prefix { Text(prefix).foregroundStyle(WebUI.text3) }
            Text(title)
            if let badge {
                Text("\(badge)")
                    .font(.webMono(WebUI.fsLabel))
                    .foregroundStyle(WebUI.accentContrast)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Capsule().fill(WebUI.accent))
            }
            if caret {
                Image(systemName: "arrowtriangle.down.fill").font(.system(size: 7))
            }
        }
        .font(.web(WebUI.fsControl, .medium))
        .foregroundStyle(isOn ? WebUI.accent : WebUI.text)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 36)
        .background(Capsule().fill(hovering ? WebUI.fillHover : WebUI.fill))
        .overlay(Capsule().strokeBorder(isOn ? WebUI.accent.opacity(0.45) : WebUI.line, lineWidth: 1))
        .skjoldGlass(.clear, in: Capsule())
        .contentShape(Capsule())
        .onHover { hovering = $0 }
    }
}

// MARK: - Kategorier (sjangerfliser)

private struct MacCategoriesTab: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let library: MacLibraryRef
    private var size = MacPosterSize()
    @State private var genres: [Genre]?

    init(library: MacLibraryRef) {
        self.library = library
    }

    var body: some View {
        Group {
            if let genres {
                if genres.isEmpty {
                    WebEmptyState(systemImage: "tag", title: "Ingen sjangre ennå")
                } else {
                    MacPosterGrid(minWidth: size.width * 1.4, rowSpacing: 16) {
                        ForEach(genres) { genre in
                            MacGenreTile(genre: genre) {
                                var f = MacLibraryFilters.none
                                f.genre = genre.name
                                router.go(.library(library, tab: .library, filters: f))
                            }
                        }
                    }
                }
            } else {
                WebLoader()
            }
        }
        .padding(.horizontal, WebUI.gutter)
        .padding(.top, 8)
        .task(id: library.id ?? library.kind.rawValue) {
            genres = (try? await model.api.macGenres(type: library.kind.itemType, libraryId: library.id)) ?? []
        }
    }
}

private struct MacGenreTile: View {
    @Environment(AppModel.self) private var model
    let genre: Genre
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                MacArtwork(url: model.api.imageURL(genre.backdropUrl, width: 560), title: "", cornerRadius: WebUI.rSM, showsTitle: false)
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Text(genre.name).font(.web(WebUI.fsHeadline, .bold))
                    if let count = genre.count {
                        Text("\(count) titler").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                    }
                }
                .padding(14)
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous).strokeBorder(WebUI.accent, lineWidth: 2).opacity(hovering ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
    }
}

// MARK: - Flytoppsett (brikker som brytes over flere linjer)

struct MacFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
#endif
