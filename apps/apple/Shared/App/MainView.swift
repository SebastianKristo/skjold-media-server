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
            DetailView(itemId: id)
            #endif
        case .person(let id):
            PersonView(personId: id)
        case .library(let kind, let genre):
            LibraryView(kind: kind, initialGenre: genre)
        }
    }
}

/// One NavigationStack per tab, with its own path and route destinations.
/// Navigation depth of a TabRoot (0 = the tab's root screen).
struct TabDepthKey: PreferenceKey {
    static let defaultValue = 0
    static func reduce(value: inout Int, nextValue: () -> Int) { value = max(value, nextValue()) }
}

struct TabRoot<Content: View>: View {
    private let content: Content
    @State private var path = NavigationPath()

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
        // iPad: the floating tab bar is hidden on pushed pages (details, lists)
        .preference(key: TabDepthKey.self, value: path.count)
        #if os(iOS)
        // Chromecast mini-controller / «Fortsett på telefonen» above the tab bar. A safe-area inset (rather than
        // .tabViewBottomAccessory) so it can come and go without rebuilding the TabView and its navigation stacks.
        .safeAreaInset(edge: .bottom, spacing: 0) { CastMiniPlayerSlot() }
        #endif
        .environment(\.navigate, NavigateAction { route in path.append(route) })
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
                PadTabs()
            }
        }
        .animation(.spring(duration: 0.35), value: cast.showsMiniPlayer)
        // Expanded Chromecast controller (opened from the mini-controller)
        .sheet(isPresented: Binding(get: { cast.showExpanded }, set: { cast.showExpanded = $0 })) {
            CastExpandedView()
                .environment(model)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// iPad: the same screens as iPhone (Hjem / Biblioteker / For deg / Kalender), larger, with a floating glass capsule
/// at the bottom (Plex-like iPad layout). Every tab keeps its own navigation stack; the bar hides on pushed pages.
private struct PadTabs: View {
    @Environment(AppModel.self) private var model
    @State private var depth: [AppTab: Int] = [:]
    private let tabs: [AppTab] = [.home, .libraries, .discover, .calendar]

    var body: some View {
        @Bindable var model = model
        let selected = tabs.contains(model.selectedTab) ? model.selectedTab : .home
        ZStack {
            ForEach(tabs, id: \.self) { tab in
                TabRoot { root(tab) }
                    .onPreferenceChange(TabDepthKey.self) { depth[tab] = $0 }
                    .opacity(selected == tab ? 1 : 0)
                    .allowsHitTesting(selected == tab)
                    .accessibilityHidden(selected != tab)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if (depth[selected] ?? 0) == 0 {
                PadTabBar(tabs: tabs, selection: $model.selectedTab)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: depth[selected] ?? 0)
        .onAppear {
            if !tabs.contains(model.selectedTab) { model.selectedTab = .home }
        }
    }

    @ViewBuilder
    private func root(_ tab: AppTab) -> some View {
        switch tab {
        case .libraries: LibrariesView()
        case .discover: DiscoverView()
        case .calendar: CalendarView()
        default: PhoneHomeView()
        }
    }
}

/// Floating Liquid Glass capsule with icon + label per tab; the selected tab in Skjold gold.
private struct PadTabBar: View {
    let tabs: [AppTab]
    @Binding var selection: AppTab
    @Namespace private var namespace

    var body: some View {
        GlassGroup(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(tabs, id: \.self) { tab in
                    let isOn = tab == selection
                    Button {
                        withAnimation(.spring(duration: 0.3)) { selection = tab }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.symbol)
                                .font(.system(size: 19, weight: .semibold))
                                .symbolVariant(isOn ? .fill : .none)
                            Text(tab.title)
                                .font(.system(size: 17, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isOn ? Theme.accent : Color.white)
                        .padding(.horizontal, 20)
                        .frame(height: 52)
                        .background {
                            if isOn {
                                Capsule().fill(Color.white.opacity(0.12)).matchedGeometryEffect(id: "tab", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(5)
            .skjoldGlass(in: Capsule(), interactive: true)
        }
        .frame(maxWidth: .infinity)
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
                Tab(AppTab.home.title, systemImage: AppTab.home.symbol, value: AppTab.home) {
                    TabRoot { HomeView() }
                }
                TabSection("Bibliotek") {
                    Tab(AppTab.movies.title, systemImage: AppTab.movies.symbol, value: AppTab.movies) {
                        TabRoot { LibraryView(kind: .movies) }
                    }
                    Tab(AppTab.shows.title, systemImage: AppTab.shows.symbol, value: AppTab.shows) {
                        TabRoot { LibraryView(kind: .shows) }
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
                Tab(AppTab.downloads.title, systemImage: AppTab.downloads.symbol, value: AppTab.downloads) {
                    TabRoot { DownloadsView() }
                }
                Tab(AppTab.settings.title, systemImage: AppTab.settings.symbol, value: AppTab.settings) {
                    TabRoot { SettingsView() }
                }
                .defaultVisibility(.hidden, for: .tabBar)
                Tab(value: AppTab.search, role: .search) {
                    TabRoot { SearchView() }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .tabViewSidebarHeader {
                SidebarHeader()
            }
            .skjoldTabBarMinimizesOnScroll()
        } else {
            TabView(selection: $model.selectedTab) {
                TabRoot { HomeView() }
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
/// Apple TV: floating top bar (Skjold mark + wordmark, centered glass tab capsule, search + avatar) over one
/// NavigationStack per tab. The bar hides while a page is pushed; Menu on a tab root moves focus to the bar.
private struct TVMainView: View {
    @Environment(AppModel.self) private var model
    @State private var paths: [AppTab: NavigationPath] = [:]
    @State private var showSearch = false
    @FocusState private var barFocus: TVBarItem?

    private var tab: AppTab {
        TVTopBar.tabs.contains(model.selectedTab) ? model.selectedTab : .home
    }

    var body: some View {
        let tab = self.tab
        let isPushed = !(paths[tab]?.isEmpty ?? true)
        ZStack(alignment: .top) {
            TVTabStack(path: pathBinding(tab)) {
                TVRootContent(tab: tab)
            }
            .id(tab)
            if !isPushed {
                TVTopBar(selected: tab, focus: $barFocus,
                         onSearch: { showSearch = true },
                         onAvatar: { model.showProfilePicker = true })
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea(edges: .horizontal)
        .background(Brand.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.25), value: isPushed)
        .onExitCommand(perform: isPushed || barFocus != nil ? nil : { barFocus = .tab(tab) })
        .onChange(of: barFocus) { _, item in
            // Like the system tab bar: moving focus across the tabs switches the content.
            if case .tab(let next)? = item, next != model.selectedTab { model.selectedTab = next }
        }
        .fullScreenCover(isPresented: $showSearch) {
            TabRoot { SearchView() }
                .background(Brand.background.ignoresSafeArea())
                .environment(model)
        }
    }

    private func pathBinding(_ tab: AppTab) -> Binding<NavigationPath> {
        Binding(get: { paths[tab] ?? NavigationPath() }, set: { paths[tab] = $0 })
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
        }
    }
}
#endif

// MARK: - Sidebar header (iPad + Mac)

/// Logo + server name at the top of the glass sidebar.
struct SidebarHeader: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            BrandMark(height: 18)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Brand.card))
            VStack(alignment: .leading, spacing: 1) {
                Text("Skjold Media").font(.sora(16, .semibold, relativeTo: .headline))
                Text(model.serverInfo?.name ?? "Medieserver")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if !model.network.isConnected {
                Image(systemName: "wifi.slash")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Frakoblet")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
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
