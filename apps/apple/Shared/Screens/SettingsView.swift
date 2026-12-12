import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @AppStorage("appearance") private var appearance = "dark"
    #if os(iOS)
    @AppStorage("downloadsAllowCellular") private var downloadsAllowCellular = false
    #endif
    @State private var confirmLogout = false
    @State private var confirmDeleteDownloads = false
    @State private var showPasswordSheet = false
    @State private var showLinkDevice = false
    @State private var imageCacheSize: Int64 = 0
    @State private var appIcon: AppIconChoice = .vifte
    @State private var appIconError: String?

    var body: some View {
        Form {
            if model.isDemo {
                demoSection
            }
            playbackSection
            subtitleSection
            if !model.isDemo {
                #if !os(tvOS)
                downloadsSection
                #endif
                accountSection
                #if os(iOS) || os(macOS)
                if model.serverInfo?.usesUniversalPasskey == true {
                    passkeySection
                }
                #endif
                serverSection
            }
            #if !os(tvOS)
            if AppIconSwitcher.isSupported {
                appIconSection
            }
            #endif
            appSection
        }
        .formStyle(.grouped)
        .navigationTitle("Innstillinger")
        .task {
            imageCacheSize = ImagePipeline.shared.diskUsage
            appIcon = AppIconSwitcher.current
        }
        .sheet(isPresented: $showPasswordSheet) {
            NavigationStack { ChangePasswordView() }
                .tint(Theme.accent)
        }
        .sheet(isPresented: $showLinkDevice) {
            LinkDeviceSheet()
        }
        .confirmationDialog("Logge ut av \(model.serverInfo?.name ?? "serveren")?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Logg ut", role: .destructive) { Task { await model.logout() } }
            Button("Avbryt", role: .cancel) {}
        }
        #if !os(tvOS)
        .confirmationDialog("Slette alle nedlastinger?", isPresented: $confirmDeleteDownloads, titleVisibility: .visible) {
            Button("Slett alle", role: .destructive) { model.downloads.deleteAll() }
            Button("Avbryt", role: .cancel) {}
        }
        #endif
    }

    // MARK: Bindings

    private func preference<T>(_ keyPath: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(
            get: { model.preferences[keyPath: keyPath] },
            set: { value in model.updatePreferences { $0[keyPath: keyPath] = value } }
        )
    }

    // MARK: Sections

    private var playbackSection: some View {
        Section {
            #if os(iOS)
            qualityPicker("Kvalitet på Wi‑Fi", keyPath: \.qualityWifi)
            qualityPicker("Kvalitet på mobildata", keyPath: \.qualityCellular)
            #else
            qualityPicker("Kvalitet hjemme", keyPath: \.qualityWifi)
            qualityPicker("Kvalitet via internett", keyPath: \.qualityCellular)
            #endif
            Picker("Lydspråk", selection: preference(\.audioLanguage)) {
                Text("Standard for filen").tag(String?.none)
                ForEach(Lang.common) { language in
                    Text(language.name).tag(Optional(language.code))
                }
            }
            skipPicker("Intro og sammendrag", keyPath: \.skipIntro, also: \.skipRecap)
            skipPicker("Rulletekst", keyPath: \.skipCredits)
            Toggle("Hopp automatisk over reklame", isOn: preference(\.autoSkipCommercials))
            Toggle("Spill av neste episode automatisk", isOn: preference(\.autoPlayNext))
        } header: {
            Text("Avspilling")
        } footer: {
            Text("Kvaliteten for mobildata brukes også når du er koblet til serveren via internett.")
        }
    }

    private var subtitleSection: some View {
        Section("Undertekster") {
            Picker("Vis undertekster", selection: preference(\.subtitleMode)) {
                ForEach(SubtitleMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            Picker("Foretrukket språk", selection: preference(\.subtitleLanguage)) {
                Text("Ingen").tag(String?.none)
                ForEach(Lang.common) { language in
                    Text(language.name).tag(Optional(language.code))
                }
            }
        }
    }

    /// «Hopp automatisk» / «Vis knapp» / «Av» – samme valg som web og Android (docs/API.md › Playback preferences).
    private func skipPicker(_ title: String, keyPath: WritableKeyPath<Preferences, String>,
                            also: WritableKeyPath<Preferences, String>? = nil) -> some View {
        Picker(title, selection: Binding(
            get: { model.preferences[keyPath: keyPath] },
            set: { value in
                model.updatePreferences {
                    $0[keyPath: keyPath] = value
                    if let also { $0[keyPath: also] = value }
                }
            }
        )) {
            Text("Hopp automatisk").tag("auto")
            Text("Vis knapp").tag("ask")
            Text("Av").tag("off")
        }
    }

    private func qualityPicker(_ title: String, keyPath: WritableKeyPath<Preferences, String>) -> some View {
        Picker(title, selection: preference(keyPath)) {
            ForEach(model.qualities) { quality in
                Text(quality.label).tag(quality.id)
            }
        }
    }

    #if !os(tvOS)
    private var downloadsSection: some View {
        Section("Nedlastinger") {
            #if os(iOS)
            Toggle("Last ned over mobildata", isOn: $downloadsAllowCellular)
            #endif
            Toggle("Slett etter sett", isOn: preference(\.downloadsDeleteWatched))
            LabeledContent("Lagringsplass brukt", value: Format.bytes(model.downloads.totalBytesOnDisk))
            if let free = DownloadManager.availableCapacity {
                LabeledContent("Ledig på enheten", value: Format.bytes(free))
            }
            Button("Slett alle nedlastinger", role: .destructive) { confirmDeleteDownloads = true }
                .disabled(model.downloads.entries.isEmpty)
        }
    }
    #endif

    private var accountSection: some View {
        Section {
            LabeledContent("Bruker", value: model.user?.displayName ?? "–")
            if model.isAdmin {
                LabeledContent("Rolle", value: "Administrator")
            } else if model.user?.isKid == true {
                LabeledContent("Rolle", value: "Barneprofil")
            }
            if model.profilesEnabled {
                Button {
                    model.showProfilePicker = true
                } label: {
                    Label("Bytt profil …", systemImage: "person.2.circle")
                }
            }
            #if !os(tvOS)
            Button("Endre passord …") { showPasswordSheet = true }
            #endif
            Button {
                showLinkDevice = true
            } label: {
                Label("Koble til en enhet …", systemImage: "qrcode.viewfinder")
            }
            NavigationLink {
                DevicesView()
            } label: {
                Text("Påloggede enheter")
            }
            Button("Logg ut", role: .destructive) { confirmLogout = true }
        } header: {
            Text("Konto")
        } footer: {
            Text("«Koble til en enhet» logger inn en TV, telefon eller nettleser som viser en kode – uten å skrive passord der.")
        }
    }

    #if os(iOS) || os(macOS)
    /// Innlogging og sikkerhet → Passkeys når serveren er koblet til Skjold Cloud: den universelle Skjold-passkeyen
    /// øverst, de lokale (bare denne serveren) under, som valgfrie.
    private var passkeySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("Skjold-passkey (universell)").font(.body.weight(.semibold))
                } icon: {
                    Image(systemName: "person.badge.key.fill").foregroundStyle(Theme.accent)
                }
                Text("Én passkey for alle Skjold-tjenestene. «Logg inn med passkey» bruker den: ett trykk på Face ID eller Touch ID.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            if let url = model.serverInfo?.passkeyAccountURL {
                Button {
                    openURL(url)
                } label: {
                    Label("Administrer i Skjold Cloud", systemImage: "arrow.up.right.square")
                }
            }
            if model.serverInfo?.supportsPasskeys == true, let url = model.api.url("/settings/innlogging") {
                Button {
                    openURL(url)
                } label: {
                    LabeledContent {
                        Text("Valgfritt")
                    } label: {
                        Label("Bare for denne serveren", systemImage: "key")
                    }
                }
            }
        } header: {
            Text("Passkeys")
        } footer: {
            Text("Lokale passkeys virker bare på denne serveren og legges til i nettleseren. Du trenger dem ikke når du har Skjold-passkeyen.")
        }
    }
    #endif

    /// «Prøv uten server»: hva demoen er, og veien tilbake til oppsettet.
    private var demoSection: some View {
        Section {
            HStack(spacing: 12) {
                DemoPill(size: demoPillSize)
                Text("Du ser Skjold Media med eksempelinnhold.")
                    .foregroundStyle(.secondary)
            }
            Button(role: .destructive) {
                model.exitDemo()
            } label: {
                Label("Avslutt demo", systemImage: "rectangle.portrait.and.arrow.right")
            }
        } header: {
            Text("Demo")
        } footer: {
            Text("Filmene er Blender Foundations åpne filmer (CC BY). Fremdrift, favoritter og innstillinger huskes bare mens appen er åpen. Nedlasting, «Se sammen», Chromecast og administrasjon krever din egen Skjold-server.")
        }
    }

    private var demoPillSize: CGFloat {
        #if os(tvOS)
        22
        #else
        11
        #endif
    }

    private var serverSection: some View {
        Section {
            LabeledContent("Navn", value: model.serverInfo?.name ?? "–")
            LabeledContent("Adresse", value: model.serverURL?.absoluteString ?? "–")
            if let version = model.serverInfo?.version, !version.isEmpty {
                LabeledContent("Versjon", value: version)
            }
            // Lokal forbindelse (Networking/ServerRoutes.swift): hvilken adresse appen bruker nå, som et glassmerke.
            LabeledContent("Tilkobling") {
                ConnectionRouteBadge(routes: model.routes)
            }
            if let note = model.routes.localNote {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !model.routes.isLocal {
                Button(model.routes.isSearching ? "Leter på hjemmenettet …" : "Sjekk tilkoblingen") { model.recheckConnection() }
                    .disabled(model.routes.isSearching || model.routes.isChecking)
            }
            Toggle("Foretrekk lokal forbindelse", isOn: Binding(
                get: { model.routes.preferLocal },
                set: { model.routes.preferLocal = $0 }
            ))
            #if !os(tvOS)
            if model.isAdmin {
                // Oppsettveiviseren (Screens/ServerSetupWizard.swift, Mac/MacSetupWizard.swift), som på web
                LabeledContent {
                    Button("Kjør veiviseren") { model.runSetupWizard() }
                        .skjoldSecondaryButton()
                } label: {
                    Text("Oppsettveiviseren")
                    Text("Gå gjennom førstegangsoppsettet på nytt: server, avspilling, biblioteker, undertekster og funksjoner.")
                }
            }
            if model.isAdmin, let url = model.serverURL {
                Button("Åpne administrasjon i nettleseren") { openURL(url) }
            }
            #endif
            Button("Bytt server") { model.changeServer() }
        } header: {
            Text("Server")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Hjemme bruker appen serverens lokale adresse, så den virker selv om internett er nede.")
                if model.isAdmin {
                    Text("Biblioteker, brukere, metadata-nøkler og fjerntilgang administreres i nettleseren.")
                }
            }
        }
    }

    #if !os(tvOS)
    /// «Appikon»: tre valg med forhåndsvisning. Glass-kort fra Theme.swift; det valgte er tonet i aksentfargen.
    private var appIconSection: some View {
        Section {
            GlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(AppIconChoice.allCases) { choice in
                        appIconButton(choice)
                    }
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text("Appikon")
        } footer: {
            if let appIconError {
                Text(appIconError).foregroundStyle(.red)
            } else {
                #if os(macOS)
                Text("Ikonet i Dock byttes mens appen kjører. Finder og Launchpad viser standardikonet.")
                #else
                Text("Velg hvilket ikon Skjold Media har på Hjem-skjermen.")
                #endif
            }
        }
    }

    private func appIconButton(_ choice: AppIconChoice) -> some View {
        let selected = appIcon == choice
        return Button {
            selectAppIcon(choice)
        } label: {
            VStack(spacing: 8) {
                AppIconPreview(choice: choice, size: 58)
                Text(choice.title)
                    .font(.sora(12, selected ? .semibold : .regular, relativeTo: .caption))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 4)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .skjoldGlass(selected ? .regular : .clear, cornerRadius: 18, tint: selected ? Theme.accent.opacity(0.28) : nil, interactive: true)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 1.5)
                }
            }
        }
        .skjoldPlainButton()
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func selectAppIcon(_ choice: AppIconChoice) {
        guard choice != appIcon else { return }
        let previous = appIcon
        appIcon = choice
        appIconError = nil
        Task {
            do {
                try await AppIconSwitcher.set(choice)
            } catch {
                appIcon = previous
                appIconError = "Kunne ikke bytte appikon: \(error.localizedDescription)"
            }
        }
    }
    #endif

    private var appSection: some View {
        Section("Appen") {
            #if !os(tvOS)
            Picker("Utseende", selection: $appearance) {
                Text("Mørkt").tag("dark")
                Text("Lyst").tag("light")
                Text("Følg systemet").tag("system")
            }
            #endif
            LabeledContent("Bildebuffer", value: Format.bytes(imageCacheSize))
            Button("Tøm bildebuffer") {
                ImagePipeline.shared.removeAll()
                imageCacheSize = 0
            }
            LabeledContent("Versjon", value: Self.appVersion)
        }
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}

// MARK: - Change password

struct ChangePasswordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var repeated = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                SecureField("Nåværende passord", text: $current)
                    .textContentType(.password)
                SecureField("Nytt passord", text: $new)
                SecureField("Gjenta nytt passord", text: $repeated)
            } footer: {
                if !repeated.isEmpty && new != repeated {
                    Text("Passordene er ikke like.").foregroundStyle(.red)
                }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Endre passord")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Avbryt") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Lagre") { Task { await save() } }
                    .disabled(current.isEmpty || new.count < 4 || new != repeated || isSaving)
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await model.api.changePassword(current: current, new: new)
            dismiss()
        } catch APIError.unauthorized {
            errorMessage = "Nåværende passord er feil."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Devices

struct DevicesView: View {
    @Environment(AppModel.self) private var model
    @State private var devices: [DeviceSession] = []
    @State private var errorMessage: String?
    @State private var loaded = false

    var body: some View {
        List {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }
            ForEach(devices) { device in
                HStack(spacing: 12) {
                    Image(systemName: device.symbol)
                        .font(.title3)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name).font(.headline)
                        if let seen = Format.date(device.lastSeenAt) {
                            Text("Sist aktiv \(seen)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if device.current {
                        Text("Denne enheten")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
        }
        .overlay {
            if loaded && devices.isEmpty && errorMessage == nil {
                ContentUnavailableView("Ingen enheter", systemImage: "laptopcomputer.and.iphone")
            } else if !loaded {
                ProgressView()
            }
        }
        .navigationTitle("Påloggede enheter")
        .task {
            do {
                devices = try await model.api.devices()
            } catch {
                errorMessage = error.localizedDescription
            }
            loaded = true
        }
    }
}
