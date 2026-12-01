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
        // iPad: kantsveip går tilbake også når systemets tilbakeknapp er skjult (EdgeSwipeBack.swift)
        destination.skjoldEdgeSwipeBack(enabled: PhoneMetrics.regular)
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

/// One NavigationStack per tab, with its own path and route destinations.
struct TabRoot<Content: View>: View {
    @Environment(AppModel.self) private var model
    private let content: Content
    /// iPad: fanen stakken hører til, så kapselen nederst kan skjules når en side er lagt på (PadTabs.swift).
    private let tab: AppTab?
    @State private var path = NavigationPath()
    /// Poster → detail zoom transition (iOS 18+) within this stack.
    @Namespace private var zoomNamespace

    init(tab: AppTab? = nil, @ViewBuilder content: () -> Content) {
        self.tab = tab
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationDestination(for: Route.self) { route in
                    RouteDestination(route: route)
                }
                // iPad: når roten vises igjen, skal kapselen nederst alltid tilbake. onChange(path.count) alene
                // bommet av og til (kapselen ble borte på Hjem, 1.12.2026), f.eks. når en side ble lukket med sveip
                // eller zoom mens fanen byttet.
                .onAppear { if let tab { model.setPadPushed(tab, !path.isEmpty) } }
                .onDisappear { if let tab, !path.isEmpty { model.setPadPushed(tab, true) } }
        }
        .onChange(of: path.count) { _, depth in
            if let tab { model.setPadPushed(tab, depth > 0) }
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

/// iPad (eierens ønske 1.12.2026): som Plex – ingen sidepanel og ingen fanelinje øverst, bare den flytende kapselen
/// nederst (PadTabs.swift).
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
