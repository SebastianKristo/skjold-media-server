#if os(iOS)
import SwiftUI

// iPad (eierens ønske 3.12.2026): Apples egen fanelinje, ikke en egen kapsel. Systemets `TabView` med
// `.sidebarAdaptable` tegner den flytende fanelinjen øverst i Liquid Glass på iPadOS 26: sidepanelknappen helt til
// venstre, fanene som tekst, den valgte i en mørk pille med Skjold-gull tekst (`.tint`), søk (forstørrelsesglasset) og
// en «›» når fanene ikke får plass. Sidepanelknappen gjør linjen om til et sidepanel med de samme fanene og «Mer»
// (Nedlastinger, Se sammen og Innstillinger). Appen åpner alltid med fanelinjen: iPadOS 26 viser ellers sidepanelet
// når skjermen er bred nok (liggende), så det skjules én gang ved oppstart (PadSidebarAtLaunch).
//
// Hver fane har sin egen navigasjonsstakk (TabRoot i MainView.swift). Detaljsidene, personsiden og biblioteksidene
// åpnet fra en sjanger skjuler fanelinjen selv (`.toolbar(.hidden, for: .tabBar)`), som systemet gjør i Apples apper.
// Logoen, aktivitet, Cast, favoritter og profilbildet står i navigasjonslinjen på hver fane (padTopRow i
// PhoneScreens.swift), på samme rad som fanelinjen.
//
// iPadOS 17: systemets vanlige fanelinje nederst som reserve.

/// Fanene i fanelinjen. «Direkte-TV» står mellom Serier og For deg når serveren har kanaler (som på web, eierens ønske
/// 2.12.2026). Søk er en egen fane til høyre (`Tab(role: .search)`).
enum PadTabItems {
    static let bar: [AppTab] = [.home, .movies, .shows, .discover, .calendar]

    @MainActor
    static func bar(_ model: AppModel) -> [AppTab] {
        model.liveTVEnabled ? [.home, .movies, .shows, .livetv, .discover, .calendar] : bar
    }

    /// I sidepanelet under «Mer» (ikke i fanelinjen). Nås også fra profilmenyen oppe til høyre.
    static let more: [AppTab] = [.downloads, .party, .settings]
}

/// Alle fanene på iPad.
struct PadTabsView: View {
    @Environment(AppModel.self) private var model
    /// Smal iPad (stående): fanelinjen tar det meste av raden, så navigasjonslinjen viser færre ting (padTopRow).
    @State private var narrow = false

    var body: some View {
        Group {
            if #available(iOS 18, *) {
                SystemPadTabs()
            } else {
                LegacyPadTabs()
            }
        }
        .tint(PadPlexColor.highlight)
        .environment(\.padNarrowBar, narrow)
        .onGeometryChange(for: Bool.self) { $0.size.width < 1100 } action: { narrow = $0 }
        .onAppear { resolveSelection() }
        .onChange(of: model.selectedTab) { _, _ in resolveSelection() }
        .onChange(of: model.liveTVEnabled) { _, _ in resolveSelection() }
    }

    /// «Biblioteker» (eldre lagrede valg) er Filmer, og Direkte-TV uten kanaler er Hjem.
    private func resolveSelection() {
        let resolved = PadTabsView.resolve(model.selectedTab, liveTV: model.liveTVEnabled)
        if resolved != model.selectedTab { model.selectedTab = resolved }
    }

    static func resolve(_ tab: AppTab, liveTV: Bool) -> AppTab {
        switch tab {
        case .libraries:
            return .movies
        case .livetv:
            return liveTV ? .livetv : .home
        case .party, .settings:
            // iPadOS 17 har ikke sidepanelet; der er de ark fra profilmenyen
            if #available(iOS 18, *) { return tab }
            return .home
        default:
            return tab
        }
    }
}

/// iPadOS 18 og nyere: systemets fanelinje som kan bli sidepanel (`.sidebarAdaptable`).
@available(iOS 18, *)
private struct SystemPadTabs: View {
    @Environment(AppModel.self) private var model
    /// Fanene under «Mer» er skjult i fanelinjen og står bare i sidepanelet (`defaultVisibility`).
    @State private var customization = TabViewCustomization()

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            ForEach(PadTabItems.bar(model)) { tab in
                Tab(tab.title, systemImage: tab.padSymbol, value: tab) {
                    PadTabPage(tab: tab)
                }
                .customizationID("skjold.fane.\(tab.rawValue)")
                .customizationBehavior(.disabled, for: .sidebar, .tabBar)
            }
            Tab(value: AppTab.search, role: .search) {
                PadSearchTab()
            }
            TabSection("Mer") {
                ForEach(PadTabItems.more) { tab in
                    Tab(tab.title, systemImage: tab.symbol, value: tab) {
                        PadTabPage(tab: tab)
                    }
                    .customizationID("skjold.fane.\(tab.rawValue)")
                    .defaultVisibility(.hidden, for: .tabBar)
                }
            }
            .customizationID("skjold.mer")
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabViewCustomization($customization)
        .tabViewSidebarHeader {
            BrandWordmark(height: 22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .accessibilityLabel("Skjold Media")
        }
    }
}

/// iPadOS 17: systemets vanlige fanelinje (nederst).
private struct LegacyPadTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            ForEach(PadTabItems.bar(model) + [.search, .downloads]) { tab in
                Group {
                    if tab == .search {
                        PadSearchTab()
                    } else {
                        PadTabPage(tab: tab)
                    }
                }
                .tabItem { Label(tab.title, systemImage: tab.padSymbol) }
                .tag(tab)
            }
        }
    }
}

/// Innholdet i én fane, med egen navigasjonsstakk.
private struct PadTabPage: View {
    let tab: AppTab

    var body: some View {
        TabRoot(routeTab: tab) {
            page
        }
        .background {
            PadSidebarAtLaunch()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .movies: LibraryView(kind: .movies).modifier(PadTabChrome())
        case .shows: LibraryView(kind: .shows).modifier(PadTabChrome())
        case .discover: DiscoverView()
        case .calendar: CalendarView()
        case .livetv: LiveTVScreen().modifier(PadTabChrome())
        case .party: DemoGate(title: "Se sammen", systemImage: "person.2") { PartyScreen() }
        case .downloads:
            DemoGate(title: "Nedlastinger", systemImage: "arrow.down.circle") { DownloadsView() }
                .modifier(PadTabChrome())
        case .settings: SettingsView().modifier(PadTabChrome())
        default: PhoneHomeView()
        }
    }
}

/// Appen åpner med fanelinjen, ikke sidepanelet (eierens ønske 3.12.2026). SwiftUI-ens TabView er en
/// UITabBarController under panseret; første gang en fane vises, skjules sidepanelet der. Senere bestemmer brukeren selv
/// med sidepanelknappen.
private struct PadSidebarAtLaunch: UIViewControllerRepresentable {
    @MainActor static var done = false

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func loadView() {
            let view = UIView()
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            hideSidebarOnce()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            hideSidebarOnce()
        }

        private func hideSidebarOnce() {
            guard !PadSidebarAtLaunch.done, let tabs = tabBarController else { return }
            PadSidebarAtLaunch.done = true
            if #available(iOS 18, *) {
                tabs.sidebar.isHidden = true
            }
        }
    }
}

private struct PadNarrowBarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// iPad: skjermen er smal (stående), så navigasjonslinjen ved siden av fanelinjen viser bare ikonene og profilbildet.
    var padNarrowBar: Bool {
        get { self[PadNarrowBarKey.self] }
        set { self[PadNarrowBarKey.self] = newValue }
    }
}

extension AppTab {
    /// Ikonene i fanelinjen og sidepanelet (SF Symbols, egne – ikke Plex' ikoner).
    var padSymbol: String {
        switch self {
        case .home: "house"
        case .movies: "film"
        case .shows: "tv"
        case .calendar: "calendar"
        default: symbol
        }
    }
}
#endif
