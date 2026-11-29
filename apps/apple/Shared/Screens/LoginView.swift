import SwiftUI

/// Sign in – or create the first admin account when the server reports `setupRequired`.
struct LoginView: View {
    @Environment(AppModel.self) private var model
    @State private var username = ""
    @State private var password = ""
    @State private var serverName = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case username, password, serverName }

    private var setupMode: Bool { model.serverInfo?.setupRequired == true }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    Image(systemName: setupMode ? "person.badge.plus" : "person.crop.circle")
                        .font(.system(size: 56, weight: .regular))
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text(setupMode ? "Sett opp Skjold" : "Logg inn")
                        .font(.largeTitle.weight(.bold))
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 12) {
                    if setupMode {
                        field {
                            TextField("Servernavn", text: $serverName, prompt: Text("Servernavn (valgfritt)"))
                                .focused($focus, equals: .serverName)
                        }
                    }
                    field {
                        TextField("Brukernavn", text: $username, prompt: Text("Brukernavn"))
                            .textContentType(.username)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .focused($focus, equals: .username)
                            .onSubmit { focus = .password }
                    }
                    field {
                        SecureField("Passord", text: $password, prompt: Text("Passord"))
                            #if os(macOS)
                            .textContentType(.password)
                            #else
                            .textContentType(setupMode ? .newPassword : .password)
                            #endif
                            .focused($focus, equals: .password)
                            .onSubmit(submit)
                    }
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button(action: submit) {
                    HStack {
                        if isWorking { ProgressView().smallControlSize() }
                        Text(setupMode ? "Opprett administrator" : "Logg inn")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .skjoldPrimaryButton()
                .largeControlSize()
                .disabled(username.isEmpty || password.isEmpty || isWorking)

                Button("Bytt server") { model.changeServer() }
                    #if !os(tvOS)
                    .buttonStyle(.borderless)
                    #endif
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 24)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(model.serverInfo?.name ?? "Skjold")
        .inlineNavigationTitle()
        .task {
            focus = setupMode ? .serverName : .username
        }
    }

    private var subtitle: String {
        if setupMode {
            return "Serveren er ny. Opprett den første brukeren – den blir administrator."
        }
        let name = model.serverInfo?.name ?? model.serverURL?.host() ?? "serveren"
        return "Logg inn på \(name)."
    }

    @ViewBuilder
    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(tvOS)
        content()
        #else
        content()
            .textFieldStyle(.plain)
            .padding(12)
            .skjoldGlass(cornerRadius: 12)
        #endif
    }

    private func submit() {
        guard !username.isEmpty, !password.isEmpty, !isWorking else { return }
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
                errorMessage = "Feil brukernavn eller passord."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
