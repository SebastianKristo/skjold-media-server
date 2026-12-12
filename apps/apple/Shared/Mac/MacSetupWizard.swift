#if os(macOS)
import SwiftUI

// Oppsettveiviseren på Mac: samme oppsett som /oppsett på web (ServerSetupWizard.tsx, setupwizard.css). Ingen Liquid
// Glass (CLAUDE.md regel 2, unntaket for Mac): stegliste til venstre, kort med fyll og 1 px kant, webens brytere,
// nedtrekk og felt. Modellen og API-et er felles med iPhone og iPad (Screens/SetupWizardModel.swift).

struct MacSetupWizard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var wizard = SetupWizardModel()
    @State private var browse: SetupFolderRequest?
    @State private var showLinkDevice = false

    var body: some View {
        ZStack {
            OnboardingBackground()
            GeometryReader { geo in
                let narrow = geo.size.width < 860
                HStack(alignment: .top, spacing: 10) {
                    if !narrow {
                        sidebar
                            .frame(width: 250)
                            .padding(.top, 52 + 64)
                    }
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 20) {
                                Color.clear.frame(height: 0).id("top")
                                if narrow {
                                    VStack(alignment: .leading, spacing: 18) {
                                        brand
                                        SetupProgressLine(step: wizard.step)
                                    }
                                    if wizard.canGoBack { backButton }
                                }
                                content(narrow: narrow)
                            }
                            .frame(maxWidth: 820, alignment: .leading)
                            .padding(.leading, narrow ? 0 : 62)
                            .padding(.top, narrow ? 28 : 64)
                            .padding(.bottom, 64)
                            .padding(.trailing, 28)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .onChange(of: wizard.step) { _, _ in proxy.scrollTo("top", anchor: .top) }
                    }
                }
                .frame(maxWidth: 1160, alignment: .leading)
                .padding(.leading, 28)
                .frame(maxWidth: .infinity)
            }
        }
        .environment(\.colorScheme, .dark)
        .task { await wizard.load(model.api) }
        .sheet(item: $browse) { request in
            MacSetupFolderDialog(initial: request.initial) { path in
                wizard.setPath(path, at: request.index)
            }
            .environment(model)
        }
        .sheet(isPresented: $showLinkDevice) {
            MacLinkDeviceSheet().environment(model)
        }
    }

    // MARK: Steglisten

    private var brand: some View {
        VStack(alignment: .leading, spacing: 6) {
            BrandWordmark(height: 22)
            Text("Førstegangsoppsett")
                .font(.web(WebUI.fsSmall))
                .foregroundStyle(OnboardingPalette.secondary)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 44) {
            brand
            SetupStepList(wizard: wizard, username: model.user?.username)
        }
    }

    private var backButton: some View {
        Button {
            wizard.back()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Tilbake")
        .accessibilityLabel("Tilbake")
    }

    // MARK: Innholdet

    @ViewBuilder
    private func content(narrow: Bool) -> some View {
        if let loadError = wizard.loadError {
            WebErrorLine(text: "Fikk ikke hentet innstillingene: \(loadError)")
            Button("Prøv igjen") { Task { await wizard.load(model.api) } }.buttonStyle(.web)
        } else if !wizard.isLoaded {
            Text("Henter innstillingene …").foregroundStyle(OnboardingPalette.secondary)
        } else {
            head
                .overlay(alignment: .topLeading) {
                    if !narrow && wizard.canGoBack {
                        backButton.offset(x: -62, y: 6)
                    }
                }
            stepBody
        }
        footer(narrow: narrow)
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(wizard.step.title)
                .font(.system(size: 48, weight: .bold))
                .tracking(-1.6)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text(wizard.step == .ferdig ? wizard.doneText : wizard.step.text)
                .font(.system(size: 17))
                .foregroundStyle(OnboardingPalette.secondary)
                .lineSpacing(4)
                .frame(maxWidth: 640, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var stepBody: some View {
        switch wizard.step {
        case .konto: EmptyView()
        case .server: serverStep
        case .avspilling: playbackStep
        case .biblioteker: librariesStep
        case .metadata: metadataStep
        case .tilgang: accessStep
        case .funksjoner: featuresStep
        case .ferdig: doneStep
        }
    }

    private var serverStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            MacSetupCard {
                MacSettingsRow(title: "Servernavn", detail: "Vises på innloggingen og i appene.") {
                    WebTextField(label: "Servernavn", text: $wizard.draft.serverName, prompt: "Skjold")
                }
                MacSettingsRow(title: "Offentlig adresse",
                               detail: "Adressen folk åpner i nettleseren utenfra. Brukes også i lenker og varsler. Tomt = bare hjemme eller via Skjold Cloud.") {
                    WebTextField(label: "Offentlig adresse", text: $wizard.draft.remoteUrl, prompt: "https://media.eksempel.no", mono: true)
                }
            }
            MacSetupDisclosure(title: "Bak en omvendt proxy eller VPN?", description: "Valgfritt") {
                MacSetupCard {
                    MacSetupStackedRow(title: "Lokale nettverk",
                                       detail: "Adresser (CIDR) som alltid regnes som hjemme, i tillegg til private adresser. Tomt = bare private nett.") {
                        WebTextField(label: "Lokale nettverk", text: $wizard.draft.localNetworks,
                                     prompt: "192.168.1.0/24, 10.8.0.0/16", width: nil, mono: true)
                    }
                }
            }
        }
    }

    private var playbackStep: some View {
        let off = wizard.draft.disableVideoTranscoding
        return VStack(alignment: .leading, spacing: 20) {
            MacSetupCard {
                MacSettingsRow(title: "Videotranskoding",
                               detail: "Av: video gjøres aldri om. Skjold pakker fortsatt om filer og gjør om lyd for enheter som trenger det.") {
                    WebSwitch(isOn: $wizard.videoTranscoding, label: "Videotranskoding")
                }
                VStack(alignment: .leading, spacing: 0) {
                    MacSettingsRow(title: "Maskinvareakselerasjon", detail: "Bruk grafikkbrikken til å dekode og kode video.") {
                        WebSelect(label: "Maskinvareakselerasjon", value: $wizard.draft.hwAccel, options: SetupOptions.hardware)
                            .disabled(off)
                    }
                    if let found = wizard.hardwareFound {
                        Label(found.text, systemImage: found.ok ? "checkmark" : "exclamationmark.triangle")
                            .font(.system(size: 13.5))
                            .foregroundStyle(found.ok ? WebUI.success : Brand.goldLight)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 16)
                            .padding(.top, -6)
                    }
                }
                MacSettingsRow(title: "Kvalitet", detail: "Raskere bruker mindre kraft, bedre gir et finere bilde.") {
                    WebSelect(label: "Kvalitet", value: $wizard.draft.transcodeQuality, options: SetupOptions.quality)
                        .disabled(off)
                }
            }
            MacSetupCard {
                MacSettingsRow(title: "HDR-tonemapping",
                               detail: "Gjør HDR-video om til vanlig bilde for skjermer som ikke kan vise HDR, så fargene ikke blir bleke.") {
                    WebSwitch(isOn: $wizard.draft.hdrToneMapping, label: "HDR-tonemapping")
                        .disabled(off)
                }
            }
        }
    }

    private var librariesStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !wizard.libraries.isEmpty {
                MacSetupCard {
                    ForEach(wizard.libraries) { library in
                        HStack(spacing: 14) {
                            Image(systemName: library.isShows ? "tv" : "film")
                                .font(.system(size: 17))
                                .foregroundStyle(WebUI.text2)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(library.name).font(.web(WebUI.fsBody, .semibold))
                                Text(library.paths.joined(separator: " · "))
                                    .font(.webMono(12, medium: false))
                                    .foregroundStyle(WebUI.text2)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 8)
                            Text(library.isShows ? "Serier" : "Filmer")
                                .font(.web(WebUI.fsCaption, .medium))
                                .foregroundStyle(Brand.goldLight)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Brand.gold.opacity(0.14)))
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 14)
                    }
                }
            }
            newLibrary
        }
    }

    private var newLibrary: some View {
        MacSetupCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Nytt bibliotek").font(.web(WebUI.fsBody, .semibold)).padding(.bottom, 4)
                label("Type")
                HStack(spacing: 10) {
                    typeTile("movies", label: "Filmer", systemImage: "film")
                    typeTile("shows", label: "Serier", systemImage: "tv")
                    Spacer(minLength: 0)
                }
                label("Navn")
                WebTextField(label: "Navn", text: $wizard.newLibraryName, prompt: wizard.fallbackLibraryName, width: nil)
                label("Mapper")
                ForEach(wizard.newLibraryPaths.indices, id: \.self) { index in
                    HStack(spacing: 10) {
                        Image(systemName: "folder")
                            .font(.system(size: 15))
                            .foregroundStyle(WebUI.text2)
                        WebTextField(label: "Mappe \(index + 1)", text: Binding(
                            get: { wizard.newLibraryPaths.indices.contains(index) ? wizard.newLibraryPaths[index] : "" },
                            set: { wizard.setPath($0, at: index) }
                        ), prompt: wizard.pathPrompt, width: nil, mono: true)
                        Button("Bla gjennom") {
                            let current = wizard.newLibraryPaths.indices.contains(index) ? wizard.newLibraryPaths[index] : ""
                            browse = SetupFolderRequest(index: index, initial: current)
                        }
                        .buttonStyle(WebButtonStyle(height: 36))
                        if wizard.newLibraryPaths.count > 1 {
                            WebIconButton(systemImage: "xmark", label: "Fjern mappen", size: 36, iconSize: 13) {
                                wizard.removePath(at: index)
                            }
                        }
                    }
                }
                if let error = wizard.libraryError {
                    WebErrorLine(text: error)
                }
                if let notice = wizard.libraryNotice {
                    Label(notice, systemImage: "checkmark")
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.success)
                }
                HStack(spacing: 10) {
                    Button {
                        wizard.addPath()
                    } label: {
                        Label("Legg til mappe", systemImage: "plus")
                    }
                    .buttonStyle(WebButtonStyle(height: 36))
                    Spacer(minLength: 8)
                    Button(wizard.addingLibrary ? "Legger til …" : "Legg til bibliotek") {
                        Task { await wizard.addLibrary(model.api) }
                    }
                    .buttonStyle(.webPrimary)
                    .disabled(wizard.addingLibrary || wizard.cleanLibraryPaths.isEmpty)
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 22)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.web(WebUI.fsControl, .medium)).padding(.top, 6)
    }

    private func typeTile(_ type: String, label: String, systemImage: String) -> some View {
        let on = wizard.newLibraryType == type
        return Button {
            wizard.newLibraryType = type
        } label: {
            VStack(spacing: 8) {
                Image(systemName: systemImage).font(.system(size: 22))
                Text(label).font(.system(size: 13.5, weight: .medium))
            }
            .foregroundStyle(on ? Color.white : OnboardingPalette.secondary)
            .frame(width: 140, height: 78)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(on ? 0.10 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(on ? Color.white.opacity(0.5) : Color.white.opacity(0.06), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var metadataStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            MacSetupCard {
                MacSettingsRow(title: "Metadataspråk", detail: "Titler og beskrivelser hentes på dette språket når det finnes.") {
                    WebSelect(label: "Metadataspråk", value: $wizard.draft.metadataLanguage,
                              options: SetupOptions.languages(including: wizard.draft.metadataLanguage))
                }
                MacSettingsRow(title: "Undertekstspråk", detail: "Språkkoder i rekkefølge, f.eks. nor,eng.") {
                    WebTextField(label: "Undertekstspråk", text: $wizard.draft.subtitleLanguages, prompt: "nor,eng", mono: true)
                }
            }
            MacSetupCard {
                MacSettingsRow(title: "OpenSubtitles", detail: "Den største samlingen av undertekster. Krever en gratis konto.") {
                    WebSwitch(isOn: $wizard.openSubtitlesOn, label: "OpenSubtitles")
                }
                if wizard.openSubtitlesOn {
                    MacSettingsRow(title: "Brukernavn") {
                        WebTextField(label: "Brukernavn", text: $wizard.draft.openSubtitlesUsername)
                    }
                    MacSettingsRow(title: "Passord") {
                        WebTextField(label: "Passord", text: $wizard.draft.openSubtitlesPassword, secure: true)
                    }
                    MacSettingsRow(title: "API-nøkkel", detail: "Valgfritt. Lag en under «API consumers» på kontoen din.") {
                        WebTextField(label: "API-nøkkel", text: $wizard.draft.openSubtitlesApiKey, secure: true, mono: true)
                    }
                }
            }
            MacSetupDisclosure(title: "Egen TMDB-nøkkel", description: "Valgfritt. Skjold virker uten.") {
                MacSetupCard {
                    MacSettingsRow(title: "TMDB API-nøkkel", detail: "Gratis på themoviedb.org. Gir egne grenser for oppslag.") {
                        WebTextField(label: "TMDB API-nøkkel", text: $wizard.draft.tmdbApiKey, secure: true, mono: true)
                    }
                }
            }
        }
    }

    private var accessStep: some View {
        let draft = wizard.draft
        return MacSetupCard {
            MacSettingsRow(title: "Hjemme", detail: "Den lokale adressen. Brukes også til casting.") {
                address(wizard.localAddress ?? (wizard.localAddressLoaded ? "Fant ikke adressen" : "Finner adressen …"))
            }
            MacSettingsRow(title: "Utenfra",
                           detail: !draft.remoteUrl.isEmpty ? "Den offentlige adressen du valgte."
                               : draft.cloudPairedAt != nil ? "Koblet til Skjold Cloud."
                               : "Ikke satt opp ennå. Koble til Skjold Cloud for tilgang uten å åpne porter.") {
                if !draft.remoteUrl.isEmpty {
                    address(draft.remoteUrl)
                } else if draft.cloudPairedAt != nil {
                    Label("Skjold Cloud", systemImage: "checkmark")
                        .font(.web(WebUI.fsControl))
                        .foregroundStyle(WebUI.success)
                } else {
                    Button("Sett opp") { openWeb("/settings/server/fjerntilgang") }
                        .buttonStyle(WebButtonStyle(height: 36))
                }
            }
            MacSettingsRow(title: "Logg inn på en TV eller ny enhet",
                           detail: "Vis koden fra appen her, så slipper du å skrive passord på fjernkontrollen.") {
                Button("Koble til en enhet") { showLinkDevice = true }
                    .buttonStyle(WebButtonStyle(height: 36))
            }
        }
    }

    private func address(_ text: String) -> some View {
        Text(text)
            .font(.webMono(13, medium: false))
            .foregroundStyle(WebUI.text)
            .textSelection(.enabled)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    private var featuresStep: some View {
        MacSetupCard {
            MacSettingsRow(title: "Hopp over intro og rulletekst",
                           detail: "Skjold finner introer og rulletekster, så du kan hoppe over dem. Bruker prosessoren når nye episoder kommer.") {
                WebSwitch(isOn: $wizard.skipMarkers, label: "Hopp over intro og rulletekst")
            }
            MacSettingsRow(title: "Forhåndsbilder i tidslinjen", detail: "Små bilder når du spoler. Lages om natten og når nye filer kommer.") {
                WebSwitch(isOn: $wizard.trickplay, label: "Forhåndsbilder i tidslinjen")
            }
            MacSettingsRow(title: "Skann biblioteker automatisk", detail: "Nye filer dukker opp av seg selv når de legges i mappene.") {
                WebSwitch(isOn: $wizard.draft.libraryAutoScan, label: "Skann biblioteker automatisk")
            }
            MacSettingsRow(title: "Lag samlinger automatisk", detail: "Filmserier samles, f.eks. alle filmene i en trilogi.") {
                WebSwitch(isOn: $wizard.draft.autoCollections, label: "Lag samlinger automatisk")
            }
            MacSettingsRow(title: "Temamusikk på detaljsider", detail: "Spiller seriens kjenningsmelodi lavt når du åpner den.") {
                WebSwitch(isOn: $wizard.draft.themeMusicEnabled, label: "Temamusikk på detaljsider")
            }
            MacSettingsRow(title: "Sikkerhetskopi av databasen", detail: "Hver natt i vedlikeholdsvinduet. Filmene og seriene kopieres ikke.") {
                WebSwitch(isOn: $wizard.draft.backupEnabled, label: "Sikkerhetskopi av databasen")
            }
            MacSettingsRow(title: "Tillat sletting av media", detail: "Administratorer kan slette filer fra disken i appene og på web.") {
                WebSwitch(isOn: $wizard.draft.allowMediaDeletion, label: "Tillat sletting av media")
            }
        }
    }

    private var doneStep: some View {
        MacSetupCard {
            ForEach(SetupStep.allCases.filter { $0 != .ferdig }) { step in
                MacSetupDoneRow(label: step.label, summary: wizard.doneSummary(step, username: model.user?.username),
                                enabled: step != .konto) {
                    wizard.jump(to: step)
                }
            }
        }
    }

    // MARK: Foten

    private func footer(narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = wizard.saveError {
                WebErrorLine(text: error)
            }
            HStack(spacing: 18) {
                if wizard.step == .ferdig {
                    MacSetupCTA(title: "Gå til Skjold") { model.finishSetupWizard() }
                    skipButton("Åpne innstillingene") { openWeb("/settings/server/generelt") }
                } else {
                    MacSetupCTA(title: wizard.saving ? "Lagrer …" : "Fortsett") {
                        Task { await wizard.saveAndNext(model.api) }
                    }
                    .disabled(wizard.saving || !wizard.isLoaded)
                    skipButton("Hopp over") { wizard.skip() }
                    if !narrow, let hint = wizard.step.hint(onWeb: false) {
                        Spacer(minLength: 12)
                        Text(hint)
                            .font(.system(size: 13))
                            .foregroundStyle(OnboardingPalette.tertiary)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            if narrow, wizard.step != .ferdig, let hint = wizard.step.hint(onWeb: false) {
                Text(hint)
                    .font(.system(size: 13))
                    .foregroundStyle(OnboardingPalette.tertiary)
            }
        }
        .padding(.top, 8)
    }

    private func skipButton(_ title: String, action: @escaping () -> Void) -> some View {
        MacSetupTextButton(title: title, action: action)
    }

    private func openWeb(_ path: String) {
        if let url = model.api.url(path) { openURL(url) }
    }
}

// MARK: - Byggeklosser

/// Kortet (`.agroup` i veiviseren): mørk flate med 1 px kant, rader skilt av tynne linjer.
private struct MacSetupCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            _VariadicView.Tree(MacSetupDivided()) { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color(.sRGB, red: 26 / 255, green: 26 / 255, blue: 30 / 255, opacity: 0.82)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(WebUI.line, lineWidth: 1))
    }
}

private struct MacSetupDivided: _VariadicView_MultiViewRoot {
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

/// Rad med etikett og hjelpetekst over et bredt felt (`Row stack`).
private struct MacSetupStackedRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.web(WebUI.fsBody, .medium))
                if let detail {
                    Text(detail)
                        .font(.web(WebUI.fsSmall))
                        .foregroundStyle(WebUI.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            control
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// «Bak en omvendt proxy eller VPN?» og «Egen TMDB-nøkkel» (`Disclosure`).
private struct MacSetupDisclosure<Content: View>: View {
    let title: String
    let description: String
    @ViewBuilder var content: Content
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { open.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(WebUI.text2)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.web(WebUI.fsBody, .semibold)).foregroundStyle(WebUI.text)
                        Text(description).font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            if open {
                content
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color(.sRGB, red: 26 / 255, green: 26 / 255, blue: 30 / 255, opacity: hovering ? 0.7 : 0.6)))
    }
}

/// En rad i sammendraget på Ferdig: gul hake, steget og sammendraget til høyre. Trykk for å gå tilbake til steget.
private struct MacSetupDoneRow: View {
    let label: String
    let summary: String
    let enabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(Brand.gold)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(white: 0.07))
                }
                .frame(width: 22, height: 22)
                Text(label).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                Spacer(minLength: 8)
                Text(summary).font(.system(size: 13.5)).foregroundStyle(OnboardingPalette.secondary).lineLimit(1)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(hovering && enabled ? WebUI.fill : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(enabled)
        .onHover { hovering = $0 }
    }
}

/// Den hvite kapselknappen (`.swz__cta`): 48 høy, minst 150 bred.
private struct MacSetupCTA: View {
    let title: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color(white: 0.07))
                .padding(.horizontal, 28)
                .frame(minWidth: 150, minHeight: 48)
                .background(Capsule().fill(Color.white))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .opacity(isEnabled ? 1 : 0.6)
    }
}

/// «Hopp over» og «Åpne innstillingene» (`.swz__skip`): hvit tekst, gull ved hover.
private struct MacSetupTextButton: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(hovering ? Brand.goldLight : Color.white)
                .padding(.horizontal, 10)
                .frame(height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Mappevelgeren

/// «Velg mappe» som webdialogen (FolderBrowser.tsx): stien øverst, mappene under, «Velg denne mappen» nederst.
private struct MacSetupFolderDialog: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var browser: SetupFolderBrowserModel
    let onPick: (String) -> Void

    init(initial: String?, onPick: @escaping (String) -> Void) {
        _browser = State(initialValue: SetupFolderBrowserModel(initial: initial))
        self.onPick = onPick
    }

    var body: some View {
        WebDialog("Velg mappe", systemImage: "folder", width: 520, onClose: { dismiss() }) {
            HStack(spacing: 8) {
                WebTextField(label: "Sti", text: $browser.manual, width: nil, mono: true, onSubmit: { browser.go() })
                Button("Gå") { browser.go() }.buttonStyle(.webSmall)
            }
            if let error = browser.error {
                WebErrorLine(text: error)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if let listing = browser.listing {
                        if let parent = listing.parent {
                            MacSetupFolderRow(title: "..", systemImage: "arrow.turn.left.up") { browser.open(parent) }
                        }
                        if listing.dirs.isEmpty {
                            Text("Ingen undermapper")
                                .font(.web(WebUI.fsSmall))
                                .foregroundStyle(WebUI.text2)
                                .padding(12)
                        }
                        ForEach(listing.dirs, id: \.self) { dir in
                            MacSetupFolderRow(title: SetupFolderListing.name(dir), systemImage: "folder") { browser.openChild(dir) }
                        }
                    } else if browser.loading {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(20)
                    }
                }
            }
            .frame(height: 320)
        } footer: {
            Button("Avbryt") { dismiss() }.buttonStyle(.web)
            Button("Velg denne mappen") {
                if let listing = browser.listing {
                    onPick(listing.path)
                    dismiss()
                }
            }
            .buttonStyle(.webPrimary)
            .disabled(browser.listing == nil)
        }
        .environment(\.colorScheme, .dark)
        .task(id: browser.path) { await browser.load(model.api) }
    }
}

private struct MacSetupFolderRow: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage).font(.system(size: 15)).foregroundStyle(WebUI.text2).frame(width: 20)
                Text(title).font(.web(WebUI.fsControl)).foregroundStyle(WebUI.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: WebUI.rSM, style: .continuous).fill(hovering ? WebUI.fillHover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
#endif
