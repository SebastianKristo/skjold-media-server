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
            LibraryView(kind: kind, initialGenre: genre)
            #endif
        }
    }
}

/// One NavigationStack per tab, with its own path and route destinations.
struct TabRoot<Content: View>: View {
    private let content: Content
    @State private var path = NavigationPath()
    /// Poster → detail zoom transition (iOS 18+) within this stack.
    @Namespace private var zoomNamespace

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationDestination(for: Route.self) { route in
                    RouteDestination(route: route)
                }
        }
        #if os(iOS)
        // Chromecast mini-controller / «Fortsett på telefonen» above the tab bar. A safe-area inset (rather than
        // .tabViewBottomAccessory) so it can come and go without rebuilding the TabView and its navigation stacks.
        .safeAreaInset(edge: .bottom, spacing: 0) { CastMiniPlayerSlot() }
        #endif
        .environment(\.navigate, NavigateAction { route in path.append(route) })
        .environment(\.skjoldZoomNamespace, zoomNamespace)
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

/// iPhone: Plex-structure + Silo-style – Hjem / Biblioteker / For deg / Kalender in the floating glass tab bar.
/// Search, AirPlay and the profile (downloads, settings) live in each screen's header.
private struct CompactTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if #available(iOS 18, *) {
                TabView(selection: $model.selectedTab) {
                    Tab(AppTab.home.title, systemImage: AppTab.home.symbol, value: AppTab.home) {
                        TabRoot { PhoneHomeView() }
                    }
                    Tab(AppTab.libraries.title, systemImage: AppTab.libraries.symbol, value: AppTab.libraries) {
                        TabRoot { LibrariesView() }
                    }
                    Tab(AppTab.discover.title, systemImage: AppTab.discover.symbol, value: AppTab.discover) {
                        TabRoot { DiscoverView() }
                    }
                    Tab(AppTab.calendar.title, systemImage: AppTab.calendar.symbol, value: AppTab.calendar) {
                        TabRoot { CalendarView() }
                    }
                }
            } else {
                TabView(selection: $model.selectedTab) {
                    legacyTab(.home) { PhoneHomeView() }
                    legacyTab(.libraries) { LibrariesView() }
                    legacyTab(.discover) { DiscoverView() }
                    legacyTab(.calendar) { CalendarView() }
                }
            }
        }
        .onAppear {
            if ![AppTab.home, .libraries, .discover, .calendar].contains(model.selectedTab) { model.selectedTab = .home }
        }
    }

    private func legacyTab<Content: View>(_ tab: AppTab, @ViewBuilder content: () -> Content) -> some View {
        TabRoot { content() }
            .tabItem { Label(tab.title, systemImage: tab.symbol) }
            .tag(tab)
    }
}

/// iPad: the same tabs become a floating glass sidebar with sections; artwork extends underneath it.
private struct RegularTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if #available(iOS 18, *) {
            TabView(selection: $model.selectedTab) {
                // Plex-like home (large posters, «Fortsett å se», «Nylig lagt til i …») under the floating glass tab bar
                Tab(AppTab.home.title, systemImage: AppTab.home.symbol, value: AppTab.home) {
                    TabRoot { PhoneHomeView() }
                }
                TabSection("Bibliotek") {
                    Tab(AppTab.movies.title, systemImage: AppTab.movies.symbol, value: AppTab.movies) {
                        TabRoot { LibraryView(kind: .movies).modifier(PadTabChrome()) }
                    }
                    Tab(AppTab.shows.title, systemImage: AppTab.shows.symbol, value: AppTab.shows) {
                        TabRoot { LibraryView(kind: .shows).modifier(PadTabChrome()) }
                    }
                }
                TabSection("Oppdag") {
                    Tab(AppTab.discover.title, systemImage: AppTab.discover.symbol, value: AppTab.discover) {
                        TabRoot { DiscoverView() }
                    }
                    Tab(AppTab.calendar.title, systemImage: AppTab.calendar.symbol, value: AppTab.calendar) {
                        TabRoot { CalendarView() }
                    }
                }
                // «Se sammen» (watch party): start or join a room, then watch together.
                Tab(AppTab.party.title, systemImage: AppTab.party.symbol, value: AppTab.party) {
                    TabRoot { PartyScreen() }
                }
                Tab(AppTab.downloads.title, systemImage: AppTab.downloads.symbol, value: AppTab.downloads) {
                    TabRoot { DownloadsView().modifier(PadTabChrome()) }
                }
                Tab(AppTab.settings.title, systemImage: AppTab.settings.symbol, value: AppTab.settings) {
                    TabRoot { SettingsView().modifier(PadTabChrome()) }
                }
                .defaultVisibility(.hidden, for: .tabBar)
                Tab(value: AppTab.search, role: .search) {
                    TabRoot { SearchView() }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .tabViewSidebarHeader {
                // The sidebar header is hosted on its own by UIKit (and rebuilt on rotation) – it does not inherit the
                // environment, so pass the model explicitly (TestFlight crash 30.11.2026: rotating the iPad)
                SidebarHeader(liftsIntoBar: true)
                    .environment(model)
            }
            .skjoldTabBarMinimizesOnScroll()
        } else {
            TabView(selection: $model.selectedTab) {
                TabRoot { PhoneHomeView() }
                    .tabItem { Label(AppTab.home.title, systemImage: AppTab.home.symbol) }
                    .tag(AppTab.home)
                TabRoot { LibraryView(kind: .movies) }
                    .tabItem { Label(AppTab.movies.title, systemImage: AppTab.movies.symbol) }
                    .tag(AppTab.movies)
                TabRoot { LibraryView(kind: .shows) }
                    .tabItem { Label(AppTab.shows.title, systemImage: AppTab.shows.symbol) }
                    .tag(AppTab.shows)
                TabRoot { DownloadsView() }
                    .tabItem { Label(AppTab.downloads.title, systemImage: AppTab.downloads.symbol) }
                    .tag(AppTab.downloads)
                TabRoot { SearchView() }
                    .tabItem { Label(AppTab.search.title, systemImage: AppTab.search.symbol) }
                    .tag(AppTab.search)
            }
        }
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
private struct MacMainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                Section("Bibliotek") {
                    row(.home)
                    row(.movies)
                    row(.shows)
                }
                Section("Oppdag") {
                    row(.discover)
                    row(.calendar)
                }
                Section("Mer") {
                    row(.search)
                    row(.party)
                    row(.downloads)
                    row(.settings)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
            .navigationTitle(model.serverInfo?.name ?? "Skjold")
            // macOS 26: the sidebar floats as Liquid Glass over the content; the header sits on top.
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarHeader().padding(.horizontal, 10).padding(.bottom, 6)
            }
        } detail: {
            TabRoot { content(for: model.selectedTab) }
                .id(model.selectedTab)
                .modifier(TransparentWindowToolbar())
        }
    }

    private var selection: Binding<AppTab?> {
        Binding(get: { model.selectedTab }, set: { if let value = $0 { model.selectedTab = value } })
    }

    private func row(_ tab: AppTab) -> some View {
        Label(tab.title, systemImage: tab.symbol).tag(tab)
    }

    @ViewBuilder
    private func content(for tab: AppTab) -> some View {
        switch tab {
        case .home: HomeView()
        case .movies: LibraryView(kind: .movies)
        case .shows: LibraryView(kind: .shows)
        case .search: SearchView()
        case .downloads: DownloadsView()
        case .settings: SettingsView()
        case .libraries: LibrariesView()
        case .discover: DiscoverView()
        case .calendar: CalendarView()
        case .party: PartyScreen()
        }
    }
}
#endif

// MARK: - Sidebar header (iPad + Mac)

/// Logo + server name at the top of the glass sidebar.
struct SidebarHeader: View {
    @Environment(AppModel.self) private var model

    /// iPad (eierens ønske 30.11.2026): det skrevne merket (Vifte + SKJOLD) står på samme linje som knappen som
    /// skjuler sidepanelet. Overskriften ligger under navigasjonslinjen, så den løftes opp dit og tar ikke plass.
    var liftsIntoBar = false
    private var lift: CGFloat { liftsIntoBar ? 58 : 0 }

    var body: some View {
        HStack(spacing: 10) {
            BrandWordmark(height: 19)
                .accessibilityLabel("Skjold Media – \(model.serverInfo?.name ?? "medieserver")")
            Spacer(minLength: 0)
            if !model.network.isConnected {
                Image(systemName: "wifi.slash")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Frakoblet")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .offset(y: -lift)
        .padding(.bottom, liftsIntoBar ? -lift + 8 : 0)
        .accessibilityElement(children: .combine)
    }
}

#if os(macOS)
/// Lets hero artwork run up behind the (glass) window toolbar on macOS 15+.
private struct TransparentWindowToolbar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            content
        }
    }
}
#endif
