#if os(iOS)
import SwiftUI

// iPad som Plex (eierens ønske 1.12.2026: «Sidepanelet skal ikke være der, Plex har det ikke»).
// Ingen sidepanel og ingen systemfanelinje: hver fane har sin egen navigasjonsstakk, og fanene velges i en flytende
// kapsel nederst på skjermen, som hos Plex på iPad. Kapselen er borte på detaljsidene (en side er lagt på stakken),
// så sveip tilbake fra venstre kant går rett tilbake.
//
// Målene er tatt med PIL fra eierens skjermbilde av Plex på samme iPad (85.webp, 1,653 px per pt).

/// Fanene i kapselen. Se sammen, Nedlastinger og Innstillinger ligger under profilbildet oppe til høyre.
enum PadTabItems {
    static let bar: [AppTab] = [.home, .movies, .shows, .discover, .calendar]
}

/// Alle fanene på iPad. En fane bygges først når den velges, og beholder stakken sin når man bytter.
struct PadTabsView: View {
    @Environment(AppModel.self) private var model
    @State private var opened: [AppTab] = [.home]

    var body: some View {
        ZStack {
            ForEach(opened) { tab in
                let selected = tab == current
                PadTabContent(tab: tab)
                    .opacity(selected ? 1 : 0)
                    .allowsHitTesting(selected)
                    .accessibilityHidden(!selected)
                    .zIndex(selected ? 1 : 0)
            }
        }
        .overlay {
            // Bunnen 20 over skjermkanten (Plex): rammen fyller hele skjermen, også den nederste sikre sonen
            PadTabBar()
                .padding(.bottom, PadTabBar.bottom)
                .offset(y: barVisible ? 0 : 24)
                .opacity(barVisible ? 1 : 0)
                .allowsHitTesting(barVisible)
                .animation(.easeInOut(duration: 0.22), value: barVisible)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .onAppear { open(current) }
        .onChange(of: model.selectedTab) { _, tab in open(PadTabsView.resolve(tab)) }
    }

    /// Søk er et ark på iPad (forstørrelsesglasset oppe til høyre); «Biblioteker» er Filmer.
    static func resolve(_ tab: AppTab) -> AppTab {
        switch tab {
        case .search: .home
        case .libraries: .movies
        default: tab
        }
    }

    private var current: AppTab { PadTabsView.resolve(model.selectedTab) }

    private var barVisible: Bool { !model.padPushedTabs.contains(current) }

    private func open(_ tab: AppTab) {
        if !opened.contains(tab) { opened.append(tab) }
    }
}

/// Innholdet i én fane, med egen navigasjonsstakk. Plass nederst til kapselen (innholdet ruller inn under den).
private struct PadTabContent: View {
    let tab: AppTab

    var body: some View {
        TabRoot(tab: tab) {
            page.safeAreaPadding(.bottom, PadTabBar.reserved)
        }
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .movies: LibraryView(kind: .movies).modifier(PadTabChrome())
        case .shows: LibraryView(kind: .shows).modifier(PadTabChrome())
        case .discover: DiscoverView()
        case .calendar: CalendarView()
        case .party: DemoGate(title: "Se sammen", systemImage: "person.2") { PartyScreen() }
        case .downloads:
            DemoGate(title: "Nedlastinger", systemImage: "arrow.down.circle") { DownloadsView() }
                .modifier(PadTabChrome())
        case .settings: SettingsView().modifier(PadTabChrome())
        default: PhoneHomeView()
        }
    }
}

/// Den flytende kapselen nederst. Plex (85.webp): 639 × 43 pt, midtstilt, bunnen 20 over skjermkanten, Liquid Glass.
/// Hver fane: ikon 24 pt, 10,5 til teksten (14 pt halvfet), 15 på hver side (30 mellom fanene). Valgt fane står i en
/// mørk pille (36 høy, fyll (16, 16, 16)) med 32 på hver side, ikon og tekst i gult; de andre er hvite.
struct PadTabBar: View {
    @Environment(AppModel.self) private var model

    static let height: CGFloat = 43
    static let bottom: CGFloat = 20
    /// Plassen innholdet holder fri nederst på fanene.
    static let reserved: CGFloat = height + bottom + 8

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PadTabItems.bar) { tab in
                PadTabButton(tab: tab, selected: PadTabsView.resolve(model.selectedTab) == tab) {
                    model.selectedTab = tab
                }
            }
        }
        .padding(.horizontal, 3.5)
        .frame(height: PadTabBar.height)
        .background { PadTabBarBackground() }
    }
}

/// Som hos Plex (målt i 85.webp): grå (44, 44, 44) som så vidt slipper innholdet gjennom, og en lys kant øverst og
/// nederst (≈ 105). Systemglasset ble for mørkt over de mørke flatene (16), så fargen settes direkte.
private struct PadTabBarBackground: View {
    var body: some View {
        Capsule()
            .fill(Color(white: 44 / 255).opacity(0.93))
            .overlay {
                Capsule().strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.36), Color.white.opacity(0.08), Color.white.opacity(0.32)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.3), radius: 12, y: 3)
    }
}

private struct PadTabButton: View {
    let tab: AppTab
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10.5) {
                Image(systemName: tab.padSymbol)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 20, weight: .light))
                    .frame(width: 24, height: 24)
                Text(tab.title)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(selected ? PadPlexColor.highlight : Color.white)
            .padding(.horizontal, selected ? 32 : 15)
            .frame(height: 36)
            .background {
                if selected { Capsule().fill(Color(red: 16 / 255, green: 16 / 255, blue: 16 / 255)) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

extension AppTab {
    /// Ikonene i kapselen (SF Symbols, egne – ikke Plex' ikoner).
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
