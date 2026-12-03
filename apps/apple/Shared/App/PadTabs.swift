#if os(iOS)
import SwiftUI

// iPad som Plex (eierens ønske 1.12.2026: «Sidepanelet skal ikke være der, Plex har det ikke»).
// Ingen sidepanel og ingen systemfanelinje: hver fane har sin egen navigasjonsstakk, og fanene velges i en flytende
// kapsel i Liquid Glass øverst, midt i raden med logoen og ikonene (eierens valg 1.12.2026, etter utkast). Kapselen er
// borte på detaljsidene (en side er lagt på stakken), så sveip tilbake fra venstre kant går rett tilbake.
//
// Målene er tatt med PIL fra eierens skjermbilde av Plex på samme iPad (85.webp, 1,653 px per pt).

/// Fanene i kapselen. Se sammen, Nedlastinger og Innstillinger ligger under profilbildet oppe til høyre.
/// «Direkte-TV» står mellom Serier og For deg når serveren har kanaler (som på web, eierens ønske 2.12.2026).
enum PadTabItems {
    static let bar: [AppTab] = [.home, .movies, .shows, .discover, .calendar]

    @MainActor
    static func bar(_ model: AppModel) -> [AppTab] {
        model.liveTVEnabled ? [.home, .movies, .shows, .livetv, .discover, .calendar] : bar
    }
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
        .overlay(alignment: .top) {
            // Midt i navigasjonsraden (logoen til venstre, ikonene til høyre). Smal skjerm (iPad på høykant): bare ikoner
            // på fanene som ikke er valgt, så kapselen får plass mellom logoen og ikonene.
            GeometryReader { geo in
                PadTabBar(compact: geo.size.width < PadTabBar.fullWidth + (model.liveTVEnabled ? 120 : 0))
                    .frame(maxWidth: .infinity)
                    .padding(.top, PadTabBar.top)
            }
            .frame(height: PadTabBar.top + PadTabBar.height + 16)
            .offset(y: barVisible ? 0 : -16)
            .opacity(barVisible ? 1 : 0)
            .allowsHitTesting(barVisible)
            .animation(.easeInOut(duration: 0.22), value: barVisible)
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

/// Innholdet i én fane, med egen navigasjonsstakk. Kapselen ligger i navigasjonsraden, så innholdet trenger ingen ekstra plass.
private struct PadTabContent: View {
    let tab: AppTab

    var body: some View {
        TabRoot(tab: tab) {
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
        case .party: DemoGate(title: "Se sammen", systemImage: "person.2") { PartyScreen() }
        case .downloads:
            DemoGate(title: "Nedlastinger", systemImage: "arrow.down.circle") { DownloadsView() }
                .modifier(PadTabChrome())
        case .settings: SettingsView().modifier(PadTabChrome())
        default: PhoneHomeView()
        }
    }
}

/// Den flytende kapselen øverst, i Liquid Glass (utkastet eieren godkjente 1.12.2026): 44 høy, midt i raden med logoen og
/// ikonene. Hver fane: ikon 20 pt og tekst 14 pt halvfet, 15 på hver side. Valgt fane står i en lys glasspille med
/// Skjold-gull ikon og tekst; de andre er hvite. Under iOS 26 brukes materiale i stedet for glass.
struct PadTabBar: View {
    @Environment(AppModel.self) private var model
    var compact = false

    static let height: CGFloat = 44
    /// Fra toppen av den sikre sonen (under statuslinjen) til kapselen, så den står midt i navigasjonsraden.
    static let top: CGFloat = 3
    /// Bredden der alle fanene får tekst (under: bare ikoner på fanene som ikke er valgt). Med Direkte-TV (seks faner)
    /// trengs 120 til.
    static let fullWidth: CGFloat = 1000

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PadTabItems.bar(model)) { tab in
                let selected = PadTabsView.resolve(model.selectedTab) == tab
                PadTabButton(tab: tab, selected: selected, showsTitle: selected || !compact) {
                    model.selectedTab = tab
                }
            }
        }
        .padding(4)
        .frame(height: PadTabBar.height)
        .skjoldGlass(.regular, in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
    }
}

private struct PadTabButton: View {
    let tab: AppTab
    let selected: Bool
    var showsTitle = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: tab.padSymbol)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 18, weight: .regular))
                    .frame(width: 22, height: 22)
                if showsTitle {
                    Text(tab.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(selected ? Brand.goldLight : Color.white)
            .padding(.horizontal, showsTitle ? 15 : 12)
            .frame(height: 36)
            .background {
                if selected {
                    Capsule()
                        .fill(LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0.09)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay {
                            Capsule().strokeBorder(
                                LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.06)],
                                               startPoint: .top, endPoint: .bottom),
                                lineWidth: 0.75)
                        }
                }
            }
            .contentShape(Capsule())
            .animation(.snappy(duration: 0.25), value: selected)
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
