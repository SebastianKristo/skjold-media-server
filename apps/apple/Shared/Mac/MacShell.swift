#if os(macOS)
import SwiftUI
import AppKit

// Skallet i Mac-appen er bygget som webklienten (web/src/components/AppShell.tsx, styles/layout.css): et mørkt toppfelt
// i hele bredden (meny, SKJOLD, tilbake, bred søkekapsel med ⌘K og «Topp treff», verktøy og konto til høyre), et
// avrundet sidepanel til venstre og innholdet til høyre. Vinduets trafikklys sitter inne i toppfeltet.
// Spilleren ligger over hele skallet (MacPlayerOverlay i Player/MacPlayerView.swift): stor over alt, eller som
// minispiller nede i hjørnet mens du blar videre.

struct MacWebShell: View {
    @Environment(AppModel.self) private var model
    @State private var router = MacRouter()
    @State private var data = MacShellData()
    @State private var search = MacSearchState()
    /// Hvilke biblioteker som er festet i sidepanelet, og rekkefølgen (lagres per bruker, som på web).
    @State private var sidebarPrefs = MacSidebarPrefs()
    /// Hamburgeren: fullt sidepanel ↔ ikonskinne (som `skjold.sidebarCollapsed` på web).
    @AppStorage("skjold.sidebarCollapsed") private var collapsed = false
    /// «Kompakt visning»: sidepanelet skjules helt (`skjold.compactLayout`).
    @AppStorage("skjold.compactLayout") private var minimized = false
    @State private var isFullScreen = false
    /// Hovedvinduet, så det kan tas fram når en side åpnes fra tittelen i spilleren.
    @State private var shellWindow: NSWindow?
    private var player: MacPlayerHost { MacPlayerHost.shared }

    var body: some View {
        VStack(spacing: 0) {
            MacTopBar(collapsed: $collapsed, minimized: $minimized, isFullScreen: isFullScreen)
                .zIndex(2)
            HStack(alignment: .top, spacing: 0) {
                if showsSidebar {
                    MacSidebar(rail: collapsed)
                        .frame(width: (collapsed ? WebUI.sidebarRail : WebUI.sidebarWidth) - 2 * WebUI.shellGap)
                        .padding(.leading, WebUI.shellGap)
                        .padding(.vertical, WebUI.shellGap)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                MacPageHost()
                    .padding(.leading, showsSidebar ? WebUI.shellGap : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Den store spilleren dekker skallet: VoiceOver skal ikke lese siden bak.
        .accessibilityHidden(player.isFull)
        .background(WebUI.bg)
        .background(MacWindowChrome(isFullScreen: $isFullScreen, playerOpen: player.isFull))
        .background(MacWindowReader { window in
            shellWindow = window
            MacPlayerHost.shared.window = window
        })
        .ignoresSafeArea()
        // «Kompakt visning» finnes ikke lenger på Mac (knappen er fullskjerm); var den på, kommer sidepanelet tilbake
        .task { if minimized { minimized = false } }
        .animation(.easeOut(duration: 0.2), value: collapsed)
        .animation(.easeOut(duration: 0.22), value: showsSidebar)
        .overlayPreferenceValue(MacSearchAnchorKey.self) { anchor in
            MacSearchDropdownHost(anchor: anchor)
        }
        .overlay(alignment: .bottom) { MacToastView() }
        // Spilleren inne i vinduet (som på web): stor over toppfeltet, sidepanelet og innholdet, eller minispilleren.
        .overlay { MacPlayerOverlay(isFullScreen: isFullScreen) }
        .onChange(of: isFullScreen) { _, full in
            if !full { player.windowLeftFullScreen() }
        }
        // Tastatursnarveiene leser MacRouter fra miljøet og MÅ stå før `.environment(router)` under. Sto de etter
        // (slik de gjorde), fantes ingen MacRouter der, og SwiftUI stoppet appen med «No Observable object of type
        // MacRouter found» i det hovedvinduet ble vist (krasjet ved oppstart på Mac, se .github/workflows/mac-oppstart.yml
        // i skjold-media-server).
        .background { MacShortcuts() }
        .sheet(item: $router.collectionPickerItem) { item in
            MacCollectionPicker(item: item)
                .environment(model)
                .environment(router)
        }
        .environment(router)
        .environment(data)
        .environment(search)
        .environment(sidebarPrefs)
        .environment(\.navigate, NavigateAction { route in router.go(MacRoute(route, data: data)) })
        .environment(\.colorScheme, .dark)
        .foregroundStyle(WebUI.text)
        .tint(WebUI.accent)
        .task {
            StartupLog.step("Mac-skallet vises, laster bibliotekene")
            await data.load(model)
            StartupLog.step("Mac-skallet: bibliotekene er lastet")
        }
        .onChange(of: model.libraryVersion) { _, _ in
            Task {
                await data.load(model)
                await sidebarPrefs.load(model)
            }
        }
        // Festing og rekkefølge i sidepanelet følger brukeren (preferences.sidebarHidden / sidebarOrder)
        .task(id: model.user?.id) { await sidebarPrefs.load(model) }
        // «Noe nytt i biblioteket» for alle brukere, som web og ActivityModel på iPhone, iPad og Apple TV
        .task(id: model.user?.id) { await watchLibraryChanges() }
        .onChange(of: model.user?.id) { _, _ in router.reset() }
        // Serie, sesong, episode eller film fra tittelen i spilleren: åpne siden her (spilleren krymper til
        // minispilleren) og ta vinduet fram.
        .onChange(of: model.openItemRequest) { _, request in
            guard let request, model.openItemRequest == request else { return }
            model.openItemRequest = nil
            router.go(.item(request.itemId))
            if let shellWindow {
                if shellWindow.isMiniaturized { shellWindow.deminiaturize(nil) }
                shellWindow.makeKeyAndOrderFront(nil)
            }
        }
        // Felles kode som ber om en fane (PartySession.show(), «Nedlastinger»-knappen) åpner tilsvarende side.
        .onChange(of: model.selectedTab) { _, tab in
            guard tab != .home else { return }
            switch tab {
            case .party: router.go(.party)
            case .downloads: router.go(.downloads)
            case .calendar: router.go(.calendar)
            case .discover: router.go(.discover)
            case .search: router.go(.search(router.searchText))
            case .settings: router.go(.settings(.konto))
            case .movies: router.go(.library(data.library(for: .movie), tab: .recommended, filters: .none))
            case .shows: router.go(.library(data.library(for: .show), tab: .recommended, filters: .none))
            default: break
            }
            model.selectedTab = .home
        }
    }

    private var showsSidebar: Bool { !minimized && !router.current.isSettings }

    /// GET /api/libraries/changes hvert 30. sekund. Når tallet endrer seg (serveren fikk noe nytt, også det Jellyfin la til
    /// på egen hånd), øker `libraryVersion`, og Hjem og biblioteket lastes på nytt i stillhet. Første svar er utgangspunktet.
    private func watchLibraryChanges() async {
        guard !model.isDemo else { return }
        var last: Double?
        while !Task.isCancelled {
            if let changes = try? await model.api.get("/api/libraries/changes", as: MacLibraryChanges.self), !Task.isCancelled {
                if let previous = last, previous != changes.version { model.libraryVersion += 1 }
                last = changes.version
            }
            try? await Task.sleep(for: .seconds(30))
        }
    }
}

/// Svar fra GET /api/libraries/changes (Mac-appen; iPhone, iPad og Apple TV bruker `LibraryChangesInfo` i ActivityModel).
private struct MacLibraryChanges: Decodable, Sendable {
    var version: Double
}

/// Tastatursnarveier som i nettleseren: ⌘[ / ⌘] tilbake og frem, ⌘K søk (i toppfeltet).
private struct MacShortcuts: View {
    @Environment(MacRouter.self) private var router

    var body: some View {
        ZStack {
            Button("Tilbake") { router.goBack() }
                .keyboardShortcut("[", modifiers: .command)
            Button("Frem") { router.goForward() }
                .keyboardShortcut("]", modifiers: .command)
            Button("Hjem") { router.go(.start) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

// MARK: - Sideinnhold

/// Innholdsfeltet: siden for adressen som er åpen. Ny side toner inn og løfter seg 8 pt (RouteView på web).
struct MacPageHost: View {
    @Environment(MacRouter.self) private var router

    var body: some View {
        ZStack(alignment: .topLeading) {
            page(router.current)
                .id(pageKey(router.current))
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    /// Faner og filtre på samme side bytter innhold uten å bygge siden på nytt.
    private func pageKey(_ route: MacRoute) -> String {
        switch route {
        case .home: "home"
        case .library(let ref, _, _): "library:\(ref.id ?? ref.kind.rawValue)"
        case .search: "search"
        case .settings: "settings"
        case .item(let id): "item:\(id)"
        case .person(let id): "person:\(id)"
        case .collection(let id): "collection:\(id)"
        default: String(describing: route)
        }
    }

    @ViewBuilder
    private func page(_ route: MacRoute) -> some View {
        switch route {
        case .home(let activity): MacHomePage(activity: activity)
        case .library(let ref, let tab, let filters): MacLibraryPage(library: ref, tab: tab, filters: filters)
        case .item(let id): MacDetailPage(itemId: id)
        case .person(let id): MacPersonPage(personId: id)
        case .search(let text): MacSearchPage(query: text)
        case .collections: MacCollectionsPage()
        case .collection(let id): MacCollectionPage(collectionId: id)
        case .discover: MacForYouPage()
        case .favorites: MacFavoritesPage()
        case .downloads: DemoGate(title: "Nedlastinger", systemImage: "arrow.down.circle") { MacDownloadsPage() }
        case .calendar: MacCalendarPage()
        case .request: DemoGate(title: "Søk og last ned", systemImage: "magnifyingglass.circle") { MacRequestPage() }
        case .party: DemoGate(title: "Se sammen", systemImage: "person.2") { MacPartyPage() }
        case .liveTV: DemoGate(title: "Direkte-TV", systemImage: "dot.radiowaves.left.and.right") { MacLiveTVPage() }
        case .freeFilms: DemoGate(title: "Gratis filmer", systemImage: "film.stack") { MacFreeFilmsPage() }
        case .settings(let page): MacSettingsScreen(page: page)
        }
    }
}

// MARK: - Toppfeltet

struct MacTopBar: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Binding var collapsed: Bool
    @Binding var minimized: Bool
    var isFullScreen: Bool

    var body: some View {
        HStack(spacing: 4) {
            // Plass til trafikklysene (de flyttes ned midt i feltet av MacWindowChrome).
            if !isFullScreen {
                Color.clear.frame(width: 66, height: 1)
            }
            HStack(spacing: 2) {
                WebIconButton(systemImage: "line.3.horizontal", label: collapsed ? "Vis sidemeny" : "Skjul sidemeny",
                              iconSize: 18, action: toggleSidebar)
                Button { router.go(.start) } label: {
                    MacWordmark()
                        .padding(.leading, 8)
                        .padding(.trailing, 14)
                        .frame(height: 40)
                        .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .help("Skjold Media – hjem")
                .accessibilityLabel("Skjold Media – hjem")
                if model.isDemo {
                    DemoPill(size: 10)
                        .padding(.trailing, 10)
                        .help("Demo med eksempelinnhold – avslutt i Innstillinger")
                }
                WebIconButton(systemImage: "arrow.left", label: "Tilbake", iconSize: 18) {
                    if router.canGoBack { router.goBack() } else { router.go(.start) }
                }
                .disabled(!router.canGoBack && router.current == .start)
            }
            MacTopSearch()
                .frame(minWidth: 160, maxWidth: 760)
                .padding(.leading, 12)
                .padding(.trailing, 16)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                // Fullskjerm for hele appen, som den grønne knappen oppe til venstre (eierens ønske 12.12.2026).
                // Webens «Kompakt visning» (skjul sidepanelet) er ikke med på Mac: hamburgeren gir ikonskinnen.
                WebIconButton(systemImage: isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                              label: isFullScreen ? "Avslutt fullskjerm" : "Fullskjerm", iconSize: 16, isOn: isFullScreen) {
                    MacPlayerHost.shared.window?.toggleFullScreen(nil)
                }
                Rectangle()
                    .fill(WebUI.fillActive)
                    .frame(width: 1, height: 26)
                    .padding(.horizontal, 8)
                if model.isAdmin {
                    MacActivityButton()
                    WebIconButton(systemImage: "wrench.adjustable", label: "Administrer server", iconSize: 17) {
                        router.go(.settings(.server))
                    }
                }
                MacCastButton()
                MacAppSwitcherButton()
                MacAccountButton()
                    .padding(.leading, 6)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: WebUI.topbarHeight)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.topbar)
                MacWindowDragArea()
            }
            .clipShape(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous))
        }
        .padding(.horizontal, WebUI.shellGap)
        .padding(.top, WebUI.shellGap)
    }

    private func toggleSidebar() {
        if minimized {
            minimized = false
        } else {
            collapsed.toggle()
        }
    }
}

/// Ordmerket i toppfeltet: «Vifte»-logoen og SKJOLD i Sora SemiBold med 0,16 em sperring (`.wordmark` på web).
struct MacWordmark: View {
    var body: some View {
        HStack(spacing: 10) {
            MediaLogo(height: 22)
            Text(verbatim: "SKJOLD")
                .font(.custom("Sora-SemiBold", fixedSize: 20))
                .tracking(3.2)
                .foregroundStyle(Brand.light)
                .fixedSize()
        }
    }
}

// MARK: - Sidepanelet

struct MacSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(MacShellData.self) private var data
    @Environment(MacSidebarPrefs.self) private var prefs
    var rail: Bool
    @AppStorage("skjold.sidebarMore") private var moreOpen = false
    /// «Endre rekkefølge» er åpen (ReorderLibraries på web).
    @State private var reorder = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 2) {
                link("Hjem", "house", active: isHome) { router.go(.start) }
                if reorder && !rail {
                    MacReorderLibraries(libraries: pinned, onDone: { ids in
                        prefs.setOrder(ids, libraries: data.libraries ?? [])
                        reorder = false
                    }, onCancel: { reorder = false })
                } else {
                    ForEach(pinned, id: \.id) { library in
                        MacSidebarLibraryRow(library: library, rail: rail, active: isLibrary(MacLibraryRef(library)),
                                             onReorder: { reorder = true })
                    }
                }
                // Ingen biblioteker ennå: Filmer og Serier uten «⋮», som på web
                if data.libraries?.isEmpty == true {
                    ForEach([LibraryKind.movies, .shows], id: \.self) { kind in
                        let ref = MacLibraryRef(kind: kind)
                        link(ref.name, kind == .shows ? "tv" : "film", active: isLibrary(ref)) {
                            router.go(.library(ref, tab: .recommended, filters: .none))
                        }
                    }
                }
                link("Nedlastinger", "arrow.down.to.line", active: router.current == .downloads,
                     badge: activeDownloads > 0 ? activeDownloads : nil) { router.go(.downloads) }
                if (data.extras?.liveChannels ?? 0) > 0 {
                    link("Direkte-TV", "tv", active: router.current == .liveTV) { router.go(.liveTV) }
                }
                link("Kalender", "calendar", active: router.current == .calendar) { router.go(.calendar) }
                if showsArrSearch {
                    link("Søk og last ned", "icloud.and.arrow.down", active: router.current == .request) { router.go(.request) }
                }
                moreButton
                if moreOpen || onMore {
                    VStack(spacing: 2) {
                        // Biblioteker som er tatt ut av sidepanelet
                        ForEach(unpinned, id: \.id) { library in
                            MacSidebarLibraryRow(library: library, rail: rail, active: isLibrary(MacLibraryRef(library)),
                                                 isSub: true)
                        }
                        sub("Søk", "magnifyingglass", active: isSearch) { router.go(.search(router.searchText)) }
                        sub("Sjangre", "tag", active: isCategories) { router.go(genresRoute) }
                        sub("Favoritter", "bookmark", active: router.current == .favorites) { router.go(.favorites) }
                        sub("Samlinger", "square.stack", active: isCollections) { router.go(.collections) }
                        sub("For deg", "sparkles", active: router.current == .discover) { router.go(.discover) }
                        sub("Se sammen", "person.2", active: router.current == .party) { router.go(.party) }
                        if data.extras?.freeFilmsVisible(isAdmin: model.isAdmin, isKid: model.user?.isKid == true) == true {
                            sub("Gratis filmer", "film.stack", active: router.current == .freeFilms) { router.go(.freeFilms) }
                        }
                        sub("Innstillinger", "gearshape", active: router.current.isSettings) { router.go(.settings(.konto)) }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.vertical, 10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface1))
        .clipShape(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous))
        .animation(.easeOut(duration: 0.2), value: moreOpen)
        .animation(.easeOut(duration: 0.2), value: reorder)
        // Ikonskinnen har ikke «⋮», og rekkefølgen kan bare endres i det fulle sidepanelet
        .onChange(of: rail) { _, isRail in
            if isRail { reorder = false }
        }
    }

    // MARK: Data

    /// Bibliotekene som er festet i sidepanelet, i brukerens rekkefølge.
    private var pinned: [Library] { prefs.pinned(data.libraries ?? []) }

    /// Bibliotekene som er tatt ut (vises under «Mer»).
    private var unpinned: [Library] { prefs.unpinned(data.libraries ?? []) }

    private var activeDownloads: Int {
        model.downloads.entries.filter { $0.state == .downloading || $0.state == .preparing }.count
    }

    /// «Søk og last ned» (docs/ARR.md): når Sonarr/Radarr er satt opp; administratorer ser den også før det.
    private var showsArrSearch: Bool {
        model.user?.isKid != true && (model.arrEnabled || model.isAdmin)
    }

    private var genresRoute: MacRoute {
        let first = data.libraries(of: .movies).first.map(MacLibraryRef.init)
            ?? data.libraries?.first.map(MacLibraryRef.init) ?? MacLibraryRef(kind: .movies)
        return .library(first, tab: .categories, filters: .none)
    }

    private var isHome: Bool {
        if case .home = router.current { return true }
        return false
    }

    private var isSearch: Bool {
        if case .search = router.current { return true }
        return false
    }

    private var isCollections: Bool {
        switch router.current {
        case .collections, .collection: return true
        default: return false
        }
    }

    private var isCategories: Bool {
        if case .library(_, .categories, _) = router.current { return true }
        return false
    }

    private func isLibrary(_ ref: MacLibraryRef) -> Bool {
        if case .library(let current, let tab, _) = router.current { return current == ref && tab != .categories }
        return false
    }

    private var onMore: Bool {
        switch router.current {
        case .search, .favorites, .discover, .party, .collections, .collection, .freeFilms, .settings: return true
        case .library(let ref, let tab, _):
            // Et bibliotek som ligger under «Mer» er åpent
            if tab == .categories { return true }
            guard let id = ref.id else { return false }
            return unpinned.contains { $0.id == id }
        default: return false
        }
    }

    // MARK: Rader

    private var moreButton: some View {
        MacSidebarRow(title: "Mer", systemImage: "ellipsis", rail: rail, active: false, trailingChevron: true,
                      chevronOpen: moreOpen || onMore) {
            moreOpen.toggle()
        }
    }

    private func link(_ title: String, _ symbol: String, active: Bool, badge: Int? = nil,
                      action: @escaping () -> Void) -> some View {
        MacSidebarRow(title: title, systemImage: symbol, rail: rail, active: active, badge: badge, action: action)
    }

    private func sub(_ title: String, _ symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        MacSidebarRow(title: title, systemImage: symbol, rail: rail, active: active, isSub: true, action: action)
    }
}

/// `.sidebar__link`: 48 høy (44 i «Mer»), ikon 24, tekst 17; valgt = aksenttekst og en strek i kanten.
struct MacSidebarRow: View {
    let title: String
    let systemImage: String
    var rail = false
    var active: Bool
    var badge: Int? = nil
    var isSub = false
    var trailingChevron = false
    var chevronOpen = false
    /// Plass til «⋮» til høyre (`.sidebar__row .sidebar__link`: 44 px).
    var menuSpace = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.system(size: isSub ? 16 : 19, weight: active ? .semibold : .regular))
                    .frame(width: 24)
                if !rail {
                    Text(title)
                        .font(.web(isSub ? WebUI.fsBody : WebUI.fsHeadline, active ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let badge {
                        Text("\(badge)")
                            .font(.webMono(WebUI.fsLabel))
                            .foregroundStyle(WebUI.accentContrast)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Capsule().fill(WebUI.accent))
                    }
                    if trailingChevron {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(WebUI.text3)
                            .rotationEffect(.degrees(chevronOpen ? 90 : 0))
                    }
                }
            }
            .foregroundStyle(active ? WebUI.accent : (hovering ? WebUI.text : Color.white.opacity(0.82)))
            .padding(.leading, rail ? 0 : (isSub ? 22 : 14))
            .padding(.trailing, rail ? 0 : (menuSpace ? 44 : 14))
            .frame(maxWidth: .infinity, alignment: rail ? .center : .leading)
            .frame(height: isSub ? 44 : 48)
            .background(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous).fill(hovering ? WebUI.fill : .clear))
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .padding(.horizontal, 8)
        .overlay(alignment: .leading) {
            if active {
                Rectangle().fill(WebUI.accent).frame(width: 3)
            }
        }
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

// MARK: - Vinduet

/// Gjør tittellinjen usynlig og flytter trafikklysene ned midt i toppfeltet (som `trafficLightPosition` i Electron),
/// så vinduet ser ut som ett samlet toppfelt («unified»).
struct MacWindowChrome: NSViewRepresentable {
    @Binding var isFullScreen: Bool
    /// Den store spilleren vises: lysene flyttes opp midt i spillerens toppfelt.
    var playerOpen = false

    func makeNSView(context: Context) -> MacWindowChromeView {
        let view = MacWindowChromeView()
        view.playerOpen = playerOpen
        view.onFullScreen = { value in
            DispatchQueue.main.async { isFullScreen = value }
        }
        return view
    }

    func updateNSView(_ view: MacWindowChromeView, context: Context) {
        view.playerOpen = playerOpen
    }
}

final class MacWindowChromeView: NSView {
    var onFullScreen: ((Bool) -> Void)?
    /// Den store spilleren dekker skallet: lysene står midt i spillerens lavere toppfelt (MacPlayerScreen.topBarHeight).
    var playerOpen = false {
        didSet { if playerOpen != oldValue { positionButtons() } }
    }
    /// Midten av toppfeltet målt fra vinduets overkant, og venstre kant av det første lyset.
    private var centerY: CGFloat {
        playerOpen ? MacPlayerScreen.topBarHeight / 2 : WebUI.shellGap + WebUI.topbarHeight / 2
    }
    private var leading: CGFloat { playerOpen ? 14 : WebUI.shellGap + 14 }
    private var observers: [NSObjectProtocol] = []
    private var lastFullScreen: Bool?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        guard let window else { return }
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        let names: [Notification.Name] = [
            NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didBecomeKeyNotification,
            NSWindow.didExitFullScreenNotification, NSWindow.didEnterFullScreenNotification,
        ]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.positionButtons() }
            })
        }
        DispatchQueue.main.async { [weak self] in self?.positionButtons() }
    }

    override func layout() {
        super.layout()
        positionButtons()
    }

    private func positionButtons() {
        guard let window else { return }
        let fullScreen = window.styleMask.contains(.fullScreen)
        if lastFullScreen != fullScreen {
            lastFullScreen = fullScreen
            onFullScreen?(fullScreen)
        }
        guard !fullScreen else { return }
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        guard buttons.count == 3, let container = buttons[0].superview?.superview else { return }
        let buttonHeight = buttons[0].frame.height
        let height = centerY * 2
        var frame = container.frame
        if abs(frame.height - height) > 0.5 || abs(frame.origin.y - (window.frame.height - height)) > 0.5 {
            frame.size.height = height
            frame.origin.y = window.frame.height - height
            container.frame = frame
        }
        let spacing = max(20, buttons[1].frame.minX - buttons[0].frame.minX)
        for (index, button) in buttons.enumerated() {
            let origin = NSPoint(x: leading + CGFloat(index) * spacing, y: (height - buttonHeight) / 2)
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}

/// Flaten bak toppfeltet: dra for å flytte vinduet, dobbeltklikk for å zoome (systeminnstillingen gjelder).
struct MacWindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> MacDragView { MacDragView() }
    func updateNSView(_ view: MacDragView, context: Context) {}
}

final class MacDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window.miniaturize(nil)
            case "None": break
            default: window.zoom(nil)
            }
        } else {
            window.performDrag(with: event)
        }
    }
}

// MARK: - Varsler

struct MacToastView: View {
    @Environment(MacRouter.self) private var router

    var body: some View {
        if let toast = router.toast {
            HStack(spacing: 10) {
                Image(systemName: symbol(toast.tone))
                    .foregroundStyle(color(toast.tone))
                Text(toast.text)
                    .font(.web(WebUI.fsControl, .medium))
                    .foregroundStyle(WebUI.text)
            }
            .padding(.horizontal, 18)
            .frame(height: 44)
            .webPopSurface(cornerRadius: 22)
            .padding(.bottom, 28)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
    }

    private func symbol(_ tone: MacToast.Tone) -> String {
        switch tone {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .error: "exclamationmark.circle.fill"
        }
    }

    private func color(_ tone: MacToast.Tone) -> Color {
        switch tone {
        case .info: WebUI.info
        case .success: WebUI.success
        case .error: WebUI.danger
        }
    }
}
#endif
