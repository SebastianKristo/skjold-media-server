#if os(tvOS)
import SwiftUI

// Oppsett og innlogging laget for Apple TV (1920 × 1080). Samme mal som på de andre klientene (svart bakgrunn med
// pustende glød øverst, logoen øverst til venstre, stor tung tittel), men i to kolonner og styrt med fjernkontrollen:
//   • Innlogging: til venstre tittel, tre korte steg og sekundærknapper; til høyre et stort hvitt kort med QR-kode og
//     kode. Mobilen skanner koden → serverens /link-side → «Godkjenn» → TV-en logger inn av seg selv
//     (`DeviceCodeLoginSession` spør /api/auth/device/poll).
//   • Passord: egen skjerm med store felt (også «Opprett administrator» på en ny server).
//   • Server: servere funnet på nettverket (Bonjour), sist brukte server og adressefelt med «Avanserte valg».

enum TVOnboarding {
    static let titleSize: CGFloat = 76
    static let leadSize: CGFloat = 34
    static let bodySize: CGFloat = 31
    static let smallSize: CGFloat = 29
    static let columnSpacing: CGFloat = 110
    static let errorRed = OnboardingPalette.errorRed
    static let warmTint = Color(red: 0.55, green: 0.22, blue: 0.10).opacity(0.30)
}

// MARK: - Scaffold

/// Full-screen frame: breathing glow, the logo top-left, an optional view top-right, the content centred below.
struct TVOnboardingScaffold<Trailing: View, Content: View>: View {
    var warm = false
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            OnboardingBackground(warm: warm)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    BrandWordmark(height: 46)
                    Spacer()
                    trailing
                }
                .frame(height: 96)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 10)
        }
        .environment(\.colorScheme, .dark)
    }
}

extension TVOnboardingScaffold where Trailing == EmptyView {
    init(warm: Bool = false, @ViewBuilder content: () -> Content) {
        self.warm = warm
        self.trailing = EmptyView()
        self.content = content()
    }
}

/// Big heavy title + lead text for the left column.
struct TVOnboardingHeading: View {
    let title: String
    let lead: String

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title)
                .font(.system(size: TVOnboarding.titleSize, weight: .heavy))
                .tracking(-2)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(lead)
                .font(.system(size: TVOnboarding.leadSize, weight: .medium))
                .foregroundStyle(OnboardingPalette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The server this TV talks to (top-right on the sign-in screens). Not focusable – «Bytt server» is a button.
struct TVServerChip: View {
    @Environment(AppModel.self) private var model

    private var name: String { model.serverInfo?.name ?? model.serverURL?.host() ?? "Skjold" }

    var body: some View {
        HStack(spacing: 16) {
            SkjoldAppIcon(size: 48)
            Text(name)
                .font(.system(size: TVOnboarding.smallSize, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.leading, 10)
        .padding(.trailing, 28)
        .padding(.vertical, 10)
        .skjoldGlass(in: Capsule(), tint: TVOnboarding.warmTint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Server: \(name)")
    }
}

/// Red error line with a circled exclamation mark (TV size).
struct TVOnboardingErrorRow: View {
    let message: String

    var body: some View {
        Label {
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.circle")
        }
        .font(.system(size: TVOnboarding.smallSize, weight: .medium))
        .foregroundStyle(TVOnboarding.errorRed)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// Group of large input rows: glass box, red outline + red tint when `isError`.
struct TVOnboardingFieldBox<Content: View>: View {
    var isError = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) { content }
            .padding(24)
            .background {
                RoundedRectangle(cornerRadius: 40, style: .continuous)
                    .fill(isError ? TVOnboarding.errorRed.opacity(0.08) : OnboardingPalette.fieldFill)
            }
            .skjoldGlass(.clear, cornerRadius: 40)
            .overlay {
                RoundedRectangle(cornerRadius: 40, style: .continuous)
                    .stroke(isError ? TVOnboarding.errorRed.opacity(0.75) : OnboardingPalette.fieldStroke, lineWidth: 2)
            }
            .animation(.easeInOut(duration: 0.2), value: isError)
    }
}

/// One input row: the icon in front, then the (system tvOS) text field in large type.
struct TVOnboardingFieldRow<Field: View>: View {
    let systemImage: String
    @ViewBuilder var field: Field

    var body: some View {
        HStack(spacing: 24) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(OnboardingPalette.secondary)
                .frame(width: 48)
                .accessibilityHidden(true)
            field
                .font(.system(size: 34, weight: .regular))
        }
    }
}

// MARK: - Button styles

/// Capsule buttons for the TV setup screens. `.primary` is the white call-to-action; `.secondary` is Liquid Glass
/// that turns white when focused. Both lift and get a soft shadow in focus.
struct TVOnboardingButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    var kind: Kind = .secondary
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, kind: kind, fullWidth: fullWidth)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let fullWidth: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        private var filled: Bool { kind == .primary || isFocused }

        var body: some View {
            configuration.label
                .font(.system(size: TVOnboarding.bodySize, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(filled ? Color.black : Color.white)
                .padding(.horizontal, 44)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: 86)
                .background {
                    if filled {
                        Capsule().fill(Color.white.opacity(isFocused ? 1 : 0.88))
                    }
                }
                .skjoldGlass(.clear, in: Capsule(), tint: Color.white.opacity(0.10), interactive: true)
                .overlay { Capsule().stroke(OnboardingPalette.fieldStroke, lineWidth: filled ? 0 : 1.5) }
                .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? 1.06 : 1))
                .shadow(color: .white.opacity(isFocused && kind == .primary ? 0.22 : 0), radius: 24)
                .shadow(color: .black.opacity(isFocused ? 0.45 : 0), radius: 20, y: 12)
                .opacity(isEnabled ? 1 : 0.5)
                .animation(.spring(duration: 0.25), value: isFocused)
                .animation(.spring(duration: 0.2), value: configuration.isPressed)
                .contentShape(Capsule())
        }
    }
}

/// Large rounded tile (servers found on the network): glass, white with black text in focus.
struct TVOnboardingTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
                .background {
                    if isFocused {
                        RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color.white)
                    }
                }
                .skjoldGlass(.clear, cornerRadius: 30, tint: Color.white.opacity(0.08), interactive: true)
                .overlay {
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .stroke(OnboardingPalette.fieldStroke, lineWidth: isFocused ? 0 : 1.5)
                }
                .scaleEffect(configuration.isPressed ? 0.98 : (isFocused ? 1.04 : 1))
                .shadow(color: .black.opacity(isFocused ? 0.45 : 0), radius: 20, y: 12)
                .opacity(isEnabled ? 1 : 0.5)
                .animation(.spring(duration: 0.25), value: isFocused)
                .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        }
    }
}

/// Three softly pulsing dots – a quiet «waiting» indicator. Static when Reduce Motion is on.
struct TVWaitingDots: View {
    var color: Color = .white
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = reduceMotion ? 0.5 : (sin(t * 3.2 - Double(index) * 0.75) + 1) / 2
                    Circle()
                        .fill(color)
                        .frame(width: 14, height: 14)
                        .opacity(0.25 + 0.75 * phase)
                        .scaleEffect(0.8 + 0.2 * phase)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Sign in (phase .needsLogin)

/// Entry point on Apple TV: QR code first; password (and «Opprett administrator») as a separate screen.
struct TVLoginView: View {
    @Environment(AppModel.self) private var model
    @State private var usePassword = false

    private var setupMode: Bool { model.serverInfo?.setupRequired == true }
    /// While the server info is still loading we try the code – the session reports if the server can't do it.
    private var codeAvailable: Bool { model.serverInfo?.supportsDeviceLogin != false }

    var body: some View {
        ZStack {
            if setupMode || !codeAvailable {
                TVPasswordView(setupMode: setupMode, onUseCode: nil)
                    .transition(.opacity)
            } else if usePassword {
                TVPasswordView(setupMode: false, onUseCode: { usePassword = false })
                    .transition(.opacity)
            } else {
                TVCodeLoginView(onUsePassword: { usePassword = true })
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: usePassword)
        .animation(.easeInOut(duration: 0.3), value: setupMode)
    }
}

/// «Skann med mobilen for å logge inn»: two columns – steps and buttons left, the white QR card right.
struct TVCodeLoginView: View {
    @Environment(AppModel.self) private var model
    let onUsePassword: () -> Void

    @State private var session = DeviceCodeLoginSession()
    @State private var attempt = 0
    @State private var renewals = 0
    @FocusState private var focus: Target?

    private enum Target: Hashable { case newCode, password, server }

    /// Codes live ten minutes; an expired code is replaced automatically this many times before we ask.
    private static let maxAutoRenewals = 6

    var body: some View {
        TVOnboardingScaffold(warm: true) {
            TVServerChip()
        } content: {
            HStack(alignment: .center, spacing: TVOnboarding.columnSpacing) {
                leftColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .skjoldFocusSection()
                qrCard
            }
        }
        .animation(.spring(duration: 0.35), value: session.stage)
        .task(id: attempt) {
            await session.run(model: model)
            guard !Task.isCancelled else { return }
            if session.stage == .expired, renewals < Self.maxAutoRenewals {
                renewals += 1
                attempt += 1
            }
        }
        .onChange(of: session.needsNewCode) { _, needsNewCode in
            if needsNewCode { focus = .newCode }
        }
    }

    // MARK: Left column

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            TVOnboardingHeading(title: "Logg inn på\nSkjold Media", lead: "Skann med mobilen for å logge inn.")

            VStack(alignment: .leading, spacing: 26) {
                step(1, "Åpne kameraet på mobilen")
                step(2, "Skann koden")
                step(3, "Godkjenn på mobilen")
            }
            .padding(.top, 50)

            Text("Uten kamera? Gå til \(linkAddress) på mobilen eller PC-en og skriv inn koden.")
                .font(.system(size: TVOnboarding.smallSize, weight: .regular))
                .foregroundStyle(OnboardingPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 40)

            HStack(spacing: 28) {
                if session.needsNewCode {
                    Button {
                        renewals = 0
                        attempt += 1
                    } label: {
                        Label("Lag ny kode", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(TVOnboardingButtonStyle(kind: .primary))
                    .focused($focus, equals: .newCode)
                }
                Button(action: onUsePassword) {
                    Label("Logg inn med passord", systemImage: "key.fill")
                }
                .buttonStyle(TVOnboardingButtonStyle())
                .focused($focus, equals: .password)
                Button {
                    model.changeServer()
                } label: {
                    Label("Bytt server", systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(TVOnboardingButtonStyle())
                .focused($focus, equals: .server)
            }
            .padding(.top, 50)
        }
    }

    private var linkAddress: String {
        session.linkAddress ?? ((model.serverURL?.host() ?? "serveradressen") + "/link")
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 24) {
            Text("\(number)")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 58, height: 58)
                .background(Circle().fill(Brand.goldLight))
            Text(text)
                .font(.system(size: TVOnboarding.leadSize, weight: .semibold))
                .foregroundStyle(.white)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: QR card

    private var qrCard: some View {
        VStack(spacing: 24) {
            ZStack {
                if let image = session.qrImage {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .opacity(session.isInactive || isFailed ? 0.12 : 1)
                } else if !isFailed {
                    ProgressView().tint(.black)
                }
                if session.isInactive || isFailed {
                    Image(systemName: session.stage == .denied ? "xmark.circle" : "arrow.clockwise.circle")
                        .font(.system(size: 110, weight: .light))
                        .foregroundStyle(Color.black.opacity(0.55))
                }
            }
            .frame(width: 400, height: 400)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("QR-kode for innlogging")

            Text(session.displayCode.isEmpty ? "–––-–––" : session.displayCode)
                .font(.system(size: 76, weight: .bold, design: .monospaced))
                .tracking(4)
                .foregroundStyle(session.isInactive ? Color.black.opacity(0.3) : Color.black)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .redacted(reason: session.displayCode.isEmpty ? .placeholder : [])
                .accessibilityLabel(session.displayCode.isEmpty
                                    ? "Henter kode"
                                    : "Kode \(session.displayCode.map { String($0) }.joined(separator: " "))")

            status
                .frame(minHeight: 84, alignment: .top)
        }
        .padding(.horizontal, 56)
        .padding(.top, 52)
        .padding(.bottom, 40)
        .frame(width: 600)
        .background(RoundedRectangle(cornerRadius: 56, style: .continuous).fill(Color.white))
        .shadow(color: .black.opacity(0.5), radius: 40, y: 20)
    }

    private var isFailed: Bool {
        if case .failed = session.stage { return true }
        return false
    }

    @ViewBuilder
    private var status: some View {
        switch session.stage {
        case .starting:
            statusRow("Henter kode …")
        case .waiting:
            VStack(spacing: 10) {
                statusRow("Venter på mobilen …")
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("Ny kode om \(DeviceCodeLoginSession.countdown(session.expiresAt.timeIntervalSince(context.date)))")
                        .font(.system(size: TVOnboarding.smallSize, weight: .regular).monospacedDigit())
                        .foregroundStyle(Color.black.opacity(0.45))
                }
            }
        case .approving:
            statusRow("Godkjent – logger inn …")
        case .expired, .denied, .failed:
            Text(session.errorText ?? "")
                .font(.system(size: TVOnboarding.smallSize, weight: .medium))
                .foregroundStyle(Color(red: 0.78, green: 0.16, blue: 0.14))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statusRow(_ text: String) -> some View {
        HStack(spacing: 18) {
            TVWaitingDots(color: .black.opacity(0.55))
            Text(text)
                .font(.system(size: TVOnboarding.smallSize, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.62))
        }
    }
}

// MARK: - Password / create admin

/// Separate, focused screen with large fields. `onUseCode` == nil when the code is not an option
/// (new server, or a server without code sign-in).
struct TVPasswordView: View {
    @Environment(AppModel.self) private var model
    let setupMode: Bool
    let onUseCode: (() -> Void)?

    @State private var serverName = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case serverName, username, password, submit }

    var body: some View {
        TVOnboardingScaffold(warm: true) {
            TVServerChip()
        } content: {
            HStack(alignment: .center, spacing: TVOnboarding.columnSpacing) {
                leftColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .skjoldFocusSection()
                form
                    .frame(width: 820)
                    .skjoldFocusSection()
            }
        }
        .animation(.spring(duration: 0.35), value: errorMessage)
        .onExitCommand(perform: onUseCode)
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            if focus == nil { focus = setupMode ? .serverName : .username }
        }
    }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            TVOnboardingHeading(
                title: setupMode ? "Opprett\nadministrator" : "Logg inn\nmed passord",
                lead: setupMode
                    ? "Serveren er ny. Den første kontoen blir administrator."
                    : "Logg inn med en eksisterende konto."
            )
            Text(setupMode
                 ? "Du kan legge til flere brukere senere under Innstillinger."
                 : "Glemt passordet? Spør administratoren av serveren.")
                .font(.system(size: TVOnboarding.smallSize, weight: .regular))
                .foregroundStyle(OnboardingPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 40)

            HStack(spacing: 28) {
                if let onUseCode {
                    Button(action: onUseCode) {
                        Label("Logg inn med mobilen", systemImage: "qrcode")
                    }
                    .buttonStyle(TVOnboardingButtonStyle())
                }
                Button {
                    model.changeServer()
                } label: {
                    Label("Bytt server", systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(TVOnboardingButtonStyle())
            }
            .padding(.top, 50)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 28) {
            TVOnboardingFieldBox(isError: errorMessage != nil) {
                if setupMode {
                    TVOnboardingFieldRow(systemImage: "server.rack") {
                        TextField("Servernavn (valgfritt)", text: $serverName)
                            .focused($focus, equals: .serverName)
                            .submitLabel(.next)
                            .onSubmit { focus = .username }
                    }
                }
                TVOnboardingFieldRow(systemImage: "person") {
                    TextField("Brukernavn", text: $username)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focus, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                }
                TVOnboardingFieldRow(systemImage: "lock") {
                    SecureField("Passord", text: $password)
                        .textContentType(setupMode ? .newPassword : .password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                }
            }
            .onChange(of: username) { _, _ in clearError() }
            .onChange(of: password) { _, _ in clearError() }

            if let errorMessage {
                TVOnboardingErrorRow(message: errorMessage)
            }

            Button(action: submit) {
                ZStack {
                    Text(setupMode ? "Opprett konto" : "Logg inn").opacity(isWorking ? 0 : 1)
                    if isWorking { ProgressView().tint(.black) }
                }
            }
            .buttonStyle(TVOnboardingButtonStyle(kind: .primary, fullWidth: true))
            .focused($focus, equals: .submit)
            .disabled(isWorking)
        }
    }

    private func clearError() {
        if errorMessage != nil { errorMessage = nil }
    }

    private func submit() {
        guard !isWorking else { return }
        guard !username.isEmpty, !password.isEmpty else {
            errorMessage = username.isEmpty ? "Skriv inn brukernavnet ditt." : "Skriv inn passordet ditt."
            focus = username.isEmpty ? .username : .password
            return
        }
        if setupMode, password.count < 4 {
            errorMessage = "Passordet må ha minst 4 tegn."
            focus = .password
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
                errorMessage = "Feil brukernavn eller passord."
                focus = .password
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Choose server (phase .needsServer)

/// Servers on the network (Bonjour `_skjold._tcp`) and the last used server as big tiles, then the address field.
struct TVConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var browser = ServerBrowser()
    @State private var address = ""
    @State private var proto: AppModel.ConnectProtocol = .auto
    @State private var portText = ""
    @State private var showAdvanced = false
    @State private var connectingID: String?
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case server(String), address, port, submit }

    private struct ServerRow: Identifiable {
        let id: String
        let name: String
        let detail: String
        let systemImage: String
        let url: URL?
    }

    private var isConnecting: Bool { connectingID != nil }

    private var rows: [ServerRow] {
        var list: [ServerRow] = []
        if let saved = model.serverURL {
            list.append(ServerRow(id: "saved", name: model.serverInfo?.name ?? saved.host() ?? "Skjold",
                                  detail: "Sist brukt · \(Self.hostText(saved))",
                                  systemImage: "clock.arrow.circlepath", url: saved))
        }
        for server in browser.servers where server.url == nil || server.url?.host() != model.serverURL?.host() {
            list.append(ServerRow(id: server.id, name: server.name,
                                  detail: server.url.map { "På nettverket · \(Self.hostText($0))" } ?? "På nettverket · finner adressen …",
                                  systemImage: "dot.radiowaves.left.and.right", url: server.url))
        }
        return Array(list.prefix(3))
    }

    var body: some View {
        TVOnboardingScaffold {
            HStack(alignment: .center, spacing: TVOnboarding.columnSpacing) {
                leftColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
                ViewThatFits(in: .vertical) {
                    rightColumn
                    ScrollView { rightColumn.padding(.vertical, 30) }
                        .scrollClipDisabled()
                }
                .frame(width: 820)
                .skjoldFocusSection()
            }
        }
        .animation(.spring(duration: 0.35), value: errorMessage)
        .animation(.spring(duration: 0.35), value: showAdvanced)
        .animation(.spring(duration: 0.35), value: browser.servers.count)
        // «Bytt server» by mistake: the Menu button goes back to the server this TV used.
        .onExitCommand(perform: exitAction)
        .onAppear {
            if address.isEmpty, let current = model.serverURL {
                address = current.host() ?? current.absoluteString
                if let port = current.port { portText = String(port) }
            }
            browser.start()
        }
        .onDisappear { browser.stop() }
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            if focus == nil {
                if let first = rows.first {
                    focus = Field.server(first.id)
                } else {
                    focus = Field.address
                }
            }
        }
    }

    // MARK: Columns

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            TVOnboardingHeading(title: "Koble til\nserveren din",
                                lead: "Velg Skjold-serveren din, eller skriv inn adressen du bruker for Skjold.")
            Text(helpText)
                .font(.system(size: TVOnboarding.smallSize, weight: .regular))
                .foregroundStyle(OnboardingPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 40)
            Label("Du kan skrive med tastaturet på iPhone når Apple TV ber om tekst.", systemImage: "iphone")
                .font(.system(size: TVOnboarding.smallSize, weight: .regular))
                .foregroundStyle(OnboardingPalette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 20)
        }
    }

    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: 26) {
            serverList
            addressForm
        }
    }

    @ViewBuilder
    private var serverList: some View {
        let list = rows
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Text(list.isEmpty ? "Leter etter servere på nettverket" : "Servere")
                    .font(.system(size: TVOnboarding.smallSize, weight: .semibold))
                    .foregroundStyle(OnboardingPalette.tertiary)
                if browser.servers.isEmpty {
                    TVWaitingDots(color: OnboardingPalette.tertiary)
                }
            }
            ForEach(list) { row in
                Button {
                    if let url = row.url { connect(to: url, id: row.id) }
                } label: {
                    HStack(spacing: 24) {
                        Image(systemName: row.systemImage)
                            .font(.system(size: 34, weight: .medium))
                            .frame(width: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.name)
                                .font(.system(size: TVOnboarding.bodySize, weight: .semibold))
                                .lineLimit(1)
                            Text(row.detail)
                                .font(.system(size: TVOnboarding.smallSize, weight: .regular))
                                .opacity(0.7)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        if connectingID == row.id {
                            ProgressView()
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 28, weight: .semibold))
                                .opacity(0.6)
                        }
                    }
                }
                .buttonStyle(TVOnboardingTileStyle())
                .focused($focus, equals: .server(row.id))
                .disabled(row.url == nil || isConnecting)
                .accessibilityHint("Koble til denne serveren")
            }
        }
    }

    private var addressForm: some View {
        VStack(alignment: .leading, spacing: 22) {
            TVOnboardingFieldBox(isError: errorMessage != nil) {
                TVOnboardingFieldRow(systemImage: "globe") {
                    TextField("Serveradresse", text: $address, prompt: Text("media.eksempel.no"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.continue)
                        .focused($focus, equals: .address)
                        .onSubmit(connect)
                        .onChange(of: address) { _, _ in if errorMessage != nil { errorMessage = nil } }
                }
                if showAdvanced {
                    advancedOptions
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            if let errorMessage {
                TVOnboardingErrorRow(message: errorMessage)
            }

            HStack(spacing: 28) {
                Button(action: connect) {
                    ZStack {
                        Text("Fortsett").opacity(connectingID == "address" ? 0 : 1)
                        if connectingID == "address" { ProgressView().tint(.black) }
                    }
                    .frame(minWidth: 260)
                }
                .buttonStyle(TVOnboardingButtonStyle(kind: .primary))
                .focused($focus, equals: .submit)
                .disabled(isConnecting)

                Button {
                    showAdvanced.toggle()
                } label: {
                    Label("Avanserte valg", systemImage: showAdvanced ? "chevron.up" : "gearshape")
                }
                .buttonStyle(TVOnboardingButtonStyle())
                .accessibilityValue(showAdvanced ? "Vist" : "Skjult")
            }

            // «Prøv uten server»: hele appen med åpne filmer fra Blender Foundation, uten egen server (Shared/Demo).
            Button {
                model.startDemo()
            } label: {
                Label("Prøv uten server", systemImage: "play.rectangle.on.rectangle")
            }
            .buttonStyle(TVOnboardingButtonStyle())
            .disabled(isConnecting)
            .accessibilityHint("Åpner appen med eksempelinnhold. Ingenting lagres.")
        }
    }

    private var advancedOptions: some View {
        VStack(alignment: .leading, spacing: 18) {
            FieldDivider()
            HStack(spacing: 14) {
                Text("Protokoll")
                    .font(.system(size: TVOnboarding.smallSize, weight: .semibold))
                    .foregroundStyle(OnboardingPalette.secondary)
                    .frame(width: 180, alignment: .leading)
                ForEach(AppModel.ConnectProtocol.allCases) { option in
                    Button(option.label) { proto = option }
                        .buttonStyle(TVPillButtonStyle(isSelected: proto == option, fontSize: 27))
                        .accessibilityAddTraits(proto == option ? .isSelected : [])
                }
            }
            HStack(spacing: 14) {
                Text("Port")
                    .font(.system(size: TVOnboarding.smallSize, weight: .semibold))
                    .foregroundStyle(OnboardingPalette.secondary)
                    .frame(width: 180, alignment: .leading)
                TextField("Port", text: $portText, prompt: Text("Auto"))
                    .keyboardType(.numberPad)
                    .font(.system(size: TVOnboarding.bodySize))
                    .frame(width: 260)
                    .focused($focus, equals: .port)
                    .onChange(of: portText) { _, value in
                        let digits = String(value.filter(\.isNumber).prefix(5))
                        if digits != value { portText = digits }
                    }
            }
        }
    }

    private var helpText: String {
        switch proto {
        case .auto: "Auto prøver HTTPS først, så HTTP, og deretter Skjolds port 7979."
        case .https: "Bruk HTTPS for adressen fra Cloudflare Tunnel eller en annen omvendt proxy."
        case .http: "HTTP passer for hjemmenettet. Uten port prøves både standardporten og 7979."
        }
    }

    private static func hostText(_ url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        if let port = url.port { return "\(host):\(port)" }
        return host
    }

    // MARK: Actions

    private func connect() {
        guard !isConnecting else { return }
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Skriv inn en serveradresse."
            focus = .address
            return
        }
        errorMessage = nil
        connectingID = "address"
        let port = Int(portText)
        Task {
            defer { connectingID = nil }
            do {
                try await model.connect(host: trimmed, protocol: proto, port: port)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func connect(to url: URL, id: String) {
        guard !isConnecting else { return }
        errorMessage = nil
        connectingID = id
        Task {
            defer { connectingID = nil }
            do {
                try await model.connect(to: url.absoluteString)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private var exitAction: (() -> Void)? {
        guard model.serverURL != nil else { return nil }
        return { connectSaved() }
    }

    private func connectSaved() {
        guard let saved = model.serverURL else { return }
        connect(to: saved, id: "saved")
    }
}
#endif
