import SwiftUI

/// Setup step 1: enter the server address (or pick one found with Bonjour).
struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var proto: AppModel.ConnectProtocol = .auto
    @State private var portText = ""
    @State private var showAdvanced = false
    @State private var isConnecting = false
    @State private var errorMessage: String?
    @State private var browser = ServerBrowser()
    @FocusState private var focus: Field?

    private enum Field: Hashable { case address, port }

    var body: some View {
        OnboardingScaffold {
            BrandWordmark(height: 30)
                .padding(.top, 8)
        } bottom: {
            VStack(alignment: .leading, spacing: 12) {
                OnboardingTitle(title: "Koble til\nserveren din",
                                subtitle: "Skriv inn adressen du bruker for Skjold.")
                    .padding(.bottom, 6)

                if !browser.servers.isEmpty { discovered }

                OnboardingFieldBox(isError: errorMessage != nil) {
                    OnboardingFieldRow(systemImage: "globe") {
                        TextField("Serveradresse", text: $address, prompt: Text("media.eksempel.no").foregroundStyle(OnboardingPalette.tertiary))
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            #endif
                            .submitLabel(.continue)
                            .focused($focus, equals: .address)
                            .onSubmit(connect)
                            .onChange(of: address) { _, _ in if errorMessage != nil { withAnimation { errorMessage = nil } } }
                    }
                }

                if let errorMessage {
                    OnboardingErrorRow(message: errorMessage)
                }

                advancedToggle

                if showAdvanced {
                    advancedOptions
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                OnboardingPrimaryButton(title: "Fortsett", isLoading: isConnecting, action: connect)
                    .padding(.top, 4)

                // «Prøv uten server»: hele appen med åpne filmer fra Blender Foundation, uten egen server (Shared/Demo).
                OnboardingSecondaryButton(title: "Prøv uten server", systemImage: "play.rectangle.on.rectangle") {
                    focus = nil
                    model.startDemo()
                }
                .disabled(isConnecting)
                .accessibilityHint("Åpner appen med eksempelinnhold. Ingenting lagres.")

                Text("Ingen server ennå? Se hvordan appen virker med åpne filmer fra Blender Foundation.")
                    .font(.footnote)
                    .foregroundStyle(OnboardingPalette.tertiary)
                    .padding(.horizontal, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .animation(.spring(duration: 0.35), value: errorMessage)
            .animation(.spring(duration: 0.35), value: showAdvanced)
        }
        .onAppear {
            if address.isEmpty, let current = model.serverURL {
                address = current.host() ?? current.absoluteString
                if let port = current.port { portText = String(port) }
            }
            browser.start()
        }
        .onDisappear { browser.stop() }
    }

    // MARK: Advanced options

    private var advancedToggle: some View {
        Button {
            showAdvanced.toggle()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "gearshape")
                Text("Avanserte valg")
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .rotationEffect(.degrees(showAdvanced ? 180 : 0))
            }
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(OnboardingPalette.secondary)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .skjoldPlainButton()
        .accessibilityValue(showAdvanced ? "Vist" : "Skjult")
    }

    private var advancedOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                HStack {
                    Text("Protokoll")
                    Spacer(minLength: 12)
                    CapsuleSegmented(options: AppModel.ConnectProtocol.allCases.map { ($0, $0.label) }, selection: $proto)
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 48)

                FieldDivider()

                HStack {
                    Text("Port")
                    Spacer(minLength: 12)
                    TextField("Port", text: $portText, prompt: Text("Auto").foregroundStyle(OnboardingPalette.tertiary))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                        #if !os(tvOS)
                        .textFieldStyle(.plain)
                        #endif
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .focused($focus, equals: .port)
                        .onChange(of: portText) { _, value in
                            let digits = String(value.filter(\.isNumber).prefix(5))
                            if digits != value { portText = digits }
                        }
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
            }
            .font(.system(size: 17))
            .foregroundStyle(.white)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(OnboardingPalette.fieldStroke, lineWidth: 1))

            Text(helpText)
                .font(.footnote)
                .foregroundStyle(OnboardingPalette.tertiary)
                .padding(.horizontal, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var helpText: String {
        switch proto {
        case .auto: "Auto prøver HTTPS først, så HTTP, og deretter Skjolds port 7979."
        case .https: "Bruk HTTPS for adressen fra Cloudflare Tunnel eller en annen omvendt proxy."
        case .http: "HTTP passer for hjemmenettet. Uten port prøves både standardporten og 7979."
        }
    }

    // MARK: Discovered servers (Bonjour)

    private var discovered: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(browser.servers) { server in
                    Button {
                        if let url = server.url { connect(to: url) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .foregroundStyle(Theme.accent)
                            Text(server.name).lineLimit(1)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .skjoldGlass(.clear, in: Capsule(), interactive: true)
                    }
                    .skjoldPlainButton()
                    .disabled(server.url == nil || isConnecting)
                    .accessibilityHint("Koble til serveren funnet på nettverket")
                }
            }
        }
        .scrollClipDisabled()
    }

    // MARK: Actions

    private func connect() {
        guard !isConnecting else { return }
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            withAnimation { errorMessage = "Skriv inn en serveradresse." }
            focus = .address
            return
        }
        errorMessage = nil
        isConnecting = true
        focus = nil
        let port = Int(portText)
        Task {
            defer { isConnecting = false }
            do {
                try await model.connect(host: trimmed, protocol: proto, port: port)
            } catch {
                withAnimation { errorMessage = error.localizedDescription }
            }
        }
    }

    private func connect(to url: URL) {
        guard !isConnecting else { return }
        errorMessage = nil
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                try await model.connect(to: url.absoluteString)
            } catch {
                withAnimation { errorMessage = error.localizedDescription }
            }
        }
    }
}
