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

    private enum Field: Hashable { case username, password, serverName }

    private var setupMode: Bool { model.serverInfo?.setupRequired == true }

    var body: some View {
        OnboardingScaffold(warm: true) {
            topBar
        } bottom: {
            VStack(alignment: .leading, spacing: 18) {
                OnboardingTitle(title: setupMode ? "Opprett\nadministrator" : "Logg inn",
                                subtitle: setupMode
                                    ? "Serveren er ny. Den første kontoen blir administrator."
                                    : "Logg inn med en eksisterende konto.")
                    .padding(.bottom, 10)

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
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(OnboardingPalette.secondary)
                                .frame(width: 44, height: 44)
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
                    .padding(.top, 6)

                Text(setupMode
                     ? "Du kan legge til flere brukere senere under Innstillinger."
                     : "Glemt passordet? Spør administratoren av serveren.")
                    .font(.callout)
                    .foregroundStyle(OnboardingPalette.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
            }
            .animation(.spring(duration: 0.35), value: errorMessage)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            focus = setupMode ? .serverName : .username
        }
    }

    // MARK: Top bar: back + server chip

    private var topBar: some View {
        HStack {
            OnboardingBackButton { model.changeServer() }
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
                SkjoldAppIcon(size: 30)
                Text(model.serverInfo?.name ?? model.serverURL?.host() ?? "Skjold")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(OnboardingPalette.secondary)
            }
            .padding(.leading, 8)
            .padding(.trailing, 16)
            .padding(.vertical, 8)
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
