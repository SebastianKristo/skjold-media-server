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
            DetailView(itemId: id)
        case .person(let id):
            PersonView(personId: id)
        case .library(let kind, let genre):
            LibraryView(kind: kind, initialGenre: genre)
        }
    }
}

/// One NavigationStack per tab, with its own path and route destinations.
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
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if #available(iOS 18, *) {
            // iPhone: floating Liquid Glass tab bar with a separate glass search button (role: .search)
            //         that shrinks while scrolling.
            // iPad:   the same tabs become a floating glass sidebar with sections; artwork extends
            //         underneath it (see `skjoldBackgroundExtension`).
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
                Tab(AppTab.downloads.title, systemImage: AppTab.downloads.symbol, value: AppTab.downloads) {
                    TabRoot { DownloadsView() }
                }
                // Only in the iPad sidebar – on iPhone settings open from the profile button on Home.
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
private struct TVMainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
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
            TabRoot { SearchView() }
                .tabItem { Label(AppTab.search.title, systemImage: AppTab.search.symbol) }
                .tag(AppTab.search)
            TabRoot { SettingsView() }
                .tabItem { Label(AppTab.settings.title, systemImage: AppTab.settings.symbol) }
                .tag(AppTab.settings)
        }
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
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 32, height: 32)
                .skjoldGlass(in: Circle(), tint: Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Skjold").font(.headline)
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
