import SwiftUI

// Oppsettveiviseren for serveren (modellen og API-et i SetupWizardModel.swift).
// iPhone: fremdriftslinje «Steg N av 8 · …» øverst. iPad (vanlig bredde): stegliste til venstre som på web.
// Samme mal som oppsett og innlogging (CLAUDE.md regel 3) og Liquid Glass via hjelperne i Theme.swift (regel 2).
// Mac har sin egen visning uten glass (Mac/MacSetupWizard.swift). Ikke på Apple TV.

#if os(iOS) || os(macOS)

// MARK: - Delt med Mac: steglisten og fremdriftslinjen

/// Steglisten til venstre: gul hake og kort sammendrag under ferdige steg, ring rundt gjeldende steg.
struct SetupStepList: View {
    let wizard: SetupWizardModel
    let username: String?
    var labelSize: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(SetupStep.allCases) { step in
                row(step, isLast: step == SetupStep.allCases.last)
            }
        }
    }

    private enum RowState { case done, current, todo }

    private func rowState(_ step: SetupStep) -> RowState {
        if step == wizard.step { return .current }
        return wizard.visited.contains(step) ? .done : .todo
    }

    private func row(_ step: SetupStep, isLast: Bool) -> some View {
        let state = rowState(step)
        let sub = state == .done ? wizard.summary(step, username: username) : nil
        return Button {
            wizard.jump(to: step)
        } label: {
            HStack(alignment: .top, spacing: 14) {
                dot(state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.label)
                        .font(.system(size: labelSize, weight: state == .current ? .semibold : .medium))
                        .foregroundStyle(state == .todo ? OnboardingPalette.secondary : Color.white)
                    if let sub {
                        Text(sub)
                            .font(.system(size: 13))
                            .foregroundStyle(OnboardingPalette.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.top, 1)
                Spacer(minLength: 0)
            }
            .padding(.top, 8)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topLeading) {
                // Linjen mellom prikkene
                if !isLast {
                    Rectangle()
                        .fill(state == .done ? Brand.gold.opacity(0.55) : Color.white.opacity(0.07))
                        .frame(width: 2)
                        .padding(.top, 34)
                        .padding(.bottom, -4)
                        .padding(.leading, 10)
                }
            }
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .allowsHitTesting(wizard.canJump(to: step))
        .accessibilityLabel([step.label, sub].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(state == .current ? .isSelected : [])
    }

    @ViewBuilder
    private func dot(_ state: RowState) -> some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(Brand.gold)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(white: 0.07))
            case .current:
                Circle().strokeBorder(Color.white, lineWidth: 2)
                Circle().fill(Color.white).frame(width: 10, height: 10)
            case .todo:
                Circle()
                    .fill(Color.white.opacity(0.06))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            }
        }
        .frame(width: 22, height: 22)
    }
}

/// «Steg 3 av 8 · Avspilling» med en tynn gul linje under (iPhone og smale vinduer).
struct SetupProgressLine: View {
    let step: SetupStep

    var body: some View {
        let total = SetupStep.allCases.count
        VStack(alignment: .leading, spacing: 10) {
            Text("Steg \(step.index + 1) av \(total) · \(step.label)")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(OnboardingPalette.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule()
                        .fill(Brand.gold)
                        .frame(width: geo.size.width * CGFloat(step.index + 1) / CGFloat(total))
                }
            }
            .frame(height: 3)
            .animation(.easeInOut(duration: 0.3), value: step)
        }
        .accessibilityElement(children: .combine)
    }
}

#endif

#if os(iOS)

// MARK: - iPhone og iPad

struct ServerSetupWizard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @State private var wizard = SetupWizardModel()
    @State private var browse: SetupFolderRequest?
    @State private var showLinkDevice = false

    private var regular: Bool { sizeClass == .regular }

    var body: some View {
        ZStack {
            OnboardingBackground()
            if regular { padLayout } else { phoneLayout }
        }
        .environment(\.colorScheme, .dark)
        .task { await wizard.load(model.api) }
        .sheet(item: $browse) { request in
            SetupFolderSheet(initial: request.initial) { path in
                wizard.setPath(path, at: request.index)
            }
            .environment(model)
        }
        .sheet(isPresented: $showLinkDevice) {
            LinkDeviceSheet().environment(model)
        }
    }

    // MARK: Oppsett

    private var phoneLayout: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 16) {
                        brand(height: 20)
                        SetupProgressLine(step: wizard.step)
                    }
                    .id("top")
                    if wizard.canGoBack {
                        OnboardingBackButton { wizard.back() }
                    }
                    content
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 36)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: wizard.step) { _, _ in
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("top", anchor: .top) }
            }
        }
    }

    private var padLayout: some View {
        HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 40) {
                brand(height: 22)
                SetupStepList(wizard: wizard, username: model.user?.username)
                Spacer(minLength: 0)
            }
            .frame(width: 250)
            .padding(.top, 56)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        // Plass til tilbakeknappen, så innholdet ikke hopper når den kommer
                        HStack {
                            if wizard.canGoBack {
                                OnboardingBackButton { wizard.back() }
                            }
                        }
                        .frame(height: 44)
                        .id("top")
                        content
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.top, 44)
                    .padding(.bottom, 48)
                    .padding(.trailing, 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: wizard.step) { _, _ in
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo("top", anchor: .top) }
                }
            }
        }
        .padding(.leading, 48)
    }

    private func brand(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            BrandWordmark(height: height)
            Text("Førstegangsoppsett")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(OnboardingPalette.secondary)
        }
    }

    // MARK: Innholdet i steget

    @ViewBuilder
    private var content: some View {
        if let loadError = wizard.loadError {
            VStack(alignment: .leading, spacing: 14) {
                OnboardingErrorRow(message: "Fikk ikke hentet innstillingene: \(loadError)")
                OnboardingSecondaryButton(title: "Prøv igjen", systemImage: "arrow.clockwise") {
                    Task { await wizard.load(model.api) }
                }
            }
        } else if !wizard.isLoaded {
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text("Henter innstillingene …").foregroundStyle(OnboardingPalette.secondary)
            }
            .padding(.vertical, 24)
        } else {
            VStack(alignment: .leading, spacing: 20) {
                SetupHead(title: wizard.step.title,
                          text: wizard.step == .ferdig ? wizard.doneText : wizard.step.text,
                          large: regular)
                stepBody
            }
            .id(wizard.step)
            .transition(.opacity)
        }
        footer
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
        VStack(alignment: .leading, spacing: 14) {
            SetupCard {
                SetupTextRow(title: "Servernavn", help: "Vises på innloggingen og i appene.", systemImage: "server.rack",
                             text: $wizard.draft.serverName, prompt: "Skjold", plainText: true)
                FieldDivider()
                SetupTextRow(title: "Offentlig adresse",
                             help: "Adressen folk åpner i nettleseren utenfra. Brukes også i lenker og varsler. Tomt = bare hjemme eller via Skjold Cloud.",
                             systemImage: "globe", text: $wizard.draft.remoteUrl, prompt: "https://media.eksempel.no",
                             mono: true, keyboard: .URL)
            }
            SetupDisclosure(title: "Bak en omvendt proxy eller VPN?", description: "Valgfritt") {
                SetupTextRow(title: "Lokale nettverk",
                             help: "Adresser (CIDR) som alltid regnes som hjemme, i tillegg til private adresser. Tomt = bare private nett.",
                             systemImage: "network", text: $wizard.draft.localNetworks, prompt: "192.168.1.0/24, 10.8.0.0/16",
                             mono: true)
            }
        }
    }

    private var playbackStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            SetupCard {
                SetupToggleRow(title: "Videotranskoding",
                               help: "Av: video gjøres aldri om. Skjold pakker fortsatt om filer og gjør om lyd for enheter som trenger det.",
                               isOn: $wizard.videoTranscoding)
                FieldDivider()
                SetupPickerRow(title: "Maskinvareakselerasjon", help: "Bruk grafikkbrikken til å dekode og kode video.",
                               selection: $wizard.draft.hwAccel, options: SetupOptions.hardware)
                    .disabled(wizard.draft.disableVideoTranscoding)
                if let found = wizard.hardwareFound {
                    SetupFoundLine(ok: found.ok, text: found.text)
                }
                FieldDivider()
                SetupPickerRow(title: "Kvalitet", help: "Raskere bruker mindre kraft, bedre gir et finere bilde.",
                               selection: $wizard.draft.transcodeQuality, options: SetupOptions.quality)
                    .disabled(wizard.draft.disableVideoTranscoding)
            }
            SetupCard {
                SetupToggleRow(title: "HDR-tonemapping",
                               help: "Gjør HDR-video om til vanlig bilde for skjermer som ikke kan vise HDR, så fargene ikke blir bleke.",
                               isOn: $wizard.draft.hdrToneMapping)
                    .disabled(wizard.draft.disableVideoTranscoding)
            }
        }
    }

    private var librariesStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !wizard.libraries.isEmpty {
                SetupCard {
                    ForEach(Array(wizard.libraries.enumerated()), id: \.element.id) { offset, library in
                        if offset > 0 { FieldDivider() }
                        SetupLibraryRow(library: library)
                    }
                }
            }
            newLibraryCard
        }
    }

    private var newLibraryCard: some View {
        SetupCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Nytt bibliotek")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.bottom, 2)
                SetupLabel("Type")
                GlassGroup(spacing: 10) {
                    HStack(spacing: 10) {
                        typeTile("movies", label: "Filmer", systemImage: "film")
                        typeTile("shows", label: "Serier", systemImage: "tv")
                    }
                }
                SetupLabel("Navn")
                SetupField(systemImage: "character.cursor.ibeam", text: $wizard.newLibraryName,
                           prompt: wizard.fallbackLibraryName, plainText: true)
                SetupLabel("Mapper")
                ForEach(wizard.newLibraryPaths.indices, id: \.self) { index in
                    pathRow(index)
                }
                if let error = wizard.libraryError {
                    OnboardingErrorRow(message: error)
                }
                if let notice = wizard.libraryNotice {
                    SetupFoundLine(ok: true, text: notice, inset: false)
                }
                GlassGroup(spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            addFolderButton
                            Spacer(minLength: 8)
                            addLibraryButton
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            addFolderButton
                            addLibraryButton
                        }
                    }
                }
                .padding(.top, 6)
            }
            .padding(18)
        }
    }

    private func typeTile(_ type: String, label: String, systemImage: String) -> some View {
        let on = wizard.newLibraryType == type
        return Button {
            withAnimation(.spring(duration: 0.3)) { wizard.newLibraryType = type }
        } label: {
            VStack(spacing: 8) {
                Image(systemName: systemImage).font(.system(size: 22, weight: .regular))
                Text(label).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(on ? Color.white : OnboardingPalette.secondary)
            .frame(maxWidth: .infinity, minHeight: 78)
            .skjoldGlass(.clear, cornerRadius: 14, tint: on ? Color.white.opacity(0.10) : nil, interactive: true)
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(on ? Color.white.opacity(0.5) : Color.white.opacity(0.06), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .skjoldPlainButton()
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func pathRow(_ index: Int) -> some View {
        HStack(spacing: 8) {
            SetupField(systemImage: "folder", text: Binding(
                get: { wizard.newLibraryPaths.indices.contains(index) ? wizard.newLibraryPaths[index] : "" },
                set: { wizard.setPath($0, at: index) }
            ), prompt: wizard.pathPrompt, mono: true)
            Button("Bla gjennom") {
                let current = wizard.newLibraryPaths.indices.contains(index) ? wizard.newLibraryPaths[index] : ""
                browse = SetupFolderRequest(index: index, initial: current)
            }
            .skjoldSecondaryButton()
            .fixedSize()
            if wizard.newLibraryPaths.count > 1 {
                GlassIconButton(systemImage: "xmark", label: "Fjern mappen", size: 36, kind: .clear) {
                    wizard.removePath(at: index)
                }
            }
        }
    }

    private var addFolderButton: some View {
        Button {
            wizard.addPath()
        } label: {
            Label("Legg til mappe", systemImage: "plus")
        }
        .skjoldSecondaryButton()
    }

    private var addLibraryButton: some View {
        Button {
            Task { await wizard.addLibrary(model.api) }
        } label: {
            Text(wizard.addingLibrary ? "Legger til …" : "Legg til bibliotek").fontWeight(.semibold)
        }
        .skjoldPrimaryButton()
        .disabled(wizard.addingLibrary || wizard.cleanLibraryPaths.isEmpty)
    }

    private var metadataStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            SetupCard {
                SetupPickerRow(title: "Metadataspråk", help: "Titler og beskrivelser hentes på dette språket når det finnes.",
                               selection: $wizard.draft.metadataLanguage,
                               options: SetupOptions.languages(including: wizard.draft.metadataLanguage))
                FieldDivider()
                SetupTextRow(title: "Undertekstspråk", help: "Språkkoder i rekkefølge, f.eks. nor,eng.",
                             systemImage: "captions.bubble", text: $wizard.draft.subtitleLanguages, prompt: "nor,eng", mono: true)
            }
            SetupCard {
                SetupToggleRow(title: "OpenSubtitles", help: "Den største samlingen av undertekster. Krever en gratis konto.",
                               isOn: $wizard.openSubtitlesOn.animation(.spring(duration: 0.3)))
                if wizard.openSubtitlesOn {
                    FieldDivider()
                    SetupTextRow(title: "Brukernavn", systemImage: "person", text: $wizard.draft.openSubtitlesUsername,
                                 prompt: "Brukernavn")
                    FieldDivider()
                    SetupTextRow(title: "Passord", systemImage: "lock", text: $wizard.draft.openSubtitlesPassword,
                                 prompt: "Passord", secure: true)
                    FieldDivider()
                    SetupTextRow(title: "API-nøkkel", help: "Valgfritt. Lag en under «API consumers» på kontoen din.",
                                 systemImage: "key", text: $wizard.draft.openSubtitlesApiKey, prompt: "API-nøkkel",
                                 secure: true, mono: true)
                }
            }
            SetupDisclosure(title: "Egen TMDB-nøkkel", description: "Valgfritt. Skjold virker uten.") {
                SetupTextRow(title: "TMDB API-nøkkel", help: "Gratis på themoviedb.org. Gir egne grenser for oppslag.",
                             systemImage: "key", text: $wizard.draft.tmdbApiKey, prompt: "API-nøkkel", secure: true, mono: true)
            }
        }
    }

    private var accessStep: some View {
        let draft = wizard.draft
        return SetupCard {
            SetupRow(title: "Hjemme", help: "Den lokale adressen. Brukes også til casting.", stacked: true) {
                SetupAddress(text: wizard.localAddress ?? (wizard.localAddressLoaded ? "Fant ikke adressen" : "Finner adressen …"))
            }
            FieldDivider()
            SetupRow(title: "Utenfra",
                     help: !draft.remoteUrl.isEmpty ? "Den offentlige adressen du valgte."
                         : draft.cloudPairedAt != nil ? "Koblet til Skjold Cloud."
                         : "Ikke satt opp ennå. Koble til Skjold Cloud for tilgang uten å åpne porter.",
                     stacked: !draft.remoteUrl.isEmpty) {
                if !draft.remoteUrl.isEmpty {
                    SetupAddress(text: draft.remoteUrl)
                } else if draft.cloudPairedAt != nil {
                    Label("Skjold Cloud", systemImage: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(SetupFoundLine.green)
                } else {
                    Button("Sett opp") { openWeb("/settings/server/fjerntilgang") }
                        .skjoldSecondaryButton()
                        .fixedSize()
                }
            }
            FieldDivider()
            SetupRow(title: "Logg inn på en TV eller ny enhet",
                     help: "Vis koden fra appen her, så slipper du å skrive passord på fjernkontrollen.", stacked: true) {
                Button {
                    showLinkDevice = true
                } label: {
                    Label("Koble til en enhet", systemImage: "qrcode.viewfinder")
                }
                .skjoldSecondaryButton()
            }
        }
    }

    private var featuresStep: some View {
        SetupCard {
            SetupToggleRow(title: "Hopp over intro og rulletekst",
                           help: "Skjold finner introer og rulletekster, så du kan hoppe over dem. Bruker prosessoren når nye episoder kommer.",
                           isOn: $wizard.skipMarkers)
            FieldDivider()
            SetupToggleRow(title: "Forhåndsbilder i tidslinjen", help: "Små bilder når du spoler. Lages om natten og når nye filer kommer.",
                           isOn: $wizard.trickplay)
            FieldDivider()
            SetupToggleRow(title: "Skann biblioteker automatisk", help: "Nye filer dukker opp av seg selv når de legges i mappene.",
                           isOn: $wizard.draft.libraryAutoScan)
            FieldDivider()
            SetupToggleRow(title: "Lag samlinger automatisk", help: "Filmserier samles, f.eks. alle filmene i en trilogi.",
                           isOn: $wizard.draft.autoCollections)
            FieldDivider()
            SetupToggleRow(title: "Temamusikk på detaljsider", help: "Spiller seriens kjenningsmelodi lavt når du åpner den.",
                           isOn: $wizard.draft.themeMusicEnabled)
            FieldDivider()
            SetupToggleRow(title: "Sikkerhetskopi av databasen", help: "Hver natt i vedlikeholdsvinduet. Filmene og seriene kopieres ikke.",
                           isOn: $wizard.draft.backupEnabled)
            FieldDivider()
            SetupToggleRow(title: "Tillat sletting av media", help: "Administratorer kan slette filer fra disken i appene og på web.",
                           isOn: $wizard.draft.allowMediaDeletion)
        }
    }

    private var doneStep: some View {
        let steps = SetupStep.allCases.filter { $0 != .ferdig }
        return SetupCard {
            ForEach(Array(steps.enumerated()), id: \.element) { offset, step in
                if offset > 0 { FieldDivider() }
                Button {
                    wizard.jump(to: step)
                } label: {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(Brand.gold)
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color(white: 0.07))
                        }
                        .frame(width: 22, height: 22)
                        Text(step.label)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        Spacer(minLength: 8)
                        Text(wizard.doneSummary(step, username: model.user?.username))
                            .font(.system(size: 14))
                            .foregroundStyle(OnboardingPalette.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .allowsHitTesting(step != .konto)
            }
        }
    }

    // MARK: Foten

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = wizard.saveError {
                OnboardingErrorRow(message: error)
            }
            if wizard.step == .ferdig {
                primary(title: "Gå til Skjold", isLoading: false) { model.finishSetupWizard() }
                textButton("Åpne innstillingene i nettleseren") { openWeb("/settings/server/generelt") }
            } else if regular {
                HStack(spacing: 18) {
                    primary(title: wizard.saving ? "Lagrer …" : "Fortsett", isLoading: wizard.saving) { saveAndNext() }
                        .frame(width: 220)
                    textButton("Hopp over") { wizard.skip() }
                    Spacer(minLength: 0)
                }
                hint
            } else {
                primary(title: wizard.saving ? "Lagrer …" : "Fortsett", isLoading: wizard.saving) { saveAndNext() }
                textButton("Hopp over") { wizard.skip() }
                    .frame(maxWidth: .infinity)
                hint
            }
        }
        .padding(.top, 8)
        .animation(.spring(duration: 0.35), value: wizard.saveError)
    }

    @ViewBuilder
    private var hint: some View {
        if let hint = wizard.step.hint(onWeb: true) {
            Text(hint)
                .font(.footnote)
                .foregroundStyle(OnboardingPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func primary(title: String, isLoading: Bool, action: @escaping () -> Void) -> some View {
        OnboardingPrimaryButton(title: title, isLoading: isLoading, action: action)
            .disabled(!wizard.isLoaded)
            .opacity(wizard.isLoaded ? 1 : 0.6)
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .skjoldPlainButton()
    }

    private func saveAndNext() {
        Task { await wizard.saveAndNext(model.api) }
    }

    private func openWeb(_ path: String) {
        if let url = model.api.url(path) { openURL(url) }
    }
}

// MARK: - Byggeklosser (iPhone og iPad)

/// Stor, tung tittel og én forklarende setning.
private struct SetupHead: View {
    let title: String
    let text: String
    var large = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: large ? 46 : 34, weight: .heavy))
                .tracking(large ? -1.4 : -0.9)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: large ? 17 : 15, weight: .medium))
                    .foregroundStyle(OnboardingPalette.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Kort med glass (Liquid Glass på 26, materiale ellers), samme flate som feltene i oppsettet.
private struct SetupCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        OnboardingFieldBox { content }
    }
}

/// Liten etikett over et felt i «Nytt bibliotek».
private struct SetupLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(OnboardingPalette.secondary)
            .padding(.top, 4)
    }
}

/// Rad med tittel og hjelpetekst, kontrollen til høyre eller under (`stacked`).
private struct SetupRow<Control: View>: View {
    let title: String
    var help: String? = nil
    var stacked = false
    @ViewBuilder var control: Control

    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 10) {
                    labels
                    control
                }
            } else {
                HStack(alignment: .center, spacing: 16) {
                    labels
                    Spacer(minLength: 8)
                    control
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
            if let help {
                Text(help)
                    .font(.system(size: 13.5))
                    .foregroundStyle(OnboardingPalette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct SetupToggleRow: View {
    let title: String
    var help: String? = nil
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        SetupRow(title: title, help: help) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(Brand.gold)
        }
        .opacity(isEnabled ? 1 : 0.5)
    }
}

private struct SetupPickerRow: View {
    let title: String
    var help: String? = nil
    @Binding var selection: String
    let options: [(value: String, label: String)]
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        SetupRow(title: title, help: help) {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(.white)
            .fixedSize()
        }
        .opacity(isEnabled ? 1 : 0.5)
    }
}

/// Tekstfelt med ikon foran (CLAUDE.md regel 3). Hemmelige felt har et øye.
private struct SetupField: View {
    let systemImage: String
    @Binding var text: String
    var prompt: String = ""
    var secure = false
    var mono = false
    /// Vanlig tekst med stor forbokstav (navn); ellers som adresser og nøkler.
    var plainText = false
    var keyboard: UIKeyboardType = .default
    @State private var reveal = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 16))
                .foregroundStyle(OnboardingPalette.tertiary)
                .frame(width: 22)
                .accessibilityHidden(true)
            Group {
                if secure && !reveal {
                    SecureField(prompt, text: $text, prompt: promptText)
                } else {
                    TextField(prompt, text: $text, prompt: promptText)
                        .keyboardType(keyboard)
                        .autocorrectionDisabled(!plainText)
                        .textInputAutocapitalization(plainText ? TextInputAutocapitalization.sentences : TextInputAutocapitalization.never)
                }
            }
            .font(mono ? .plexMono(15) : .system(size: 16))
            .foregroundStyle(.white)
            .textFieldStyle(.plain)
            if secure {
                Button {
                    reveal.toggle()
                } label: {
                    Image(systemName: reveal ? "eye.slash" : "eye")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(OnboardingPalette.secondary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .skjoldPlainButton()
                .accessibilityLabel(reveal ? "Skjul" : "Vis")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(OnboardingPalette.fieldStroke, lineWidth: 1))
    }

    private var promptText: Text {
        Text(prompt).foregroundStyle(OnboardingPalette.tertiary)
    }
}

/// Tittel, hjelpetekst og et felt under.
private struct SetupTextRow: View {
    let title: String
    var help: String? = nil
    let systemImage: String
    @Binding var text: String
    var prompt: String = ""
    var secure = false
    var mono = false
    var plainText = false
    var keyboard: UIKeyboardType = .default

    var body: some View {
        SetupRow(title: title, help: help, stacked: true) {
            SetupField(systemImage: systemImage, text: $text, prompt: prompt, secure: secure, mono: mono,
                       plainText: plainText, keyboard: keyboard)
        }
    }
}

/// Valgfrie innstillinger som kan foldes ut («Bak en omvendt proxy eller VPN?», «Egen TMDB-nøkkel»).
private struct SetupDisclosure<Content: View>: View {
    let title: String
    let description: String
    @ViewBuilder var content: Content
    @State private var open = false

    var body: some View {
        SetupCard {
            Button {
                withAnimation(.spring(duration: 0.3)) { open.toggle() }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(description)
                            .font(.system(size: 13.5))
                            .foregroundStyle(OnboardingPalette.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(OnboardingPalette.secondary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .skjoldPlainButton()
            .accessibilityAddTraits(open ? .isSelected : [])
            if open {
                FieldDivider()
                content
            }
        }
    }
}

/// «Fant: …» (grønn) eller en advarsel (gul) under en rad.
private struct SetupFoundLine: View {
    static let green = Color(red: 0x4A / 255, green: 0xDE / 255, blue: 0x80 / 255)
    let ok: Bool
    let text: String
    var inset = true

    var body: some View {
        Label(text, systemImage: ok ? "checkmark" : "exclamationmark.triangle")
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(ok ? Self.green : Brand.goldLight)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, inset ? 18 : 0)
            .padding(.bottom, inset ? 12 : 0)
    }
}

/// En adresse i mono, som kan kopieres.
private struct SetupAddress: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.plexMono(14))
            .foregroundStyle(.white)
            .textSelection(.enabled)
            .lineLimit(2)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

private struct SetupLibraryRow: View {
    let library: SetupWizardLibrary

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: library.isShows ? "tv" : "film")
                .font(.system(size: 18))
                .foregroundStyle(OnboardingPalette.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(library.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(library.paths.joined(separator: " · "))
                    .font(.plexMono(12))
                    .foregroundStyle(OnboardingPalette.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(library.isShows ? "Serier" : "Filmer")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Brand.goldLight)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(Brand.gold.opacity(0.14)))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }
}

// MARK: - Mappevelgeren (iPhone og iPad)

/// «Velg mappe»: bla i mappene på serveren (`GET /api/fs`) og velg én.
struct SetupFolderSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var browser: SetupFolderBrowserModel
    let onPick: (String) -> Void

    init(initial: String?, onPick: @escaping (String) -> Void) {
        _browser = State(initialValue: SetupFolderBrowserModel(initial: initial))
        self.onPick = onPick
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        TextField("Sti", text: $browser.manual)
                            .font(.plexMono(15))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .submitLabel(.go)
                            .onSubmit { browser.go() }
                        Button("Gå") { browser.go() }
                            .skjoldSecondaryButton()
                    }
                }
                if let error = browser.error {
                    Section {
                        Label(error, systemImage: "exclamationmark.circle")
                            .foregroundStyle(OnboardingPalette.errorRed)
                        Button("Prøv igjen") { Task { await browser.load(model.api) } }
                    }
                }
                if let listing = browser.listing {
                    Section {
                        if let parent = listing.parent {
                            Button {
                                browser.open(parent)
                            } label: {
                                Label("..", systemImage: "arrow.turn.left.up")
                                    .foregroundStyle(.primary)
                            }
                        }
                        if listing.dirs.isEmpty {
                            Text("Ingen undermapper").foregroundStyle(.secondary)
                        }
                        ForEach(listing.dirs, id: \.self) { dir in
                            Button {
                                browser.openChild(dir)
                            } label: {
                                Label(SetupFolderListing.name(dir), systemImage: "folder")
                                    .foregroundStyle(.primary)
                            }
                        }
                    } header: {
                        Text(listing.path).font(.plexMono(12)).textCase(nil)
                    }
                } else if browser.loading {
                    Section {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("Velg mappe")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Velg denne mappen") {
                        if let listing = browser.listing {
                            onPick(listing.path)
                            dismiss()
                        }
                    }
                    .disabled(browser.listing == nil)
                }
            }
            .task(id: browser.path) { await browser.load(model.api) }
        }
        .tint(Theme.accent)
        .presentationDetents([.medium, .large])
    }
}

#endif
