import SwiftUI

// MARK: - Navigation

enum LibraryKind: String, Hashable, Sendable {
    case movies, shows

    var itemType: String { self == .movies ? "movie" : "show" }
    var title: String { self == .movies ? "Filmer" : "Serier" }
}

enum Route: Hashable {
    case item(String)
    case person(String)
    case library(LibraryKind, genre: String?)
}

/// Pushes a route on the enclosing tab's NavigationStack (used from context menus).
struct NavigateAction {
    var action: (Route) -> Void = { _ in }
    func callAsFunction(_ route: Route) { action(route) }
}

private struct NavigateActionKey: EnvironmentKey {
    static let defaultValue = NavigateAction()
}

extension EnvironmentValues {
    var navigate: NavigateAction {
        get { self[NavigateActionKey.self] }
        set { self[NavigateActionKey.self] = newValue }
    }
}

struct RouteDestination: View {
    let route: Route

    var body: some View {
        #if os(iOS)
        // iPad og iPhone: sveip fra venstre kant går tilbake også når tilbakeknappen eller navigasjonslinjen er skjult
        // (EdgeSwipeBack.swift). Spilleren vises modalt over stakken og merker ingenting.
        destination.skjoldSwipeBack()
        #else
        destination
        #endif
    }

    @ViewBuilder
    private var destination: some View {
        switch route {
        case .item(let id):
            #if os(tvOS)
            TVDetailView(itemId: id)
            #else
            // iOS 18+: zooms out of the poster that was tapped (Motion.swift); a normal push otherwise.
            DetailView(itemId: id).skjoldZoomDestination(id)
            #endif
        case .person(let id):
            #if os(tvOS)
            // Room for the collapsed side menu on the left (TVNavigation.swift).
            PersonView(personId: id).safeAreaPadding(.leading, TVChrome.rail - TVChrome.gutter)
            #else
            PersonView(personId: id)
            #endif
        case .library(let kind, let genre):
            #if os(tvOS)
            LibraryView(kind: kind, initialGenre: genre).safeAreaPadding(.leading, TVChrome.rail - TVChrome.gutter)
            #else
            LibraryView(kind: kind, initialGenre: genre, pushed: true)
            #endif
        }
    }
}

/// Navigasjonsstakkene til fanene, eid av beholderen over fanelinjen (PhoneMainView). Når vinduet bytter mellom smal og
/// bred visning (iPhone Duo brettes ut eller sammen, delt skjerm på iPad), bytter appen fra fanelinjen (CompactTabs) til
/// iPad-fanene (RegularTabs). Da bygges stakkene på nytt, men sidene du hadde åpne står her og kommer tilbake.
@MainActor
@Observable
final class TabPaths {
    private var paths: [AppTab: NavigationPath] = [:]

    func path(_ tab: AppTab) -> NavigationPath { paths[tab] ?? NavigationPath() }
    func set(_ path: NavigationPath, for tab: AppTab) { paths[tab] = path }
}

/// One NavigationStack per tab, with its own path and route destinations.
struct TabRoot<Content: View>: View {
    @Environment(AppModel.self) private var model
    private let content: Content
    /// Fanen stakken hører til når spilleren ber om en side (`AppModel.openItemRequest`). Bare fanenes egne stakker
    /// har den; stakker i ark og lignende lar forespørselen være.
    private let routeTab: AppTab?
    /// Fanenes stakker (TabPaths) når de finnes; ellers en egen stakk (ark og lignende).
    @Environment(TabPaths.self) private var tabPaths: TabPaths?
    @State private var localPath = NavigationPath()
    /// Poster → detail zoom transition (iOS 18+) within this stack.
    @Namespace private var zoomNamespace

    init(routeTab: AppTab? = nil, @ViewBuilder content: () -> Content) {
        self.routeTab = routeTab
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: pathBinding) {
            content
                .navigationDestination(for: Route.self) { route in
                    RouteDestination(route: route)
                }
        }
        #if os(iOS)
        // Serie, sesong, episode eller film fra tittelen i spilleren: åpnes i fanen som vises bak spilleren.
        .onChange(of: model.openItemRequest) { _, request in
            guard let request, model.openItemRequest == request, let routeTab,
                  routeTab == model.selectedTab else { return }
            model.openItemRequest = nil
            pathBinding.wrappedValue.append(Route.item(request.itemId))
        }
        // Minispilleren (spilleren lukket uten å stoppe, MiniPlayer.swift) eller Chromecast-minikontrollen / «Fortsett
        // på telefonen» – aldri begge. Over fanelinjen på iPhone, nederst på iPad (fanelinjen står øverst der).
        // En safe-area-innfelling (ikke .tabViewBottomAccessory), så den kan komme og gå uten at TabView-en og
        // navigasjonsstakkene bygges på nytt.
        .safeAreaInset(edge: .bottom, spacing: 0) { BottomPlayerSlot() }
        #endif
        .environment(\.navigate, NavigateAction { route in pathBinding.wrappedValue.append(route) })
        .environment(\.skjoldZoomNamespace, zoomNamespace)
        #if os(iOS)
        // iPhone-detaljsiden: ✕ på den første siden over fanen, ‹ lenger inn (som Plex)
        .environment(\.navigationDepth, pathBinding.wrappedValue.count)
        #endif
    }

    private var pathBinding: Binding<NavigationPath> {
        if let routeTab, let tabPaths {
            return Binding(get: { tabPaths.path(routeTab) }, set: { tabPaths.set($0, for: routeTab) })
        }
        return $localPath
    }
}

// MARK: - Main containers

struct MainView: View {
    var body: some View {
        #if os(macOS)
        MacMainView()
        #elseif os(tvOS)
        TVMainView()
        #else
        PhoneMainView()
        #endif
    }
}

#if os(iOS)
private struct PhoneMainView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(AppModel.self) private var model
    @State private var cast = CastManager.shared
    /// Fanenes stakker overlever bytte mellom smal og bred visning (se TabPaths).
    @State private var tabPaths = TabPaths()

    var body: some View {
        // The phone screens are shared with iPad; PhoneMetrics picks margins and artwork sizes from the width class
        let _ = { PhoneMetrics.regular = sizeClass != .compact }()
        Group {
            if sizeClass == .compact {
                CompactTabs()
            } else {
                RegularTabs()
            }
        }
        .environment(tabPaths)
        .animation(Motion.standard, value: cast.showsMiniPlayer)
        // Expanded Chromecast controller (opened from the mini-controller)
        .sheet(isPresented: Binding(get: { cast.showExpanded }, set: { cast.showExpanded = $0 })) {
            CastExpandedView()
                .environment(model)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// iPhone som Plex (eierens ønske 1.12.2026): systemets flytende fanelinje i Liquid Glass nederst (iOS 26), med de samme
/// fanene som iPad – Hjem, Filmer, Serier, For deg og Kalender. Valgt fane står i den mørke pillen med gult ikon og
/// gul tekst (Plex-gult, målt i eierens skjermbilde: 236, 170, 32). Søk, Cast, favoritter og profilen (Se sammen,
/// nedlastinger, innstillinger) ligger oppe til høyre på hver side.
private struct CompactTabs: View {
    @Environment(AppModel.self) private var model

    static let tabs: [AppTab] = [.home, .movies, .shows, .discover, .calendar]

    var body: some View {
        @Bindable var model = model
        Group {
            if #available(iOS 18, *) {
                TabView(selection: $model.selectedTab) {
                    ForEach(Self.tabs) { tab in
                        Tab(value: tab) {
                            TabRoot(routeTab: tab) { page(tab) }
                        } label: {
                            // Tynne ikoner som Plex, ikke de fylte systemet ellers bruker i fanelinjen
                            Label {
                                Text(tab.title)
                            } icon: {
                                Image(systemName: tab.padSymbol).environment(\.symbolVariants, .none)
                            }
                        }
                    }
                }
            } else {
                TabView(selection: $model.selectedTab) {
                    ForEach(Self.tabs) { tab in
                        TabRoot(routeTab: tab) { page(tab) }
                            .tabItem { Label(tab.title, systemImage: tab.padSymbol) }
                            .tag(tab)
                    }
                }
            }
        }
        .tint(PadPlexColor.highlight)
        // iOS 26: fanelinjen krymper til én rund glassknapp med fanen du er i når du ruller nedover, og kommer tilbake
        // når du ruller opp (eierens ønske 12.12.2026)
        .skjoldMinimizeTabBarOnScroll()
        .skjoldValgHaptikk(model.selectedTab)
        // Direkte-TV fra profilmenyen (fanelinjen har ikke plass til en sjette fane)
        .sheet(isPresented: $model.showLiveTV) {
            TabRoot {
                LiveTVScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Ferdig") { model.showLiveTV = false }
                        }
                    }
                    .inlineNavigationTitle()
            }
            .environment(model)
        }
        .onAppear { model.selectedTab = Self.resolve(model.selectedTab) }
        .onChange(of: model.selectedTab) { _, tab in
            let resolved = Self.resolve(tab)
            if resolved != tab { model.selectedTab = resolved }
        }
    }

    /// «Biblioteker» (eldre lagrede valg) er Filmer; søk, nedlastinger og innstillinger åpnes fra toppen av Hjem.
    static func resolve(_ tab: AppTab) -> AppTab {
        switch tab {
        case .home, .movies, .shows, .discover, .calendar: tab
        case .libraries: .movies
        default: .home
        }
    }

    @ViewBuilder
    private func page(_ tab: AppTab) -> some View {
        switch tab {
        case .movies: LibraryView(kind: .movies).modifier(PhoneTabChrome())
        case .shows: LibraryView(kind: .shows).modifier(PhoneTabChrome())
        case .discover: DiscoverView()
        case .calendar: CalendarView()
        default: PhoneHomeView()
        }
    }
}

/// iPad: systemets flytende fanelinje i Liquid Glass øverst, med søk og uten sidepanel (PadTabs.swift).
private struct RegularTabs: View {
    var body: some View {
        PadTabsView()
    }
}
#endif

#if os(tvOS)
/// Apple TV: the collapsible glass side menu over one NavigationStack per destination (see TVNavigation.swift).
private struct TVMainView: View {
    var body: some View {
        TVRootView()
    }
}
#endif

#if os(macOS)
/// Mac: en kopi av webklienten i appform (eierens ønske 01.12.2026) – toppfelt, sidepanel og sidene i Shared/Mac/.
private struct MacMainView: View {
    var body: some View {
        MacWebShell()
    }
}
#endif

#if os(iOS)
extension View {
    /// Fanelinjen krymper når innholdet rulles nedover (iOS 26, Liquid Glass). Eldre iOS: uendret.
    @ViewBuilder
    func skjoldMinimizeTabBarOnScroll() -> some View {
        if #available(iOS 26, *) {
            tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}
#endif
