#if os(macOS)
import SwiftUI

// Innstillingene i hovedvinduet, bygget som /settings på web (web/src/pages/settings/nav.ts): eget sidepanel med
// gruppene «<brukernavn>», «Skjold for Mac» og «<servernavn>», og siden til høyre med ikonflis, tittel og grupper.
// Serveradministrasjonen (Administrer server) åpnes på web – sidene står i samme rekkefølge som der.

struct MacSettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let page: MacSettingsPage

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            nav
                .frame(width: WebUI.sidebarWidth - 2 * WebUI.shellGap)
                .padding(.leading, WebUI.shellGap)
                .padding(.vertical, WebUI.shellGap)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    pageHeader
                    content
                }
                .frame(maxWidth: 880, alignment: .leading)
                .padding(.horizontal, WebUI.gutter)
                .padding(.top, 24)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, WebUI.shellGap)
        }
    }

    // MARK: Sidepanelet

    private var nav: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 2) {
                Button { router.go(.start) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                        Text("Tilbake til Skjold")
                    }
                    .font(.web(WebUI.fsControl, .medium))
                    .foregroundStyle(WebUI.text2)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .padding(.bottom, 6)
                // Demoen («Prøv uten server») har bare kontosiden med «Avslutt demo».
                group(model.user?.displayName ?? "Konto",
                      model.isDemo ? [.konto] : [.konto, .innlogging, .enheter] + (model.profilesEnabled ? [.profiler] : []))
                group("Skjold for Mac", [.generelt, .avspilling, .undertekster, .nedlastinger])
                if model.isAdmin {
                    group(model.serverInfo?.name ?? "Server", [.server])
                }
            }
            .padding(.vertical, 10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface1))
    }

    private func group(_ title: String, _ pages: [MacSettingsPage]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.webMono(WebUI.fsLabel))
                .tracking(1.5)
                .textCase(.uppercase)
                .foregroundStyle(WebUI.text3)
                .lineLimit(1)
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 6)
            ForEach(pages) { p in
                Button { router.replace(.settings(p)) } label: {
                    HStack(spacing: 12) {
                        MacSettingsTile(page: p, size: 26)
                        Text(p.title)
                            .font(.web(WebUI.fsBody, p == page ? .semibold : .regular))
                            .foregroundStyle(p == page ? WebUI.accent : WebUI.text)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: WebUI.rSM).fill(p == page ? WebUI.fill : .clear))
                    .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .padding(.horizontal, 8)
                .overlay(alignment: .leading) {
                    if p == page { Rectangle().fill(WebUI.accent).frame(width: 3) }
                }
            }
        }
    }

    // MARK: Sidehodet (Page)

    private var pageHeader: some View {
        HStack(spacing: 16) {
            MacSettingsTile(page: page, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(page.title).font(.web(WebUI.fsTitle, .bold))
                Text(description).font(.web(WebUI.fsBody)).foregroundStyle(WebUI.text2)
            }
        }
    }

    private var description: String {
        switch page {
        case .konto: "Navn, profilbilde, passord og utlogging."
        case .innlogging: "Passkeys og innlogging på andre enheter."
        case .enheter: "Enhetene som er logget inn på kontoen din."
        case .profiler: "Profilene i husstanden."
        case .generelt: "Appikon, bildebuffer og versjon."
        case .avspilling: "Kvalitet, språk, hopp over og temamusikk."
        case .undertekster: "Når undertekster vises, og på hvilket språk."
        case .nedlastinger: "Filmer og episoder lagret på denne Macen."
        case .server: "Biblioteker, brukere, transkoding og status – åpnes i nettleseren."
        }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .konto: MacAccountSettings()
        case _ where model.isDemo && [MacSettingsPage.innlogging, .enheter, .profiler, .server].contains(page):
            DemoUnavailableView(title: page.title, systemImage: page.symbol).frame(minHeight: 360)
        case .innlogging: MacSignInSettings()
        case .enheter: DevicesView().frame(minHeight: 360).scrollContentBackground(.hidden)
        case .profiler: MacProfilesSettings()
        case .generelt: MacGeneralSettings()
        case .avspilling: MacPlaybackSettings()
        case .undertekster: MacSubtitleSettings()
        case .nedlastinger: MacDownloadSettings()
        case .server: MacServerAdminLinks()
        }
    }
}

/// Fargeflisen med ikonet (samme farger som `tint` i nav.ts).
struct MacSettingsTile: View {
    let page: MacSettingsPage
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: page.symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(Color(macHex: page.tint)))
    }
}

// MARK: - Byggeklosser

/// `.agroup`: kort med rader skilt av tynne linjer.
struct MacSettingsGroup<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.web(WebUI.fsSmall, .semibold)).foregroundStyle(WebUI.text2).padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                _VariadicView.Tree(MacDividedLayout()) { content }
            }
            .background(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).fill(WebUI.surface2))
            .overlay(RoundedRectangle(cornerRadius: WebUI.rLG, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
            if let footer {
                Text(footer).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text3).padding(.leading, 4)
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
                Divider().overlay(WebUI.line).padding(.leading, 16)
            }
        }
    }
}

/// En rad: tittel (og hjelpetekst) til venstre, kontroll til høyre.
struct MacSettingsRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.web(WebUI.fsBody))
                if let detail {
                    Text(detail).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            control
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 52)
    }
}

/// `.aswitch`: 44 × 26, aksent når den er på.
struct MacSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle("", isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(WebUI.accent)
    }
}

private extension View {
    func macMenuPicker() -> some View {
        self.pickerStyle(.menu).labelsHidden().fixedSize()
    }
}

@MainActor
private func macPreference<T>(_ model: AppModel, _ keyPath: WritableKeyPath<Preferences, T>) -> Binding<T> {
    Binding(get: { model.preferences[keyPath: keyPath] }, set: { value in model.updatePreferences { $0[keyPath: keyPath] = value } })
}

// MARK: - Konto

private struct MacAccountSettings: View {
    @Environment(AppModel.self) private var model
    @State private var password = false
    @State private var confirmLogout = false

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            MacSettingsGroup {
                HStack(spacing: 16) {
                    CurrentProfileAvatar(size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.user?.displayName ?? "–").font(.web(WebUI.fsHeadline, .semibold))
                        Text([model.user?.username, model.isAdmin ? "Administrator" : (model.user?.isKid == true ? "Barneprofil" : nil)]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                    }
                    Spacer()
                }
                .padding(16)
                if model.profilesEnabled {
                    MacSettingsRow(title: "Bytt profil", detail: "Velg en annen profil i husstanden.") {
                        Button("Bytt profil …") { model.showProfilePicker = true }.buttonStyle(.web)
                    }
                }
                if !model.isDemo {
                    MacSettingsRow(title: "Passord") {
                        Button("Endre passord …") { password = true }.buttonStyle(.web)
                    }
                }
            }
            if model.isDemo {
                MacSettingsGroup(title: "Demo") {
                    MacSettingsRow(title: "Du prøver Skjold Media uten server",
                                   detail: "Blender Foundations åpne filmer (CC BY). Fremdrift og favoritter huskes bare mens appen er åpen.") {
                        Button("Avslutt demo") { model.exitDemo() }.buttonStyle(WebButtonStyle(kind: .danger))
                    }
                }
            } else {
                serverGroup
            }
        }
        .sheet(isPresented: $password) {
            NavigationStack { ChangePasswordView() }
                .frame(minWidth: 460, minHeight: 360)
                .environment(model)
                .tint(WebUI.accent)
        }
        .confirmationDialog("Logge ut av \(model.serverInfo?.name ?? "serveren")?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Logg ut", role: .destructive) { Task { await model.logout() } }
            Button("Avbryt", role: .cancel) {}
        }
    }

    private var serverGroup: some View {
        VStack(alignment: .leading, spacing: 24) {
            MacSettingsGroup(title: "Server") {
                MacSettingsRow(title: model.serverInfo?.name ?? "Server", detail: model.serverURL?.absoluteString) {
                    Button("Bytt server") { model.changeServer() }.buttonStyle(.web)
                }
                // Lokal forbindelse (Networking/ServerRoutes.swift)
                MacSettingsRow(title: "Tilkobling", detail: model.routes.localNote ?? "Hjemme bruker appen serverens lokale adresse, så den virker selv om internett er nede.") {
                    HStack(spacing: 10) {
                        if !model.routes.isLocal {
                            Button(model.routes.isSearching ? "Leter …" : "Sjekk tilkoblingen") { model.recheckConnection() }
                                .buttonStyle(.web)
                                .disabled(model.routes.isSearching || model.routes.isChecking)
                        }
                        ConnectionRouteBadge(routes: model.routes)
                    }
                }
                MacSettingsRow(title: "Foretrekk lokal forbindelse", detail: "Prøv den lokale adressen først når Macen er på samme nett som serveren.") {
                    MacSwitch(isOn: Binding(get: { model.routes.preferLocal }, set: { model.routes.preferLocal = $0 }))
                }
                MacSettingsRow(title: "Logg ut", detail: "Logger ut av \(model.serverInfo?.name ?? "serveren") på denne Macen.") {
                    Button("Logg ut") { confirmLogout = true }.buttonStyle(WebButtonStyle(kind: .danger))
                }
            }
        }
    }
}

private struct MacSignInSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        MacSettingsGroup {
            MacSettingsRow(title: "Koble til en enhet", detail: "Godkjenn en TV eller telefon som viser en kode eller QR-kode.") {
                Button("Koble til …") { model.linkRequest = LinkRequest(code: nil) }.buttonStyle(.webPrimary)
            }
            MacSettingsRow(title: "Passkeys", detail: "Legg til eller fjern passkeys for kontoen din.") {
                Button("Åpne i nettleseren") {
                    if let url = model.api.url("/settings/innlogging") { openURL(url) }
                }
                .buttonStyle(.web)
            }
        }
    }
}

private struct MacProfilesSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        MacSettingsGroup {
            ForEach(model.profiles) { profile in
                MacSettingsRow(title: profile.name, detail: profile.id == model.user?.id ? "Denne Macen bruker denne profilen" : nil) {
                    ProfileAvatarView(profile: profile, size: 32)
                }
            }
            MacSettingsRow(title: "Administrer profiler", detail: "Barneprofiler, aldersgrenser og PIN-koder.") {
                HStack {
                    Button("Bytt profil …") { model.showProfilePicker = true }.buttonStyle(.web)
                    Button("Åpne i nettleseren") {
                        if let url = model.api.url("/settings/profiler") { openURL(url) }
                    }
                    .buttonStyle(.web)
                }
            }
        }
    }
}

// MARK: - Skjold for Mac

private struct MacGeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var icon: AppIconChoice = AppIconSwitcher.current
    @State private var cache: Int64 = 0
    @State private var iconError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if AppIconSwitcher.isSupported {
                MacSettingsGroup(title: "Appikon", footer: iconError ?? "Ikonet i Dock byttes mens appen kjører. Finder og Launchpad viser standardikonet.") {
                    HStack(spacing: 14) {
                        ForEach(AppIconChoice.allCases) { choice in
                            Button {
                                Task {
                                    do {
                                        try await AppIconSwitcher.set(choice)
                                        icon = choice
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
                                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(icon == choice ? WebUI.accent : .clear, lineWidth: 2))
                                    Text(choice.title).font(.web(WebUI.fsSmall)).foregroundStyle(icon == choice ? WebUI.accent : WebUI.text)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
                                    .fill(icon == choice ? WebUI.accentSoft : WebUI.fill))
                                .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous)
                                    .strokeBorder(icon == choice ? WebUI.accent.opacity(0.4) : WebUI.line, lineWidth: 1))
                            }
                            .skjoldPlainButton()
                        }
                    }
                    .padding(16)
                }
            }
            MacSettingsGroup(title: "Lagring") {
                MacSettingsRow(title: "Bildebuffer", detail: Format.bytes(cache)) {
                    Button("Tøm") {
                        ImagePipeline.shared.removeAll()
                        cache = ImagePipeline.shared.diskUsage
                    }
                    .buttonStyle(.web)
                }
            }
            MacSettingsGroup(title: "Om") {
                MacSettingsRow(title: "Skjold for Mac") {
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–").foregroundStyle(WebUI.text2)
                }
                MacSettingsRow(title: "Server") {
                    Text([model.serverInfo?.name, model.serverInfo?.version].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(WebUI.text2)
                }
            }
        }
        .task { cache = ImagePipeline.shared.diskUsage }
    }
}

private struct MacPlaybackSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(MacThemeMusic.enabledKey) private var themeMusic = true
    @AppStorage(MacThemeMusic.volumeKey) private var themeVolume = "medium"

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            MacSettingsGroup(title: "Kvalitet", footer: "Kvaliteten utenfra brukes når du er koblet til serveren via internett.") {
                MacSettingsRow(title: "Kvalitet hjemme") {
                    Picker("Kvalitet hjemme", selection: macPreference(model, \.qualityWifi)) {
                        ForEach(model.qualities) { Text($0.label).tag($0.id) }
                    }
                    .macMenuPicker()
                }
                MacSettingsRow(title: "Kvalitet utenfra") {
                    Picker("Kvalitet utenfra", selection: macPreference(model, \.qualityCellular)) {
                        ForEach(model.qualities) { Text($0.label).tag($0.id) }
                    }
                    .macMenuPicker()
                }
            }
            MacSettingsGroup(title: "Avspilling") {
                MacSettingsRow(title: "Lydspråk") {
                    Picker("Lydspråk", selection: macPreference(model, \.audioLanguage)) {
                        Text("Standard for filen").tag(String?.none)
                        ForEach(Lang.common) { Text($0.name).tag(Optional($0.code)) }
                    }
                    .macMenuPicker()
                }
                MacSettingsRow(title: "Hopp over intro automatisk") { MacSwitch(isOn: macPreference(model, \.autoSkipIntro)) }
                MacSettingsRow(title: "Hopp automatisk over reklame") { MacSwitch(isOn: macPreference(model, \.autoSkipCommercials)) }
                MacSettingsRow(title: "Spill av neste episode automatisk") { MacSwitch(isOn: macPreference(model, \.autoPlayNext)) }
            }
            MacSettingsGroup(title: "Temamusikk", footer: "Seriens eller filmens temasang lavt i bakgrunnen på detaljsiden.") {
                MacSettingsRow(title: "Spill temamusikk") { MacSwitch(isOn: $themeMusic) }
                MacSettingsRow(title: "Lydnivå") {
                    Picker("Lydnivå", selection: $themeVolume) {
                        Text("Lav").tag("low")
                        Text("Middels").tag("medium")
                        Text("Høy").tag("high")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                    .disabled(!themeMusic)
                }
            }
        }
    }
}

private struct MacSubtitleSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        MacSettingsGroup {
            MacSettingsRow(title: "Vis undertekster") {
                Picker("Vis undertekster", selection: macPreference(model, \.subtitleMode)) {
                    ForEach(SubtitleMode.allCases) { Text($0.label).tag($0) }
                }
                .macMenuPicker()
            }
            MacSettingsRow(title: "Undertekstspråk") {
                Picker("Undertekstspråk", selection: macPreference(model, \.subtitleLanguage)) {
                    Text("Ingen").tag(String?.none)
                    ForEach(Lang.common) { Text($0.name).tag(Optional($0.code)) }
                }
                .macMenuPicker()
            }
        }
    }
}

private struct MacDownloadSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @State private var confirm = false

    var body: some View {
        MacSettingsGroup {
            MacSettingsRow(title: "Brukt", detail: DownloadManager.availableCapacity.map { "Ledig på Macen: \(Format.bytes($0))" }) {
                Text(Format.bytes(model.downloads.totalBytesOnDisk)).font(.webMono(WebUI.fsBody)).foregroundStyle(WebUI.text2)
            }
            MacSettingsRow(title: "Nedlastingene") {
                Button("Vis nedlastinger") { router.go(.downloads) }.buttonStyle(.web)
            }
            MacSettingsRow(title: "Slett alle nedlastinger") {
                Button("Slett alle …") { confirm = true }
                    .buttonStyle(WebButtonStyle(kind: .danger))
                    .disabled(model.downloads.entries.isEmpty)
            }
        }
        .confirmationDialog("Slette alle nedlastinger?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Slett alle", role: .destructive) { model.downloads.deleteAll() }
            Button("Avbryt", role: .cancel) {}
        }
    }
}

// MARK: - Administrer server (på web)

private struct MacServerAdminLinks: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    private static let server: [(String, String, String, UInt32)] = [
        ("server/generelt", "Generelt", "server.rack", 0x64748B),
        ("server/biblioteker", "Biblioteker", "books.vertical", 0xD9A441),
        ("server/intro", "Intro og forhåndsbilder", "film", 0x8B80F5),
        ("server/fjerntilgang", "Fjerntilgang", "cloud", 0x38BDF8),
        ("server/brukere", "Brukere og deling", "person.2", 0xA78BFA),
        ("server/transkoding", "Transkoding", "cpu", 0xEF4444),
        ("server/nedlastere", "Nedlastere", "icloud.and.arrow.down", 0x14B8A6),
        ("server/direkte-tv", "Direkte-TV", "tv", 0xE53935),
        ("server/gratis-filmer", "Gratis filmer", "film.stack", 0x10B981),
        ("server/plex-synk", "Plex-synk", "arrow.left.arrow.right", 0x22B8CF),
        ("server/metadata", "Metadata og plugins", "puzzlepiece", 0xEC4899),
        ("server/oppgaver", "Planlagte oppgaver", "clock", 0xF97316),
        ("server/avansert", "Avansert", "slider.horizontal.3", 0x94A3B8),
    ]

    private static let status: [(String, String, String, UInt32)] = [
        ("status/dashbord", "Dashbord", "gauge.with.dots.needle.33percent", 0x22C55E),
        ("status/statistikk", "Statistikk", "chart.bar", 0xD9A441),
        ("status/aktivitet", "Aktivitet", "waveform.path.ecg", 0x0EA5E9),
        ("status/historikk", "Historikk", "calendar", 0x6366F1),
        ("status/foresporsler", "Forespørsler", "tray", 0xFB923C),
        ("status/logger", "Logger og varsler", "doc.text", 0xF43F5E),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            links(model.serverInfo?.name ?? "Server", Self.server)
            links("Status", Self.status)
        }
    }

    private func links(_ title: String, _ list: [(String, String, String, UInt32)]) -> some View {
        MacSettingsGroup(title: title) {
            ForEach(list, id: \.0) { entry in
                Button {
                    if let url = model.api.url("/settings/\(entry.0)") { openURL(url) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: entry.2)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(macHex: entry.3)))
                        Text(entry.1).font(.web(WebUI.fsBody))
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold)).foregroundStyle(WebUI.text3)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .contentShape(Rectangle())
                }
                .skjoldPlainButton()
            }
        }
    }
}
#endif
