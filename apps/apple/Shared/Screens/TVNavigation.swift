#if os(tvOS)
import SwiftUI

// Apple TV-navigasjon.
//
// tvOS 18 og nyere: systemets sidemeny (`TabView` med `.sidebarAdaptable`, se `TVSidebarRootView`). På tvOS 26 er den
// Liquid Glass av seg selv, og systemet styrer fokus inn og ut av menyen, Tilbake-knappen og utfelling/sammenfelling.
// Den egenlagde menyen under kjempet mot fokusmotoren (vanskelig å komme ut av menyen), så den er nå bare reserve.
//
// tvOS 17: en egenlaget, sammenleggbar glassmeny til venstre (`TVCustomMenuRootView`). Sammenlagt viser den bare ikoner
// i en smal glasskapsel; når fokus flyttes inn i den, folder den seg ut med profil øverst, Søk, Hjem, «Bibliotek»
// (Filmer, Serier, Favoritter), «Mer» (For deg, Kalender) og Innstillinger. Valgt side har gull ikon; fokus gir hvit kapsel.
//
// Fokus inn og ut av den egenlagde menyen:
// - Venstre fra siden eller Tilbake på første side åpner menyen på valgt side.
// - Høyre fra en hvilken som helst rad, eller klikk på en rad, lukker menyen og sender fokus inn på siden.
// - Tilbake i menyen lukker den når en underside er åpen (så neste Tilbake går ett steg tilbake); på første side går
//   Tilbake ut til Apple TV-hjemskjermen, som systemets sidemeny gjør.

enum TVDestination: String, Hashable, CaseIterable, Identifiable {
    case search, home, livetv, recordings, movies, shows, favorites, discover, calendar, party, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: "Søk"
        case .home: "Hjem"
        case .livetv: "Direkte-TV"
        case .recordings: "Opptak"
        case .movies: "Filmer"
        case .shows: "Serier"
        case .favorites: "Favoritter"
        case .discover: "For deg"
        case .calendar: "Kalender"
        case .party: "Se sammen"
        case .settings: "Innstillinger"
        }
    }

    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .home: "house"
        case .livetv: "dot.radiowaves.left.and.right"
        case .recordings: "record.circle"
        case .movies: "film"
        case .shows: "tv"
        case .favorites: "heart"
        case .discover: "sparkles"
        case .calendar: "calendar"
        case .party: "person.2"
        case .settings: "gearshape"
        }
    }

    /// Filled variant for the selected entry.
    var selectedSymbol: String {
        switch self {
        case .search, .discover, .livetv: symbol
        case .settings: "gearshape.fill"
        default: symbol + ".fill"
        }
    }
}

enum TVMenuItem: Hashable {
    case profile
    case destination(TVDestination)
    /// Den usynlige stripen rett til høyre for den åpne menyen (se `TVRootView.exitStrip`).
    case exit
}

enum TVMenuMetrics {
    static let collapsedWidth: CGFloat = 92
    static let expandedWidth: CGFloat = 440
    static let rowHeight: CGFloat = 64
    static let leading: CGFloat = 40
}

// MARK: - Container

/// Roten i den innloggede Apple TV-appen: systemets sidemeny på tvOS 18 og nyere, den egenlagde glassmenyen på tvOS 17.
struct TVRootView: View {
    var body: some View {
        if #available(tvOS 18, *) {
            TVSidebarRootView()
        } else {
            TVCustomMenuRootView()
        }
    }
}

/// Et valg i systemets sidemeny: profilen øverst, deretter sidene.
enum TVSidebarItem: Hashable {
    case profile
    case page(TVDestination)
}

/// tvOS 18+: systemets sidemeny med de samme sidene som før, hver i sin egen NavigationStack.
/// Systemet håndterer fokus: venstre (eller Tilbake på første side) åpner menyen, høyre eller klikk går inn på siden,
/// og Tilbake i menyen går ut til hjemskjermen. Vi gjør ingen egen fokusstyring her.
@available(tvOS 18, *)
struct TVSidebarRootView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: TVSidebarItem = .page(.home)
    @State private var paths: [TVDestination: NavigationPath] = [:]

    var body: some View {
        TabView(selection: $selection) {
            // Profilen som første rad (`tabViewSidebarHeader` finnes ikke på tvOS før 27). Sidemenyen velger raden
            // fokus står på, så raden viser en egen side med «Bytt profil» i stedet for å åpne velgeren med en gang.
            Tab(value: TVSidebarItem.profile) {
                TVProfilePage()
            } label: {
                Label(profileName, systemImage: "person.crop.circle")
            }
            Tab(TVDestination.search.title, systemImage: TVDestination.search.symbol, value: TVSidebarItem.page(.search)) {
                page(.search)
            }
            Tab(TVDestination.home.title, systemImage: TVDestination.home.symbol, value: TVSidebarItem.page(.home)) {
                page(.home)
            }
            // Direkte-TV og Opptak som på web (bare når serveren har kanaler; Opptak ikke for barneprofiler)
            if model.liveTVEnabled {
                Tab(TVDestination.livetv.title, systemImage: TVDestination.livetv.symbol, value: TVSidebarItem.page(.livetv)) {
                    page(.livetv)
                }
            }
            if model.canRecordLiveTV {
                Tab(TVDestination.recordings.title, systemImage: TVDestination.recordings.symbol, value: TVSidebarItem.page(.recordings)) {
                    page(.recordings)
                }
            }
            TabSection("Bibliotek") {
                Tab(TVDestination.movies.title, systemImage: TVDestination.movies.symbol, value: TVSidebarItem.page(.movies)) {
                    page(.movies)
                }
                Tab(TVDestination.shows.title, systemImage: TVDestination.shows.symbol, value: TVSidebarItem.page(.shows)) {
                    page(.shows)
                }
                Tab(TVDestination.favorites.title, systemImage: TVDestination.favorites.symbol, value: TVSidebarItem.page(.favorites)) {
                    page(.favorites)
                }
            }
            TabSection("Mer") {
                Tab(TVDestination.discover.title, systemImage: TVDestination.discover.symbol, value: TVSidebarItem.page(.discover)) {
                    page(.discover)
                }
                Tab(TVDestination.calendar.title, systemImage: TVDestination.calendar.symbol, value: TVSidebarItem.page(.calendar)) {
                    page(.calendar)
                }
                Tab(TVDestination.party.title, systemImage: TVDestination.party.symbol, value: TVSidebarItem.page(.party)) {
                    page(.party)
                }
            }
            Tab(TVDestination.settings.title, systemImage: TVDestination.settings.symbol, value: TVSidebarItem.page(.settings)) {
                page(.settings)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .background(Brand.background.ignoresSafeArea())
        // Testkroken `-SkjoldOpen livetv[:opptak]` (LaunchHook.swift)
        .onAppear {
            if let request = LaunchHook.liveTVRequest { selection = .page(request == "opptak" ? .recordings : .livetv) }
        }
        // «Se sammen» fra en detaljside eller en kortmeny: gå til rommet.
        .onChange(of: PartySession.shared.showRequest) { _, _ in selection = .page(.party) }
        // «Gå til» i spilleren (serie, sesong, episode eller film): åpnes på siden som vises bak spilleren.
        .onChange(of: model.openItemRequest) { _, request in
            guard let request, model.openItemRequest == request else { return }
            model.openItemRequest = nil
            let destination: TVDestination
            if case .page(let current) = selection { destination = current } else { destination = .home; selection = .page(.home) }
            paths[destination, default: NavigationPath()].append(Route.item(request.itemId))
        }
    }

    private var profileName: String {
        model.activeProfile?.name ?? model.user?.displayName ?? "Profil"
    }

    private func page(_ destination: TVDestination) -> some View {
        TVTabStack(path: pathBinding(destination)) {
            TVDestinationRoot(destination: destination)
        }
        // Sidene legger selv inn plass til venstre (`tvGutter`) og går helt ut til kantene, som før.
        .ignoresSafeArea(edges: .horizontal)
    }

    private func pathBinding(_ destination: TVDestination) -> Binding<NavigationPath> {
        Binding(get: { paths[destination] ?? NavigationPath() }, set: { paths[destination] = $0 })
    }
}

/// Profilsiden i systemets sidemeny: hvem som ser på nå, og «Bytt profil» (åpner «Hvem ser på?»).
struct TVProfilePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            Spacer(minLength: 0)
            CurrentProfileAvatar(size: 200)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text("Ser på nå")
                    .font(.plexMono(22, medium: true))
                    .tracking(1.6)
                    .foregroundStyle(Brand.goldLight.opacity(0.85))
                Text(model.activeProfile?.name ?? model.user?.displayName ?? "Profil")
                    .font(.sora(64, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            Button {
                model.showProfilePicker = true
            } label: {
                Label("Bytt profil", systemImage: "person.2.circle")
            }
            // Glasskapsel som de andre brikkene (hvit i fokus).
            .buttonStyle(TVChipStyle())
            .accessibilityHint("Viser «Hvem ser på?»")
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .tvGutter()
        .background {
            ZStack {
                Brand.background
                RadialGradient(colors: [Brand.gold.opacity(0.14), .clear], center: .topTrailing, startRadius: 0, endRadius: 1100)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(edges: .horizontal)
    }
}

/// tvOS 17 (reserve): én NavigationStack per side, med den egenlagde glassmenyen over.
struct TVCustomMenuRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.resetFocus) private var resetFocus
    @State private var destination: TVDestination = .home
    @State private var paths: [TVDestination: NavigationPath] = [:]
    /// Reserve når fokus ikke vil ut: menyen slås av et øyeblikk, så fokusmotoren må velge noe på siden.
    @State private var menuLocked = false
    @State private var leaveTask: Task<Void, Never>?
    @FocusState private var menuFocus: TVMenuItem?
    /// Fokusområdet for hele TV-appen. Siden er foretrukket standardfokus i det, så når fokus må velges på nytt
    /// (oppstart, et fokusert element forsvinner, `resetFocus`) havner det på siden og ikke i menyen.
    @Namespace private var rootFocus

    private var expanded: Bool { menuFocus != nil }
    private var isPushed: Bool { !(paths[destination]?.isEmpty ?? true) }

    var body: some View {
        ZStack(alignment: .leading) {
            TVTabStack(path: pathBinding(destination)) {
                TVDestinationRoot(destination: destination)
            }
            .id(destination)
            .prefersDefaultFocus(true, in: rootFocus)

            // Darkens the page behind the open menu.
            LinearGradient(stops: [
                .init(color: .black.opacity(0.82), location: 0),
                .init(color: .black.opacity(0.45), location: 0.55),
                .init(color: .black.opacity(0), location: 1),
            ], startPoint: .leading, endPoint: .trailing)
            .frame(width: 1100)
            .frame(maxHeight: .infinity)
            .ignoresSafeArea()
            .opacity(expanded ? 1 : 0)
            .allowsHitTesting(false)

            if expanded {
                exitStrip
            }

            TVSideMenu(selected: destination, focus: $menuFocus, locked: menuLocked,
                       onSelect: select, onProfile: { model.showProfilePicker = true })
        }
        .focusScope(rootFocus)
        .ignoresSafeArea(edges: .horizontal)
        .background(Brand.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.25), value: expanded)
        .onExitCommand(perform: exitAction)
        .onAppear {
            if let request = LaunchHook.liveTVRequest { destination = request == "opptak" ? .recordings : .livetv }
        }
        // «Se sammen» from a detail page or a card menu: go to the room.
        .onChange(of: PartySession.shared.showRequest) { _, _ in select(.party) }
        // «Gå til» i spilleren (serie, sesong, episode eller film): åpnes på siden som vises bak spilleren.
        .onChange(of: model.openItemRequest) { _, request in
            guard let request, model.openItemRequest == request else { return }
            model.openItemRequest = nil
            paths[destination, default: NavigationPath()].append(Route.item(request.itemId))
        }
        .onChange(of: menuFocus) { old, new in
            guard new == .exit else { return }
            // Høyre fra en rad: vis den raden (om den ikke alt vises) og gå inn på siden.
            if case .destination(let next)? = old, next != destination { destination = next }
            leaveMenu()
        }
        .task(id: menuFocus) {
            // Like the system sidebar: resting on an entry shows that page behind the menu.
            guard case .destination(let next)? = menuFocus, next != destination else { return }
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled else { return }
            destination = next
        }
    }

    /// Usynlig, fokuserbar stripe langs høyrekanten av den åpne menyen, i hele skjermens høyde.
    /// tvOS flytter bare fokus til noe som ligger rett til høyre for raden. Ved mange rader står det bare tekst der,
    /// eller kort som ligger under menyen; da skjedde ingenting, og menyen ble stående. Stripen ligger rett til høyre
    /// for alle radene, så høyre treffer den alltid, og `leaveMenu()` sender fokus videre inn på siden.
    private var exitStrip: some View {
        Button(action: leaveMenu) {
            Rectangle()
                .fill(Color.black.opacity(0.02))
                .frame(width: 60)
                .frame(maxHeight: .infinity)
        }
        .buttonStyle(TVPlainFocusStyle())
        .focused($menuFocus, equals: .exit)
        .padding(.leading, TVMenuMetrics.leading + TVMenuMetrics.expandedWidth + 12)
        .disabled(menuLocked)
        .accessibilityHidden(true)
    }

    /// Tilbake-knappen: i menyen over en underside lukkes menyen; i menyen på første side svarer systemet
    /// (ut til hjemskjermen); på første side åpnes menyen; på en underside går stakken ett steg tilbake.
    private var exitAction: (() -> Void)? {
        if expanded {
            return isPushed ? { leaveMenu() } : nil
        }
        return isPushed ? nil : { menuFocus = .destination(destination) }
    }

    private func select(_ next: TVDestination) {
        if next == destination {
            // Choosing the current entry again goes back to its first page.
            paths[next] = NavigationPath()
        }
        destination = next
        leaveMenu()
    }

    /// Lukker menyen ved å flytte fokus inn på siden.
    /// Først ber vi fokussystemet velge standardfokus på nytt i hele appen; siden er foretrukket (`rootFocus`), så fokus
    /// går til sidens første element. Står fokus fortsatt i menyen etterpå, slås menyen av et øyeblikk som reserve.
    /// Har siden ingenting å fokusere ennå (den laster), kommer fokus tilbake til menyen – den låser aldri fast.
    private func leaveMenu() {
        leaveTask?.cancel()
        leaveTask = Task { @MainActor in
            // La en ny side (etter `destination` er byttet) komme på plass før fokus flyttes.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, menuFocus != nil else { return }
            resetFocus(in: rootFocus)

            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, menuFocus != nil else { return }
            menuLocked = true
            try? await Task.sleep(for: .milliseconds(450))
            menuLocked = false
            // Ikke bli stående på den usynlige stripen.
            if menuFocus == .exit { menuFocus = .destination(destination) }
        }
    }

    private func pathBinding(_ destination: TVDestination) -> Binding<NavigationPath> {
        Binding(get: { paths[destination] ?? NavigationPath() }, set: { paths[destination] = $0 })
    }
}

/// Knappestil uten egen fokusvisning (for den usynlige stripen ved menyen).
private struct TVPlainFocusStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
    }
}

/// First page of a menu destination.
struct TVDestinationRoot: View {
    @Environment(AppModel.self) private var model
    let destination: TVDestination

    var body: some View {
        page
            // «Prøv uten server»: liten «DEMO»-pille øverst til høyre på alle sidene.
            .overlay(alignment: .topTrailing) {
                if model.isDemo {
                    DemoPill(size: 22)
                        .padding(.top, 24)
                        .padding(.trailing, 64)
                        .allowsHitTesting(false)
                }
            }
    }

    @ViewBuilder
    private var page: some View {
        switch destination {
        case .search:
            // Navigasjonslinjen må være synlig her: systemets søkefelt (`.searchable`) bor i den på tvOS.
            TVSearchView()
        case .home:
            TVBrowseView(kind: nil).toolbar(.hidden, for: .navigationBar)
        case .livetv:
            TVLiveTVView().toolbar(.hidden, for: .navigationBar)
        case .recordings:
            LiveRecordingsView(tvHeader: true)
                .toolbar(.hidden, for: .navigationBar)
                .background(Brand.background.ignoresSafeArea())
        case .movies:
            TVBrowseView(kind: .movies).toolbar(.hidden, for: .navigationBar)
        case .shows:
            TVBrowseView(kind: .shows).toolbar(.hidden, for: .navigationBar)
        case .favorites:
            TVFavoritesView().toolbar(.hidden, for: .navigationBar)
        case .discover:
            TVDiscoverView().toolbar(.hidden, for: .navigationBar)
        case .calendar:
            TVCalendarView().toolbar(.hidden, for: .navigationBar)
        case .party:
            DemoGate(title: "Se sammen", systemImage: "person.2") { TVPartyScreen() }
                .toolbar(.hidden, for: .navigationBar)
        case .settings:
            SettingsView()
                .safeAreaPadding(.leading, TVChrome.rail)
                .background(Brand.background.ignoresSafeArea())
        }
    }
}

// MARK: - Side menu

struct TVSideMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let selected: TVDestination
    var focus: FocusState<TVMenuItem?>.Binding
    let locked: Bool
    let onSelect: (TVDestination) -> Void
    let onProfile: () -> Void

    private var expanded: Bool { focus.wrappedValue != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            profileRow
                .padding(.bottom, 10)
            row(.search)
            row(.home)
            if model.liveTVEnabled { row(.livetv) }
            if model.canRecordLiveTV { row(.recordings) }
            section("Bibliotek")
            row(.movies)
            row(.shows)
            row(.favorites)
            section("Mer")
            row(.discover)
            row(.calendar)
            row(.party)
            section(nil)
            row(.settings)
        }
        .padding(.horizontal, expanded ? 20 : 14)
        .padding(.vertical, expanded ? 26 : 16)
        .frame(width: expanded ? TVMenuMetrics.expandedWidth : TVMenuMetrics.collapsedWidth, alignment: .leading)
        .skjoldGlass(in: RoundedRectangle(cornerRadius: expanded ? 38 : TVMenuMetrics.collapsedWidth / 2, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: expanded ? 38 : TVMenuMetrics.collapsedWidth / 2, style: .continuous)
                .strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
        }
        .shadow(color: .black.opacity(expanded ? 0.45 : 0.25), radius: expanded ? 40 : 18, x: 0, y: 12)
        // Opens and closes on a soft spring without visible bounce; a plain fade with Reduce Motion.
        .animation(Motion.respecting(Motion.standard, reduceMotion: reduceMotion), value: expanded)
        .frame(maxHeight: .infinity, alignment: .center)
        .padding(.leading, TVMenuMetrics.leading)
        .contentShape(Rectangle())
        // The whole left edge is one focus section, so moving left from anywhere on the page reaches the menu,
        // and entering it lands on the selected entry.
        .focusSection()
        .defaultFocus(focus, .destination(selected), priority: .userInitiated)
        .disabled(locked)
    }

    // MARK: Rows

    private var profileRow: some View {
        Button(action: onProfile) {
            HStack(spacing: 18) {
                CurrentProfileAvatar(size: 50)
                if expanded {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.activeProfile?.name ?? model.user?.displayName ?? "Profil")
                            .font(.system(size: 27, weight: .semibold))
                            .lineLimit(1)
                        Text("Bytt profil")
                            .font(.plexMono(17, medium: true))
                            .opacity(0.6)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 22, weight: .semibold))
                        .opacity(0.6)
                }
            }
        }
        .buttonStyle(TVMenuRowStyle(isSelected: false, expanded: expanded, isProfile: true))
        .focused(focus, equals: .profile)
        .accessibilityLabel("Hvem ser på?")
    }

    private func row(_ destination: TVDestination) -> some View {
        let isSelected = destination == selected
        return Button { onSelect(destination) } label: {
            HStack(spacing: 22) {
                Image(systemName: isSelected ? destination.selectedSymbol : destination.symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .frame(width: 36)
                if expanded {
                    Text(destination.title)
                        .font(.system(size: 29, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
        .buttonStyle(TVMenuRowStyle(isSelected: isSelected, expanded: expanded))
        .focused(focus, equals: .destination(destination))
        .accessibilityLabel(destination.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Section header «BIBLIOTEK» / «MER» when open; a short hairline when collapsed.
    @ViewBuilder
    private func section(_ title: String?) -> some View {
        if expanded, let title {
            HStack(spacing: 12) {
                Text(title.uppercased())
                    .font(.plexMono(17, medium: true))
                    .tracking(1.6)
                    .foregroundStyle(Brand.goldLight.opacity(0.85))
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
        } else {
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: expanded ? nil : 28, height: 1)
                .frame(maxWidth: expanded ? .infinity : nil)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 10)
                .accessibilityHidden(true)
        }
    }
}

/// Menu row: white capsule when focused, gold symbol (and a small gold mark) for the selected page.
struct TVMenuRowStyle: ButtonStyle {
    let isSelected: Bool
    let expanded: Bool
    var isProfile = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isSelected: isSelected, expanded: expanded, isProfile: isProfile)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool
        let expanded: Bool
        let isProfile: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(foreground)
                .padding(.horizontal, isProfile && !expanded ? 0 : 14)
                .frame(height: isProfile ? 70 : TVMenuMetrics.rowHeight)
                .frame(maxWidth: expanded ? .infinity : nil, alignment: .leading)
                .frame(minWidth: TVMenuMetrics.rowHeight)
                .background {
                    Capsule()
                        .fill(isFocused ? Color.white : (isSelected && expanded ? Brand.gold.opacity(0.16) : Color.clear))
                }
                .overlay(alignment: .leading) {
                    if isSelected && !isFocused {
                        Capsule()
                            .fill(Brand.goldLight)
                            .frame(width: 4, height: 22)
                            .offset(x: expanded ? 2 : -8)
                    }
                }
                .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.04 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.3 : 0), radius: 12, y: 6)
                .animation(.spring(duration: 0.25), value: isFocused)
                .contentShape(Capsule())
        }

        private var foreground: Color {
            if isFocused { return .black }
            if isSelected { return Brand.goldLight }
            return Color.white.opacity(0.82)
        }
    }
}

// MARK: - Favoritter

/// Favourite movies and shows as two poster rows (same backdrop treatment as the other TV pages).
struct TVFavoritesView: View {
    @Environment(AppModel.self) private var model
    @State private var rows: [TVRowModel] = []
    @State private var loaded = false
    @FocusState private var focusedKey: String?
    @Namespace private var focusNamespace

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 40) {
                Text("Favoritter")
                    .font(.sora(52, .semibold))
                    .foregroundStyle(.white)
                    .tvGutter()
                    .accessibilityAddTraits(.isHeader)
                ForEach(rows) { row in
                    TVShelfRow(row: row, focus: $focusedKey, prefersDefault: row.id == rows.first?.id, namespace: focusNamespace)
                }
                if loaded && rows.isEmpty {
                    ContentUnavailableView("Ingen favoritter ennå", systemImage: "heart",
                                           description: Text("Trykk på hjertet på en film eller serie, så havner den her."))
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
        var movies = ItemQuery()
        movies.types = ["movie"]
        movies.favoritesOnly = true
        movies.sort = .added
        movies.ascending = false
        movies.limit = 60
        var shows = movies
        shows.types = ["show"]
        var episodes = movies
        episodes.types = ["episode"]
        let api = model.api
        async let moviePage = try? api.items(movies)
        async let showPage = try? api.items(shows)
        async let episodePage = try? api.items(episodes)
        var result: [TVRowModel] = []
        if let items = await moviePage?.items, !items.isEmpty {
            result.append(TVRowModel(id: "movies", title: "Filmer", items: items))
        }
        if let items = await showPage?.items, !items.isEmpty {
            result.append(TVRowModel(id: "shows", title: "Serier", items: items))
        }
        if let items = await episodePage?.items, !items.isEmpty {
            result.append(TVRowModel(id: "episodes", title: "Episoder", style: .thumb, playsOnTap: true, items: items))
        }
        rows = result
        loaded = true
    }
}
#endif
