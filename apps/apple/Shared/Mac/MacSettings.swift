#if os(macOS)
import SwiftUI

// Innstillingene i hovedvinduet, bygget som /settings på web (web/src/pages/settings/SettingsPage.tsx, nav.ts,
// settings.css): et smalt sidepanel uten flate med søk øverst og gruppene «<brukernavn>», «Denne Macen»,
// «● <servernavn> ▾» (med underoverskriftene) og «Status», og én side om gangen til høyre med ikon, tittel og én setning,
// seksjoner med kort og rader, brytere, nedtrekk og lagrelinjen nederst. Serversidene som ikke er laget her ennå,
// åpnes i nettleseren fra samme meny.

struct MacSettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let page: MacSettingsPage
    @State private var saveBar = MacSaveBarHost()

    var body: some View {
        HStack(alignment: .top, spacing: 48) {
            MacSettingsSidebar(current: page)
                .frame(width: 272)
            ZStack(alignment: .bottom) {
                ScrollView {
                    content
                        .id(page)
                        .frame(maxWidth: 1180, alignment: .leading)
                        .padding(.top, 28)
                        .padding(.bottom, 160)
                        .padding(.trailing, WebUI.gutter)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                MacSaveBar()
                    .frame(maxWidth: 1180)
                    .padding(.trailing, WebUI.gutter)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .animation(.easeOut(duration: 0.2), value: saveBar.form?.isDirty ?? false)
            }
        }
        .padding(.leading, WebUI.gutter)
        .environment(saveBar)
        .task(id: page) {
            // Serversidene er bare for administratorer (som på web: tilbake til Konto).
            if page.isAdmin && !model.isAdmin { router.replace(.settings(.konto)) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .konto: MacAccountPage()
        case _ where model.isDemo && page.group != .mac:
            MacSettingsPageLayout(page: page) {
                DemoUnavailableView(title: page.title, systemImage: page.symbol).frame(minHeight: 360)
            }
        case .innlogging: MacSignInPage()
        case .enheter: MacDevicesPage()
        case .profiler: MacProfilesPage()
        case .generelt: MacAppearancePage()
        case .avspilling: MacPlaybackPage()
        case .undertekster: MacSubtitlesPage()
        case .nedlastinger: MacDownloadsSettingsPage()
        default: MacServerWebPage(page: page)
        }
    }
}

// MARK: - Sidepanelet (.set-side)

private struct MacSettingsSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let current: MacSettingsPage
    @State private var query = ""
    @AppStorage("skjold.settings.serverOpen") private var serverOpen = true
    @FocusState private var searchFocused: Bool

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                searchField.padding(.bottom, 12)
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    groups
                } else {
                    results
                }
            }
            .padding(.top, 28)
            .padding(.bottom, 24)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: current) { _, page in
            if page.group == .server && !serverOpen { serverOpen = true }
        }
    }

    // MARK: Søk

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(WebUI.text3)
            TextField("Søk i innstillinger", text: $query, prompt: Text("Søk i innstillinger").foregroundStyle(WebUI.text3))
                .textFieldStyle(.plain)
                .font(.web(WebUI.fsSmall))
                .focused($searchFocused)
                .onSubmit {
                    if let first = hits.first { go(first.page) }
                }
                .onExitCommand { query = "" }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(WebUI.surface2))
        .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
            .strokeBorder(searchFocused ? WebUI.accentBase : WebUI.line, lineWidth: 1))
        .background(RoundedRectangle(cornerRadius: WebUI.rMD + 3, style: .continuous)
            .stroke(searchFocused ? WebUI.accentBase.opacity(0.14) : .clear, lineWidth: 3)
            .padding(-2))
    }

    private var visiblePages: [MacSettingsPage] {
        MacSettingsPage.allCases.filter { page in
            if page.isAdmin && !model.isAdmin { return false }
            if model.isDemo && page.group == .user && page != .konto { return false }
            if page == .profiler && !model.profilesEnabled && !model.isAdmin { return false }
            return true
        }
    }

    /// Som `searchPages` i nav.ts: tittel eller et nøkkelord, høyst ti treff.
    private var hits: [(page: MacSettingsPage, match: String?)] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        var out: [(page: MacSettingsPage, match: String?)] = []
        for page in visiblePages {
            let inTitle = page.title.lowercased().contains(q)
            let keyword = page.keywords.first { $0.lowercased().contains(q) }
            if inTitle || keyword != nil { out.append((page, inTitle ? nil : keyword)) }
        }
        return Array(out.prefix(10))
    }

    private func groupLabel(_ page: MacSettingsPage) -> String {
        switch page.group {
        case .user: "Konto"
        case .mac: "Denne Macen"
        case .server: ["Server", page.section].compactMap { $0 }.joined(separator: " › ")
        case .status: "Status"
        }
    }

    @ViewBuilder
    private var results: some View {
        VStack(alignment: .leading, spacing: 2) {
            if hits.isEmpty {
                Text("Ingen treff")
                    .font(.web(WebUI.fsSmall))
                    .foregroundStyle(WebUI.text3)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            ForEach(hits, id: \.page) { hit in
                MacSettingsLink(page: hit.page, active: false, subtitle: hit.match ?? groupLabel(hit.page)) { go(hit.page) }
            }
        }
    }

    private func go(_ page: MacSettingsPage) {
        query = ""
        router.replace(.settings(page))
    }

    // MARK: Gruppene

    @ViewBuilder
    private var groups: some View {
        let pages = visiblePages
        // «<brukernavn>»
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                CurrentProfileAvatar(size: 28)
                Text(model.user?.displayName ?? "Konto")
                    .font(.web(WebUI.fsBody, .semibold))
                    .foregroundStyle(WebUI.text)
                    .lineLimit(1)
            }
            .padding(.leading, 12)
            .frame(minHeight: 32)
            .padding(.bottom, 8)
            links(pages.filter { $0.group == .user })
        }
        .padding(.bottom, 18)

        VStack(alignment: .leading, spacing: 2) {
            groupHead("Denne Macen")
            links(pages.filter { $0.group == .mac })
        }
        .padding(.bottom, 18)

        if model.isAdmin && !model.isDemo {
            VStack(alignment: .leading, spacing: 2) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { serverOpen.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        MacDot(tone: model.serverInfo == nil ? .none : .green)
                        Text(model.serverInfo?.name ?? "Server")
                            .font(.web(WebUI.fsControl, .semibold))
                            .foregroundStyle(WebUI.text)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(WebUI.text3)
                            .rotationEffect(.degrees(serverOpen ? 0 : -90))
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 12)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .accessibilityValue(serverOpen ? "Åpen" : "Lukket")
                .padding(.bottom, 2)
                if serverOpen {
                    links(pages.filter { $0.group == .server && $0.section == nil })
                    ForEach(MacSettingsPage.serverSections, id: \.self) { section in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(section)
                                .font(.web(WebUI.fsCaption, .semibold))
                                .foregroundStyle(WebUI.text3)
                                .padding(.leading, 14)
                                .padding(.top, 6)
                                .padding(.bottom, 2)
                            links(pages.filter { $0.section == section })
                        }
                        .padding(.top, 8)
                    }
                }
            }
            .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 2) {
                groupHead("Status")
                links(pages.filter { $0.group == .status })
            }
        }
    }

    private func groupHead(_ title: String) -> some View {
        Text(title)
            .font(.webMono(WebUI.fsLabel))
            .tracking(1.5)
            .textCase(.uppercase)
            .foregroundStyle(WebUI.text3)
            .lineLimit(1)
            .padding(.leading, 14)
            .frame(minHeight: 32)
            .padding(.bottom, 2)
    }

    private func links(_ pages: [MacSettingsPage]) -> some View {
        ForEach(pages) { p in
            MacSettingsLink(page: p, active: p == current) { router.replace(.settings(p)) }
        }
    }
}

/// `.set-link`: fargeikon og navn; valgt side har aksenttekst, lys flate og en strek i venstre kant.
private struct MacSettingsLink: View {
    let page: MacSettingsPage
    let active: Bool
    var subtitle: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                MacSettingsTile(page: page, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.title)
                        .font(.web(WebUI.fsBody, active ? .semibold : .regular))
                        .foregroundStyle(active ? WebUI.accent : WebUI.text)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle).font(.web(WebUI.fsCaption)).foregroundStyle(WebUI.text3).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 40)
            .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(active || hovering ? WebUI.fill : .clear))
            .overlay(alignment: .leading) {
                if active { Rectangle().fill(WebUI.accent).frame(width: 3) }
            }
            .clipShape(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous))
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .onHover { hovering = $0 }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// `.ptile`: ikonet bærer fargen (ingen farget boks). Stor (sidehodet) får en svak flate med tynn kant.
struct MacSettingsTile: View {
    let page: MacSettingsPage
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: page.symbol)
            .font(.system(size: size > 30 ? size * 0.5 : size * 0.62, weight: .medium))
            .foregroundStyle(Color(macHex: page.tint))
            .frame(width: size, height: size)
            .background {
                if size > 30 {
                    RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Sidemalen (Page, Section, Row)

/// `Page`: ikon (52), tittel og én setning, valgfrie handlinger til høyre, og seksjonene under.
struct MacSettingsPageLayout<Actions: View, Content: View>: View {
    let page: MacSettingsPage
    var summary: String? = nil
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            HStack(alignment: .center, spacing: 20) {
                MacSettingsTile(page: page, size: 52)
                VStack(alignment: .leading, spacing: 8) {
                    Text(page.title)
                        .font(.web(WebUI.fsTitle, .bold))
                        .tracking(-0.5)
                    Text(summary ?? page.summary)
                        .font(.web(WebUI.fsBody))
                        .foregroundStyle(WebUI.text2)
                        .lineSpacing(3)
                        .frame(maxWidth: 620, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                HStack(spacing: 8) { actions }
            }
            VStack(alignment: .leading, spacing: 32) {
                content
            }
        }
    }
}

extension MacSettingsPageLayout where Actions == EmptyView {
    init(page: MacSettingsPage, summary: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(page: page, summary: summary, actions: { EmptyView() }, content: content)
    }
}

/// `Section`: liten overskrift (og forklaring) over et kort (`.agroup`) med rader skilt av tynne linjer.
/// `plain` = uten kort (fargeprøver, appikoner).
struct MacSettingsGroup<Content: View>: View {
    var title: String? = nil
    var description: String? = nil
    var aside: String? = nil
    var plain = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || aside != nil {
                HStack(alignment: .lastTextBaseline, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let title {
                            Text(title).font(.web(WebUI.fsSmall, .semibold)).tracking(0.3).foregroundStyle(WebUI.text2)
                        }
                        if let description {
                            Text(description)
                                .font(.web(WebUI.fsSmall))
                                .foregroundStyle(WebUI.text3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    if let aside {
                        Text(aside).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                    }
                }
                .padding(.horizontal, 4)
            }
            if plain {
                content
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    _VariadicView.Tree(MacDividedLayout()) { content }
                }
                .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
                .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
            }
        }
    }
}

private struct MacDividedLayout: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        let last = children.last?.id
        ForEach(children) { child in
            child
            if child.id != last {
                Rectangle().fill(WebUI.line).frame(height: 1)
            }
        }
    }
}

/// `Row` (`.arow`): etikett og hjelpetekst til venstre, kontrollen til høyre. `account` = «Kontoen»-pillen.
struct MacSettingsRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    var systemImage: String? = nil
    var account = false
    var error: String? = nil
    var disabledReason: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    if let systemImage {
                        Image(systemName: systemImage).font(.system(size: 14)).foregroundStyle(WebUI.text2)
                    }
                    Text(title).font(.web(WebUI.fsBody, .medium))
                    if account { MacAccountPill() }
                }
                if let detail {
                    Text(detail)
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.text2)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let error {
                    Text(error).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.danger).fixedSize(horizontal: false, vertical: true)
                }
                if let disabledReason {
                    Label(disabledReason, systemImage: "info.circle")
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.warning)
                        .padding(.top, 4)
                }
            }
            .opacity(disabledReason == nil ? 1 : 0.55)
            Spacer(minLength: 0)
            HStack(spacing: 8) { control }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(minHeight: 64)
    }
}

extension MacSettingsRow where Control == EmptyView {
    init(title: String, detail: String? = nil, systemImage: String? = nil, account: Bool = false) {
        self.init(title: title, detail: detail, systemImage: systemImage, account: account) { EmptyView() }
    }
}

/// `.arow--media`: bilde eller ikon foran teksten.
struct MacSettingsMediaRow<Leading: View, Title: View, Control: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var title: Title
    var detail: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            leading
            VStack(alignment: .leading, spacing: 4) {
                title.font(.web(WebUI.fsBody, .medium))
                if let detail {
                    Text(detail).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) { control }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .frame(minHeight: 64)
    }
}

/// `Empty` / `Loading` inne i et kort.
struct MacSettingsEmpty: View {
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.web(WebUI.fsBody, .semibold))
            if let message {
                Text(message).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 24)
    }
}

/// Små knapper (`.btn--sm`, 32 høye).
extension ButtonStyle where Self == WebButtonStyle {
    static var webSmall: WebButtonStyle { WebButtonStyle(height: 32) }
    static var webSmallPrimary: WebButtonStyle { WebButtonStyle(kind: .primary, height: 32) }
    static var webSmallDanger: WebButtonStyle { WebButtonStyle(kind: .danger, height: 32) }
    static var webSmallGhost: WebButtonStyle { WebButtonStyle(kind: .ghost, height: 32) }
}

// MARK: - Denne Macen › Utseende

private struct MacAppearancePage: View {
    @Environment(AppModel.self) private var model
    @State private var icon: AppIconChoice = AppIconSwitcher.current
    @State private var cache: Int64 = 0
    @State private var iconError: String?
    @State private var confirmChange = false

    var body: some View {
        MacSettingsPageLayout(page: .generelt) {
            if AppIconSwitcher.isSupported {
                MacSettingsGroup(title: "Appikon",
                                 description: iconError ?? "Ikonet i Dock byttes mens appen kjører. Finder og Launchpad viser standardikonet.",
                                 plain: true) {
                    HStack(spacing: 14) {
                        ForEach(AppIconChoice.allCases) { choice in
                            iconChoice(choice)
                        }
                    }
                }
            }
            if !model.isDemo {
                MacSettingsGroup(title: "Tilkobling") {
                    MacSettingsRow(title: model.serverInfo?.name ?? "Server", detail: model.serverURL?.absoluteString) {
                        Button("Bytt server") { confirmChange = true }.buttonStyle(.web)
                    }
                    // Lokal forbindelse (Networking/ServerRoutes.swift)
                    MacSettingsRow(title: "Tilkobling",
                                   detail: model.routes.localNote ?? "Hjemme bruker appen serverens lokale adresse, så den virker selv om internett er nede.") {
                        if !model.routes.isLocal {
                            Button(model.routes.isSearching ? "Leter …" : "Sjekk tilkoblingen") { model.recheckConnection() }
                                .buttonStyle(.webSmall)
                                .disabled(model.routes.isSearching || model.routes.isChecking)
                        }
                        ConnectionRouteBadge(routes: model.routes)
                    }
                    MacSettingsRow(title: "Foretrekk lokal forbindelse",
                                   detail: "Prøv den lokale adressen først når Macen er på samme nett som serveren.") {
                        WebSwitch(isOn: Binding(get: { model.routes.preferLocal }, set: { model.routes.preferLocal = $0 }),
                                  label: "Foretrekk lokal forbindelse")
                    }
                }
            }
            MacSettingsGroup(title: "Lagring") {
                MacSettingsRow(title: "Bildebuffer", detail: "Plakater og bakgrunner lagret på Macen: \(Format.bytes(cache)).") {
                    Button("Tøm") {
                        ImagePipeline.shared.removeAll()
                        cache = ImagePipeline.shared.diskUsage
                    }
                    .buttonStyle(.webSmall)
                }
            }
            MacSettingsGroup(title: "Om denne Macen") {
                MacSettingsRow(title: "Skjold for Mac", detail: macOSVersion) {
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                        .font(.webMono(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                }
                MacSettingsRow(title: model.serverInfo?.name ?? "Server",
                               detail: model.routes.isLocal ? "Du er på samme nettverk som serveren." : "Du er koblet til utenfra (via internett).") {
                    Text(model.serverInfo?.version.isEmpty == false ? model.serverInfo?.version ?? "–" : "–")
                        .font(.webMono(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                }
            }
        }
        .task { cache = ImagePipeline.shared.diskUsage }
        .confirmationDialog("Bytte server?", isPresented: $confirmChange, titleVisibility: .visible) {
            Button("Bytt server") { model.changeServer() }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Du logges ut av \(model.serverInfo?.name ?? "serveren") på denne Macen.")
        }
    }

    private var macOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    /// Som fargeprøvene på web (`.accent-pick`): bildet med ring rundt det valgte og navnet under.
    private func iconChoice(_ choice: AppIconChoice) -> some View {
        Button {
            Task {
                do {
                    try await AppIconSwitcher.set(choice)
                    icon = choice
                    iconError = nil
                } catch {
                    iconError = error.localizedDescription
                }
            }
        } label: {
            VStack(spacing: 8) {
                Image(choice.previewImageName)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .strokeBorder(icon == choice ? WebUI.accent : WebUI.line, lineWidth: 2))
                Text(choice.title)
                    .font(.web(WebUI.fsSmall, icon == choice ? .semibold : .regular))
                    .foregroundStyle(icon == choice ? WebUI.accent : WebUI.text2)
            }
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .accessibilityAddTraits(icon == choice ? .isSelected : [])
    }
}

// MARK: - Denne Macen › Avspilling og Undertekster

/// «Hopp over»: Spør / Automatisk / Av med én setning om hva valget gjør (SKIP_HELP i WebPages.tsx).
enum MacSkip {
    static let options: [(value: String, label: String)] = [("ask", "Spør"), ("auto", "Automatisk"), ("off", "Av")]

    static func help(_ key: String, _ mode: String) -> String {
        switch (key, mode) {
        case ("skipIntro", "auto"): "Hopper over introen med en gang – «Angre» vises i noen sekunder."
        case ("skipIntro", "off"): "Ingen knapp. Introen spilles som vanlig."
        case ("skipIntro", _): "Viser knappen «Hopp over intro» mens introen spilles."
        case ("skipRecap", "auto"): "Hopper over sammendraget med en gang – «Angre» vises i noen sekunder."
        case ("skipRecap", "off"): "Ingen knapp. Sammendraget spilles som vanlig."
        case ("skipRecap", _): "Viser knappen «Hopp over sammendrag» når episoden starter med «tidligere i serien»."
        case ("skipCredits", "auto"): "Serier går rett videre til neste episode. Filmer avsluttes når rulleteksten starter."
        case ("skipCredits", "off"): "Rulleteksten spilles. Neste episode vises først de siste 30 sekundene."
        case ("skipCredits", _): "Serier viser neste episode når rulleteksten starter. Filmer får «Hopp over rulletekst» og «Hva nå?» til slutt."
        case ("skipCommercials", "auto"): "Hopper over reklamepausene – «Angre» vises i noen sekunder."
        case ("skipCommercials", "off"): "Ingen knapp. Reklamen spilles, men vises fortsatt på tidslinjen."
        default: "Viser knappen «Hopp over reklame» i reklamepauser (f.eks. TV-opptak)."
        }
    }
}

/// Utkastet på Avspilling og Undertekster (som `useWebForm`): kontoens valg (følger deg til appene) og Macens egne.
@MainActor
@Observable
final class MacPlaybackForm: MacDraftForm {
    struct Values: Equatable {
        var qualityWifi = "original"
        var qualityCellular = "720p-3"
        var autoPlayNext = true
        var skipIntro = "ask"
        var skipRecap = "ask"
        var skipCredits = "ask"
        var skipCommercials = "ask"
        var resumeRewind = 5
        var audioLanguage: String?
        var subtitleMode: SubtitleMode = .auto
        var subtitleLanguage: String?
        // Bare denne Macen
        var themeMusic = true
        var themeVolume = "medium"
    }

    var values = Values()
    private(set) var base = Values()
    private(set) var loaded = false
    private(set) var isSaving = false
    var error: String?
    private let model: AppModel
    private let router: MacRouter

    init(model: AppModel, router: MacRouter) {
        self.model = model
        self.router = router
    }

    var isDirty: Bool { loaded && values != base }

    func load() async {
        var v = Values()
        let p = model.user?.preferences ?? Preferences()
        v.qualityWifi = p.qualityWifi
        v.qualityCellular = p.qualityCellular
        v.autoPlayNext = p.autoPlayNext
        v.audioLanguage = p.audioLanguage
        v.subtitleMode = p.subtitleMode
        v.subtitleLanguage = p.subtitleLanguage
        v.skipCommercials = p.skipCommercials
        let legacy = p.autoSkipIntro ? "auto" : "ask"
        v.skipIntro = legacy
        v.skipRecap = legacy
        // De nyere valgene (hopp over, spol tilbake) finnes bare i /api/me.
        if !model.isDemo, let me = try? await model.api.macMe() {
            let c = me.preferences
            v.skipIntro = c.skipIntro ?? v.skipIntro
            v.skipRecap = c.skipRecap ?? v.skipRecap
            v.skipCredits = c.skipCredits ?? v.skipCredits
            v.skipCommercials = c.skipCommercials ?? v.skipCommercials
            v.resumeRewind = c.resumeRewind ?? v.resumeRewind
        }
        let defaults = UserDefaults.standard
        v.themeMusic = defaults.object(forKey: MacThemeMusic.enabledKey) as? Bool ?? true
        v.themeVolume = defaults.string(forKey: MacThemeMusic.volumeKey) ?? "medium"
        values = v
        base = v
        loaded = true
    }

    func save() async {
        isSaving = true
        defer { isSaving = false }
        var patch: [String: MacJSON] = [:]
        let v = values, b = base
        if v.qualityWifi != b.qualityWifi { patch["qualityWifi"] = .string(v.qualityWifi) }
        if v.qualityCellular != b.qualityCellular { patch["qualityCellular"] = .string(v.qualityCellular) }
        if v.autoPlayNext != b.autoPlayNext { patch["autoPlayNext"] = .bool(v.autoPlayNext) }
        if v.skipIntro != b.skipIntro { patch["skipIntro"] = .string(v.skipIntro) }
        if v.skipRecap != b.skipRecap { patch["skipRecap"] = .string(v.skipRecap) }
        if v.skipCredits != b.skipCredits { patch["skipCredits"] = .string(v.skipCredits) }
        if v.skipCommercials != b.skipCommercials { patch["skipCommercials"] = .string(v.skipCommercials) }
        if v.resumeRewind != b.resumeRewind { patch["resumeRewind"] = .int(v.resumeRewind) }
        if v.audioLanguage != b.audioLanguage { patch["audioLanguage"] = v.audioLanguage.map(MacJSON.string) ?? .null }
        if v.subtitleMode != b.subtitleMode { patch["subtitleMode"] = .string(v.subtitleMode.rawValue) }
        if v.subtitleLanguage != b.subtitleLanguage { patch["subtitleLanguage"] = v.subtitleLanguage.map(MacJSON.string) ?? .null }
        do {
            if !patch.isEmpty {
                if model.isDemo {
                    model.updatePreferences { p in
                        p.qualityWifi = v.qualityWifi
                        p.qualityCellular = v.qualityCellular
                        p.autoPlayNext = v.autoPlayNext
                        p.audioLanguage = v.audioLanguage
                        p.subtitleMode = v.subtitleMode
                        p.subtitleLanguage = v.subtitleLanguage
                        p.skipCommercials = v.skipCommercials
                        p.autoSkipIntro = v.skipIntro == "auto"
                    }
                } else {
                    try await model.api.macPatchPreferences(patch)
                    // Henter kontoen på nytt, så resten av appen (og spilleren) får de nye valgene.
                    await model.refreshSession(routeMaxAge: 3600)
                }
            }
            UserDefaults.standard.set(v.themeMusic, forKey: MacThemeMusic.enabledKey)
            UserDefaults.standard.set(v.themeVolume, forKey: MacThemeMusic.volumeKey)
            base = v
            router.show("Endringene er lagret", tone: .success)
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }

    func discard() {
        values = base
        router.show("Endringene er forkastet")
    }

    /// Binding til ett felt i utkastet.
    func binding<T>(_ keyPath: WritableKeyPath<Values, T>) -> Binding<T> {
        Binding(get: { self.values[keyPath: keyPath] }, set: { self.values[keyPath: keyPath] = $0 })
    }
}

private struct MacPlaybackPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @State private var form: MacPlaybackForm?

    var body: some View {
        MacSettingsPageLayout(page: .avspilling) {
            if let form, form.loaded {
                sections(form).macDraftForm(form)
            } else {
                WebLoader()
            }
        }
        .task {
            let f = MacPlaybackForm(model: model, router: router)
            await f.load()
            form = f
        }
    }

    private static let rewind: [(value: Int, label: String)] = [0, 5, 10, 15, 30].map { ($0, $0 == 0 ? "Av" : "\($0) sekunder") }

    @ViewBuilder
    private func sections(_ form: MacPlaybackForm) -> some View {
        let qualities = model.qualities.map { (value: $0.id, label: $0.label) }
        let languages = [(value: String?.none, label: "Originalspråk")] + Lang.common.map { (value: Optional($0.code), label: $0.name) }
        VStack(alignment: .leading, spacing: 32) {
            MacSettingsGroup(title: "Kvalitet") {
                MacSettingsRow(title: "Kvalitet hjemme", detail: "På samme nettverk som serveren.", account: true) {
                    WebSelect(label: "Kvalitet hjemme", value: form.binding(\.qualityWifi), options: qualities)
                }
                MacSettingsRow(title: "Kvalitet utenfra",
                               detail: "Via internett. \(model.routes.isLocal ? "Du er hjemme nå." : "Du er utenfra nå.")", account: true) {
                    WebSelect(label: "Kvalitet utenfra", value: form.binding(\.qualityCellular), options: qualities)
                }
            }
            MacSettingsGroup(title: "Serier") {
                MacSettingsRow(title: "Spill av neste episode automatisk",
                               detail: "Starter neste episode etter en nedtelling. Etter tre episoder på rad uten at du har trykket på noe, venter spilleren på «Spill av neste».",
                               account: true) {
                    WebSwitch(isOn: form.binding(\.autoPlayNext), label: "Spill av neste episode automatisk")
                }
            }
            MacSettingsGroup(title: "Hopp over") {
                skipRow(form, "skipIntro", "Intro", \.skipIntro)
                skipRow(form, "skipRecap", "Sammendrag", \.skipRecap)
                skipRow(form, "skipCredits", "Rulletekst", \.skipCredits)
                skipRow(form, "skipCommercials", "Reklamepauser", \.skipCommercials)
            }
            MacSettingsGroup(title: "Fortsett") {
                MacSettingsRow(title: "Spol tilbake når du fortsetter",
                               detail: form.values.resumeRewind > 0
                                   ? "Starter \(form.values.resumeRewind) sekunder før der du slapp – også etter mer enn 10 minutters pause."
                                   : "Starter akkurat der du slapp.",
                               account: true) {
                    WebSelect(label: "Spol tilbake når du fortsetter", value: form.binding(\.resumeRewind), options: Self.rewind)
                }
            }
            MacSettingsGroup(title: "Lyd") {
                MacSettingsRow(title: "Lydspråk", detail: "Lydsporet som velges når filmen eller episoden har flere.", account: true) {
                    WebSelect(label: "Lydspråk", value: form.binding(\.audioLanguage), options: languages)
                }
            }
            MacSettingsGroup(title: "Temamusikk") {
                MacSettingsRow(title: "Spill av temamusikk på detaljsider",
                               detail: "Temasangen til serien eller filmen spilles lavt når du åpner siden. Høyttalerknappen på siden demper den resten av økten.") {
                    WebSwitch(isOn: form.binding(\.themeMusic), label: "Spill av temamusikk på detaljsider")
                }
                if form.values.themeMusic {
                    MacSettingsRow(title: "Volum", detail: "I forhold til volumet i spilleren.") {
                        WebSelect(label: "Volum for temamusikk", value: form.binding(\.themeVolume),
                                  options: [("low", "Lav"), ("medium", "Middels"), ("high", "Høy")])
                    }
                }
            }
        }
    }

    private func skipRow(_ form: MacPlaybackForm, _ key: String, _ title: String,
                         _ path: WritableKeyPath<MacPlaybackForm.Values, String>) -> some View {
        MacSettingsRow(title: title, detail: MacSkip.help(key, form.values[keyPath: path]), account: true) {
            WebSelect(label: title, value: form.binding(path), options: MacSkip.options)
        }
    }
}

private struct MacSubtitlesPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var form: MacPlaybackForm?

    private static let modes: [(value: SubtitleMode, label: String)] = [
        (.auto, "Når lyden er på et annet språk"), (.always, "Alltid"), (.forcedOnly, "Bare tvungne"), (.off, "Av"),
    ]

    var body: some View {
        MacSettingsPageLayout(page: .undertekster) {
            if let form, form.loaded {
                let languages = [(value: String?.none, label: "Ingen")] + Lang.common.map { (value: Optional($0.code), label: $0.name) }
                MacSettingsGroup(title: "Språk") {
                    MacSettingsRow(title: "Vis undertekster", detail: "Når undertekster slås på av seg selv.", account: true) {
                        WebSelect(label: "Vis undertekster", value: form.binding(\.subtitleMode), options: Self.modes, minWidth: 280)
                    }
                    MacSettingsRow(title: "Undertekstspråk", detail: "Språket som velges først.", account: true) {
                        WebSelect(label: "Undertekstspråk", value: form.binding(\.subtitleLanguage), options: languages)
                    }
                }
                .macDraftForm(form)
                MacSettingsGroup(title: "Utseende") {
                    MacSettingsRow(title: "Størrelse, farge og bakgrunn",
                                   detail: "Spilleren på Macen bruker tekstingsstilen i macOS (Tilgjengelighet › Teksting).") {
                        Button("Åpne Systeminnstillinger") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Captioning") {
                                openURL(url)
                            }
                        }
                        .buttonStyle(.webSmall)
                    }
                }
            } else {
                WebLoader()
            }
        }
        .task {
            let f = MacPlaybackForm(model: model, router: router)
            await f.load()
            form = f
        }
    }
}

// MARK: - Denne Macen › Nedlastinger

private struct MacDownloadsSettingsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @State private var confirm = false

    var body: some View {
        MacSettingsPageLayout(page: .nedlastinger) {
            Button("Vis nedlastinger") { router.go(.downloads) }.buttonStyle(.web)
        } content: {
            MacSettingsGroup(title: "Lagring") {
                MacSettingsRow(title: "Brukt", detail: DownloadManager.availableCapacity.map { "Ledig på Macen: \(Format.bytes($0))" }) {
                    Text(Format.bytes(model.downloads.totalBytesOnDisk)).font(.webMono(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                }
                MacSettingsRow(title: "Slett alle nedlastinger", detail: "Filmene og episodene fjernes fra Macen. De ligger fortsatt på serveren.") {
                    Button("Slett alle …") { confirm = true }
                        .buttonStyle(.webSmallDanger)
                        .disabled(model.downloads.entries.isEmpty)
                }
            }
        }
        .confirmationDialog("Slette alle nedlastinger?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Slett alle", role: .destructive) { model.downloads.deleteAll() }
            Button("Avbryt", role: .cancel) {}
        }
    }
}

// MARK: - Serversidene (på web foreløpig)

/// Sidene i servergruppen og Status som ikke er laget i Mac-appen ennå: samme sted i menyen, samme sidehode, og
/// et kort som åpner siden i nettleseren.
private struct MacServerWebPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.openURL) private var openURL
    let page: MacSettingsPage

    var body: some View {
        MacSettingsPageLayout(page: page) {
            Button {
                open()
            } label: {
                Label("Åpne i nettleseren", systemImage: "arrow.up.right")
            }
            .buttonStyle(.web)
        } content: {
            if page == .server && model.isAdmin && !model.isDemo {
                // «Kjør veiviseren» som i Innstillinger › Server › Generelt på web (Mac/MacSetupWizard.swift)
                MacSettingsGroup(title: "Server") {
                    MacSettingsRow(title: "Oppsettveiviseren",
                                   detail: "Gå gjennom førstegangsoppsettet på nytt: server, avspilling, biblioteker, undertekster og funksjoner.") {
                        Button("Kjør veiviseren") { model.runSetupWizard() }.buttonStyle(.webSmall)
                    }
                }
            }
            MacSettingsGroup {
                MacSettingsRow(title: "Denne siden åpnes i nettleseren",
                               detail: "Serverinnstillingene er ikke laget i Mac-appen ennå. Siden ser lik ut i nettleseren, og endringene gjelder med en gang.") {
                    Button("Åpne \(page.title)") { open() }.buttonStyle(.webPrimary)
                }
            }
            MacSettingsGroup(title: "På siden", plain: true) {
                MacSettingsFlow(spacing: 8) {
                    ForEach(page.keywords, id: \.self) { keyword in
                        MacAPill(text: keyword)
                    }
                }
            }
        }
        .onDisappear {
            if router.settingsQuery?.page == page { router.settingsQuery = nil }
        }
    }

    /// Kom du fra «Rediger …» eller «Gi tilgang …» i bibliotekmenyen, åpnes siden for det biblioteket
    /// (`?rediger=` / `?bibliotek=`, som på web).
    private func open() {
        let query = router.settingsQuery?.page == page ? router.settingsQuery?.items ?? [] : []
        if let url = model.api.url("/settings/\(page.webPath)", query: query) { openURL(url) }
    }
}

/// Enkel flytende rad som bryter linjen (pillene under «På siden»).
struct MacSettingsFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += row + spacing
                x = 0
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += row + spacing
                x = bounds.minX
                row = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
#endif
