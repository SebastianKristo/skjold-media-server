import SwiftUI

/// Setup step 2: sign in – or create the first admin account when the server reports `setupRequired`.
struct LoginView: View {
    @Environment(AppModel.self) private var model
    @State private var username = ""
    @State private var password = ""
    @State private var serverName = ""
    @State private var showPassword = false
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?
    /// nil = platform default (code on Apple TV when the server supports it, password elsewhere).
    @State private var chosenMode: Mode?
    @State private var webMethodInProgress: WebSignInMethod?
    @State private var alternativeError: String?

    private enum Field: Hashable { case username, password, serverName }
    private enum Mode: Hashable { case password, code }

    private var setupMode: Bool { model.serverInfo?.setupRequired == true }
    private var supportsCode: Bool { model.serverInfo?.supportsDeviceLogin == true }

    private var mode: Mode {
        if setupMode { return .password }
        if let chosenMode { return chosenMode == .code && !supportsCode ? .password : chosenMode }
        #if os(tvOS)
        // Typing a password with the Siri Remote is painful – code sign-in is the primary path on TV.
        return supportsCode ? .code : .password
        #else
        return .password
        #endif
    }

    var body: some View {
        OnboardingScaffold(warm: true) {
            topBar
        } bottom: {
            switch mode {
            case .code:
                DeviceCodeLoginPanel(onUsePassword: { withAnimation(.spring(duration: 0.35)) { chosenMode = .password } })
                    .transition(.opacity)
            case .password:
                passwordForm
                    .transition(.opacity)
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            if mode == .password { focus = setupMode ? .serverName : .username }
        }
    }

    // MARK: Password form (+ alternatives)

    private var passwordForm: some View {
            VStack(alignment: .leading, spacing: 12) {
                OnboardingTitle(title: setupMode ? "Opprett\nadministrator" : "Logg inn",
                                subtitle: setupMode
                                    ? "Serveren er ny. Den første kontoen blir administrator."
                                    : "Logg inn med en eksisterende konto.")
                    .padding(.bottom, 6)

                OnboardingFieldBox(isError: errorMessage != nil) {
                    if setupMode {
                        OnboardingFieldRow(systemImage: "server.rack") {
                            TextField("Servernavn", text: $serverName, prompt: prompt("Servernavn (valgfritt)"))
                                .focused($focus, equals: .serverName)
                                .submitLabel(.next)
                                .onSubmit { focus = .username }
                        }
                        FieldDivider()
                    }
                    OnboardingFieldRow(systemImage: "person") {
                        TextField("Brukernavn", text: $username, prompt: prompt("Brukernavn"))
                            .textContentType(.username)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .focused($focus, equals: .username)
                            .submitLabel(.next)
                            .onSubmit { focus = .password }
                    }
                    FieldDivider()
                    OnboardingFieldRow(systemImage: "lock") {
                        Group {
                            if showPassword {
                                TextField("Passord", text: $password, prompt: prompt("Passord"))
                                    .autocorrectionDisabled()
                                    #if os(iOS)
                                    .textInputAutocapitalization(.never)
                                    #endif
                            } else {
                                SecureField("Passord", text: $password, prompt: prompt("Passord"))
                            }
                        }
                        #if os(macOS)
                        .textContentType(.password)
                        #else
                        .textContentType(setupMode ? .newPassword : .password)
                        #endif
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                    } trailing: {
                        Button {
                            showPassword.toggle()
                            focus = .password
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(OnboardingPalette.secondary)
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showPassword ? "Skjul passord" : "Vis passord")
                    }
                }
                .onChange(of: username) { _, _ in clearError() }
                .onChange(of: password) { _, _ in clearError() }

                if let errorMessage {
                    OnboardingErrorRow(message: errorMessage)
                }

                OnboardingPrimaryButton(title: setupMode ? "Opprett konto" : "Logg inn", isLoading: isWorking, action: submit)
                    .padding(.top, 4)

                if !setupMode {
                    alternatives
                }

                Text(setupMode
                     ? "Du kan legge til flere brukere senere under Innstillinger."
                     : "Glemt passordet? Spør administratoren av serveren.")
                    .font(.footnote)
                    .foregroundStyle(OnboardingPalette.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
            }
            .animation(.spring(duration: 0.35), value: errorMessage)
            .animation(.spring(duration: 0.35), value: alternativeError)
    }

    /// «Logg inn med kode» everywhere; passkey / Skjold-ID through the browser on iPhone, iPad and Mac.
    @ViewBuilder
    private var alternatives: some View {
        let info = model.serverInfo
        let showCode = info?.supportsDeviceLogin == true
        #if os(iOS) || os(macOS)
        let showPasskey = info?.supportsPasskeys == true || info?.usesUniversalPasskey == true
        let showSkjold = info?.supportsSkjoldID == true
        #else
        let showPasskey = false
        let showSkjold = false
        #endif
        if showCode || showPasskey || showSkjold {
            VStack(alignment: .leading, spacing: 10) {
                OnboardingOrDivider()
                GlassGroup(spacing: 10) {
                    VStack(spacing: 10) {
                        if showCode {
                            OnboardingSecondaryButton(title: "Logg inn med kode", systemImage: "qrcode") {
                                alternativeError = nil
                                withAnimation(.spring(duration: 0.35)) { chosenMode = .code }
                            }
                        }
                        #if os(iOS) || os(macOS)
                        if showPasskey {
                            OnboardingSecondaryButton(title: "Logg inn med passkey", systemImage: "person.badge.key",
                                                      isLoading: webMethodInProgress == .passkey) {
                                browserSignIn(.passkey)
                            }
                        }
                        if showSkjold {
                            OnboardingSecondaryButton(title: "Logg inn med Skjold", systemImage: "shield.lefthalf.filled",
                                                      isLoading: webMethodInProgress == .skjold) {
                                browserSignIn(.skjold)
                            }
                        }
                        #endif
                    }
                }
                if let alternativeError {
                    OnboardingErrorRow(message: alternativeError)
                }
            }
            .padding(.top, 4)
        }
    }

    #if os(iOS) || os(macOS)
    private func browserSignIn(_ method: WebSignInMethod) {
        guard webMethodInProgress == nil, !isWorking else { return }
        alternativeError = nil
        webMethodInProgress = method
        Task {
            defer { webMethodInProgress = nil }
            do {
                try await model.signInInBrowser(method)
            } catch is CancellationError {
                // The user closed the browser sheet.
            } catch APIError.unauthorized {
                withAnimation { alternativeError = "Innloggingen ble ikke godtatt av serveren. Prøv igjen." }
            } catch {
                withAnimation { alternativeError = error.localizedDescription }
            }
        }
    }
    #endif

    // MARK: Top bar: back + server chip

    private var topBar: some View {
        HStack {
            OnboardingBackButton {
                #if os(tvOS)
                model.changeServer()
                #else
                if mode == .code {
                    withAnimation(.spring(duration: 0.35)) { chosenMode = .password }
                } else {
                    model.changeServer()
                }
                #endif
            }
            Spacer()
            serverChip
        }
        .padding(.top, 8)
    }

    private var serverChip: some View {
        Menu {
            Section(model.serverURL?.absoluteString ?? "") {
                Button { model.changeServer() } label: {
                    Label("Bytt server", systemImage: "arrow.left.arrow.right")
                }
            }
        } label: {
            HStack(spacing: 10) {
                SkjoldAppIcon(size: 26)
                Text(model.serverInfo?.name ?? model.serverURL?.host() ?? "Skjold")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(OnboardingPalette.secondary)
            }
            .padding(.leading, 7)
            .padding(.trailing, 14)
            .padding(.vertical, 7)
            .skjoldGlass(in: Capsule(), tint: Color(red: 0.55, green: 0.22, blue: 0.10).opacity(0.30), interactive: true)
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        #if !os(tvOS)
        .menuIndicator(.hidden)
        #endif
        .accessibilityLabel("Server: \(model.serverInfo?.name ?? "Skjold")")
    }

    // MARK: Helpers

    private func prompt(_ text: String) -> Text {
        Text(text).foregroundStyle(OnboardingPalette.tertiary)
    }

    private func clearError() {
        if errorMessage != nil { withAnimation { errorMessage = nil } }
    }

    private func submit() {
        guard !isWorking else { return }
        guard !username.isEmpty, !password.isEmpty else {
            withAnimation { errorMessage = username.isEmpty ? "Skriv inn brukernavnet ditt." : "Skriv inn passordet ditt." }
            focus = username.isEmpty ? .username : .password
            return
        }
        if setupMode, password.count < 4 {
            withAnimation { errorMessage = "Passordet må ha minst 4 tegn." }
            return
        }
        errorMessage = nil
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                if setupMode {
                    let name = serverName.trimmingCharacters(in: .whitespaces)
                    try await model.setupServer(username: username, password: password, serverName: name.isEmpty ? nil : name)
                } else {
                    try await model.login(username: username, password: password)
                }
            } catch APIError.unauthorized {
                withAnimation { errorMessage = "Feil brukernavn eller passord." }
            } catch {
                withAnimation { errorMessage = error.localizedDescription }
            }
        }
    }
}
