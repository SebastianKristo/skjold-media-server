#if os(iOS)
import SwiftUI

// iPad (eierens ønske 3.12.2026): Apples egen fanelinje, ikke en egen kapsel. Systemets `TabView` med `.tabBarOnly`
// tegner den flytende fanelinjen øverst i Liquid Glass på iPadOS 26: fanene som tekst, den valgte i en mørk pille med
// Skjold-gull tekst (`.tint`), søk (forstørrelsesglasset) og en «›» når fanene ikke får plass.
//
// Ingen sidepanel (eierens ønske etter TestFlight 3.12.2026: «den skal ikke ha sidebar»): ingen sidepanelknapp og ingen
// `.sidebarAdaptable`. Se sammen, Nedlastinger og Innstillinger ligger under profilbildet oppe til høyre, som før
// systemfanelinjen, og åpnes som ark (PhoneHeaderActions og PartyPresenter). Hopp til `.downloads`, `.settings` eller
// `.party` fra andre steder i appen (for eksempel «Gå til nedlastinger») blir de samme arkene.
//
// Alt står på én rad, som før (eierens ønske 3.12.2026): logoen til venstre, fanelinjen i midten og ikonkapselen og
// profilbildet til høyre, på fanelinjens høyde. Navigasjonslinjen er skjult på fanenes forsider, så den ikke legger en
// rad til under fanelinjen; logoen og ikonene ligger over innholdet (PadTopRow i PhoneScreens.swift).
//
// Hver fane har sin egen navigasjonsstakk (TabRoot i MainView.swift). Detaljsidene, personsiden og biblioteksidene
// åpnet fra en sjanger skjuler fanelinjen selv (`.toolbar(.hidden, for: .tabBar)`), som systemet gjør i Apples apper.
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
}

/// Alle fanene på iPad.
struct PadTabsView: View {
    @Environment(AppModel.self) private var model
    /// Smal iPad (stående): fanelinjen tar det meste av raden, så raden ved siden av viser færre ting (PadTopRow).
    @State private var narrow = false
    /// Nedlastinger og Innstillinger når noe i appen hopper dit (`model.selectedTab = .downloads`).
    @State private var moreSheet: PhoneSheet?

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
        .onAppear {
            // Ved oppstart åpnes ingen ark: et eldre lagret valg (Nedlastinger, Innstillinger) blir Hjem
            let resolved = PadTabsView.resolve(model.selectedTab, liveTV: model.liveTVEnabled)
            if resolved != model.selectedTab { model.selectedTab = resolved }
        }
        .onChange(of: model.selectedTab) { old, _ in resolveSelection(from: old) }
        .onChange(of: model.liveTVEnabled) { _, _ in resolveSelection(from: .home) }
        .modifier(PhoneSheetHost(sheet: $moreSheet))
    }

    /// «Biblioteker» (eldre lagrede valg) er Filmer, og Direkte-TV uten kanaler er Hjem. Se sammen, Nedlastinger og
    /// Innstillinger er ikke faner: arket åpnes, og fanen man kom fra blir stående.
    private func resolveSelection(from previous: AppTab) {
        let tab = model.selectedTab
        switch tab {
        case .downloads, .settings, .party:
            model.selectedTab = PadTabsView.isTab(previous, liveTV: model.liveTVEnabled) ? previous : .home
            switch tab {
            case .downloads: moreSheet = .downloads
            case .settings: moreSheet = .settings
            default: PartySession.shared.show()
            }
        default:
            let resolved = PadTabsView.resolve(tab, liveTV: model.liveTVEnabled)
            if resolved != tab { model.selectedTab = resolved }
        }
    }

    static func resolve(_ tab: AppTab, liveTV: Bool) -> AppTab {
        switch tab {
        case .libraries: .movies
        case .livetv: liveTV ? .livetv : .home
        case .downloads, .settings, .party: .home
        default: tab
        }
    }

    /// Fanene i fanelinjen (med søk).
    static func isTab(_ tab: AppTab, liveTV: Bool) -> Bool {
        tab == .search || PadTabItems.bar.contains(tab) || (liveTV && tab == .livetv)
    }
}

/// iPadOS 18 og nyere: systemets flytende fanelinje, uten sidepanel (`.tabBarOnly`).
@available(iOS 18, *)
private struct SystemPadTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            ForEach(PadTabItems.bar(model)) { tab in
                Tab(tab.title, systemImage: tab.padSymbol, value: tab) {
                    PadTabPage(tab: tab)
                }
            }
            Tab(value: AppTab.search, role: .search) {
                PadSearchTab()
            }
        }
        .tabViewStyle(.tabBarOnly)
        .skjoldValgHaptikk(model.selectedTab)
    }
}

/// iPadOS 17: systemets vanlige fanelinje (nederst).
private struct LegacyPadTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            ForEach(PadTabItems.bar(model) + [.search]) { tab in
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
        .skjoldValgHaptikk(model.selectedTab)
    }
}

/// Innholdet i én fane, med egen navigasjonsstakk.
private struct PadTabPage: View {
    let tab: AppTab

    var body: some View {
        TabRoot(routeTab: tab) {
            page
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
        default: PhoneHomeView()
        }
    }
}

private struct PadNarrowBarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// iPad: skjermen er smal (stående), så raden ved siden av fanelinjen viser bare merket, ikonene og profilbildet.
    var padNarrowBar: Bool {
        get { self[PadNarrowBarKey.self] }
        set { self[PadNarrowBarKey.self] = newValue }
    }
}

extension AppTab {
    /// Ikonene i fanelinjen (SF Symbols, egne – ikke Plex' ikoner).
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
