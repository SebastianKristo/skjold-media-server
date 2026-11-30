import SwiftUI

// «Hvem ser på?» (docs/PROFILES.md): store runde avatarer, «BARN»-merke, «Legg til profil», PIN-tastatur på skjermen
// og «Bytt server» / «Logg ut» nederst. Samme velger på Apple TV (stor, fokusstyrt), iPad og iPhone.

extension Color {
    /// "#F0C46A" / "F0C46A" → Color (nil for anything else).
    init?(hexString: String?) {
        guard var text = hexString?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

// MARK: - Avatar

/// Picture, emoji on a coloured circle, or the initial on the brand card colour.
struct ProfileAvatarView: View {
    @Environment(AppModel.self) private var model
    let name: String
    let avatarUrl: String?
    let avatar: ProfileAvatar?
    var size: CGFloat = 40

    init(name: String, avatarUrl: String?, avatar: ProfileAvatar?, size: CGFloat = 40) {
        self.name = name
        self.avatarUrl = avatarUrl
        self.avatar = avatar
        self.size = size
    }

    init(profile: Profile, size: CGFloat) {
        self.init(name: profile.name, avatarUrl: profile.avatarUrl, avatar: profile.avatar, size: size)
    }

    var body: some View {
        ZStack {
            Circle().fill(background)
            if let url = model.api.imageURL(avatarUrl, width: Int(size * 3)) {
                RemoteImage(url: url, placeholderSymbol: nil)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else if let avatar, !avatar.value.isEmpty {
                Text(avatar.value)
                    .font(.system(size: avatar.kind == "emoji" ? size * 0.5 : size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(size * 0.1)
            } else {
                Text(initial)
                    .font(.sora(size * 0.4, .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var background: Color {
        Color(hexString: avatar?.bg) ?? (avatarUrl == nil && avatar == nil ? Brand.card : Brand.dark)
    }

    private var initial: String {
        name.first.map { String($0).uppercased() } ?? "S"
    }
}

/// The signed-in profile's avatar (header buttons).
struct CurrentProfileAvatar: View {
    @Environment(AppModel.self) private var model
    var size: CGFloat = 40

    var body: some View {
        SkjoldRing(on: model.user?.showsSkjoldRing ?? false, size: size) { inner in
            if let profile = model.activeProfile {
                ProfileAvatarView(profile: profile, size: inner)
            } else {
                ProfileAvatarView(name: model.user?.displayName ?? "S", avatarUrl: model.user?.avatarUrl,
                                  avatar: model.user?.avatar, size: inner)
            }
        }
    }
}

/// The Skjold ring around a profile picture: five arcs in the colours of the Skjold family with small gaps, the first
/// centred at the top – the same ring as on the web (web/src/components/SkjoldRing.tsx) and in the Skjold app.
struct SkjoldRing<Content: View>: View {
    let on: Bool
    let size: CGFloat
    @ViewBuilder let content: (CGFloat) -> Content

    static var colors: [Color] {
        [Color(red: 0.941, green: 0.769, blue: 0.416), Color(red: 0.878, green: 0.439, blue: 0.353), Color(red: 0.690, green: 0.290, blue: 0.604),
         Color(red: 0.478, green: 0.549, blue: 1.0), Color(red: 0.373, green: 0.702, blue: 0.631)]
    }

    var body: some View {
        if on {
            let thick = max(2, (size / 18).rounded())
            let gap = max(1.5, (size / 28).rounded())
            ZStack {
                ZStack {
                    ForEach(0..<5, id: \.self) { i in
                        Circle()
                            .trim(from: (Double(i) * 72 + 3.5) / 360, to: (Double(i + 1) * 72 - 3.5) / 360)
                            .stroke(Self.colors[i], style: StrokeStyle(lineWidth: thick, lineCap: .butt))
                    }
                }
                .rotationEffect(.degrees(-90 - 36))
                .padding(thick / 2)
                content(size - 2 * (thick + gap))
            }
            .frame(width: size, height: size)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Logget inn med Skjold")
        } else {
            content(size)
        }
    }
}

// MARK: - Presenter

/// Shows «Hvem ser på?» full screen when `model.showProfilePicker` is set (sheet on macOS).
struct ProfilePickerPresenter: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let binding = Binding(get: { model.showProfilePicker }, set: { model.showProfilePicker = $0 })
        #if os(macOS)
        content.sheet(isPresented: binding) {
            ProfilePickerView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 560)
        }
        #else
        content.fullScreenCover(isPresented: binding) {
            ProfilePickerView()
                .environment(model)
        }
        #endif
    }
}

// MARK: - Metrics

private enum PickerMetrics {
    #if os(tvOS)
    static let avatar: CGFloat = 210
    static let title: CGFloat = 66
    static let spacing: CGFloat = 64
    static let name: CGFloat = 30
    static let key: CGFloat = 104
    #else
    static let avatar: CGFloat = 104
    static let title: CGFloat = 34
    static let spacing: CGFloat = 26
    static let name: CGFloat = 17
    static let key: CGFloat = 74
    #endif
}

// MARK: - Picker

struct ProfilePickerView: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var pinTarget: Profile?
    @State private var pin = ""
    @State private var pinError: String?
    @State private var busyId: String?
    @State private var errorMessage: String?
    @State private var showNewProfile = false
    @State private var loaded = false
    #if os(tvOS)
    @State private var showSettings = false
    @State private var showManage = false
    @Namespace private var focusNamespace
    #endif

    private var avatarSize: CGFloat {
        #if os(iOS)
        sizeClass == .regular ? 150 : PickerMetrics.avatar
        #else
        PickerMetrics.avatar
        #endif
    }

    var body: some View {
        ZStack {
            OnboardingBackground()
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 20)
                if let target = pinTarget {
                    PinPadView(profile: target, pin: $pin, error: pinError, isBusy: busyId == target.id,
                               onDigit: appendDigit, onDelete: deleteDigit, onCancel: cancelPin)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    chooser
                        .transition(.opacity)
                }
                Spacer(minLength: 20)
                #if !os(tvOS)
                bottomBar
                #endif
            }
            .padding(.horizontal, PickerMetrics.spacing)
            .padding(.vertical, 24)
        }
        .environment(\.colorScheme, .dark)
        .animation(.spring(duration: 0.35), value: pinTarget?.id)
        .task {
            await model.loadProfiles()
            loaded = true
        }
        .sheet(isPresented: $showNewProfile) {
            NewProfileSheet()
                .environment(model)
        }
        #if os(tvOS)
        .focusScope(focusNamespace)
        .onExitCommand {
            if pinTarget != nil { cancelPin() } else { model.showProfilePicker = false }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView() }
                .environment(model)
        }
        .confirmationDialog("Administrer", isPresented: $showManage, titleVisibility: .visible) {
            if model.isAdmin {
                Button("Legg til profil") { showNewProfile = true }
            }
            Button("Innstillinger") { showSettings = true }
            Button("Bytt server") { model.changeServer() }
            Button("Logg ut", role: .destructive) { Task { await model.logout() } }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text(signedInText)
        }
        #endif
    }

    // MARK: Top / bottom

    private var topBar: some View {
        HStack {
            #if os(tvOS)
            BrandWordmark(height: 34)
            #else
            BrandWordmark(height: 22)
            #endif
            Spacer()
            #if !os(tvOS)
            if model.user != nil {
                GlassIconButton(systemImage: "xmark", label: "Lukk", size: 40) { model.showProfilePicker = false }
            }
            #endif
        }
    }

    #if os(tvOS)
    /// Small glass pill under the avatars (Apple TV): profile and account actions.
    private var manageButton: some View {
        Button { showManage = true } label: {
            Label("Administrer", systemImage: "pencil")
                .font(.system(size: 24, weight: .semibold))
        }
        .buttonStyle(TVChipStyle())
        .focusSection()
    }
    #endif

    private var bottomBar: some View {
        GlassGroup(spacing: 16) {
            HStack(spacing: 18) {
                #if os(tvOS)
                capsule("Innstillinger", systemImage: "gearshape") { showSettings = true }
                #endif
                capsule("Bytt server", systemImage: "server.rack") { model.changeServer() }
                capsule("Logg ut", systemImage: "rectangle.portrait.and.arrow.right") {
                    Task { await model.logout() }
                }
            }
        }
        .skjoldFocusSection()
    }

    private func capsule(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
        .buttonStyle(ProfileCapsuleButtonStyle())
    }

    // MARK: Chooser

    private var chooser: some View {
        VStack(spacing: PickerMetrics.spacing) {
            Text("Hvem ser på?")
                .font(.sora(PickerMetrics.title, .semibold, relativeTo: .largeTitle))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)

            if !model.profiles.isEmpty {
                tiles
            } else if loaded {
                // No household profiles (older server, or not a household device): just the signed-in user.
                Button { model.showProfilePicker = false } label: {
                    ProfileTileLabel(name: model.user?.displayName ?? "Meg", size: avatarSize, isCurrent: true) {
                        CurrentProfileAvatar(size: avatarSize)
                    }
                }
                .buttonStyle(ProfileTileButtonStyle(isCurrent: true))
                .padding(.vertical, 30)
                Text("Profiler for husstanden er ikke slått på for denne enheten.")
                    .font(.callout)
                    .foregroundStyle(OnboardingPalette.secondary)
                    .multilineTextAlignment(.center)
            } else {
                ProgressView().largeControlSize()
            }

            #if os(tvOS)
            if loaded { manageButton }
            #endif

            VStack(spacing: 8) {
                if let errorMessage {
                    OnboardingErrorRow(message: errorMessage)
                }
                Text(signedInText)
                    .font(.plexMono(PickerMetrics.name * 0.7))
                    .foregroundStyle(OnboardingPalette.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var tiles: some View {
        #if os(iOS)
        if sizeClass == .compact {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top), count: 3), spacing: 26) {
                tileContent
            }
        } else {
            rowOfTiles
        }
        #else
        rowOfTiles
        #endif
    }

    private var rowOfTiles: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: PickerMetrics.spacing * 0.8) { tileContent }
                .padding(.vertical, 30)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: PickerMetrics.spacing * 0.8) { tileContent }
                    .padding(.vertical, 30)
                    .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
        }
        .skjoldFocusSection()
    }

    @ViewBuilder
    private var tileContent: some View {
        ForEach(model.profiles) { profile in
            profileTile(profile)
        }
        if model.isAdmin && !isTV {
            Button { showNewProfile = true } label: {
                ProfileTileLabel(name: "Legg til profil", size: avatarSize) {
                    Image(systemName: "plus")
                        .font(.system(size: avatarSize * 0.32, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: avatarSize, height: avatarSize)
                        .skjoldGlass(.clear, in: Circle(), tint: Color.white.opacity(0.06))
                }
            }
            .buttonStyle(ProfileTileButtonStyle(isCurrent: false))
            .accessibilityLabel("Legg til profil")
        }
    }

    private func profileTile(_ profile: Profile) -> some View {
        let isCurrent = profile.id == model.user?.id
        return Button { select(profile) } label: {
            ProfileTileLabel(name: profile.name, size: avatarSize, isCurrent: isCurrent) {
                ProfileAvatarView(profile: profile, size: avatarSize)
                    .overlay {
                        if busyId == profile.id {
                            Circle().fill(Color.black.opacity(0.45))
                            ProgressView().tint(.white)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if profile.isKid {
                            Text("BARN")
                                .font(.plexMono(avatarSize * 0.09, medium: true))
                                .tracking(1)
                                .foregroundStyle(.black)
                                .padding(.horizontal, avatarSize * 0.07)
                                .padding(.vertical, avatarSize * 0.025)
                                .background(Capsule().fill(Brand.goldLight))
                                .offset(y: avatarSize * 0.06)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if profile.hasPin {
                            Image(systemName: "lock.fill")
                                .font(.system(size: avatarSize * 0.1, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(avatarSize * 0.06)
                                .background(Circle().fill(Color.black.opacity(0.65)))
                        }
                    }
            }
        }
        .buttonStyle(ProfileTileButtonStyle(isCurrent: isCurrent))
        .disabled(busyId != nil)
        #if os(tvOS)
        .prefersDefaultFocus(isCurrent, in: focusNamespace)
        #endif
        .accessibilityLabel([profile.name, profile.isKid ? "barneprofil" : nil, profile.hasPin ? "krever PIN" : nil,
                             isCurrent ? "valgt" : nil].compactMap { $0 }.joined(separator: ", "))
    }

    /// Apple TV keeps the row to the profiles only; «Legg til profil» is under «Administrer».
    private var isTV: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    private var signedInText: String {
        guard let user = model.user else { return "" }
        return "Innlogget som \(user.displayName)" + (user.isAdmin ? " · administrator" : "")
    }

    // MARK: Actions

    private func select(_ profile: Profile) {
        errorMessage = nil
        if profile.id == model.user?.id {
            model.showProfilePicker = false
            return
        }
        if profile.hasPin {
            pin = ""
            pinError = nil
            pinTarget = profile
        } else {
            Task { await perform(profile, pin: nil) }
        }
    }

    private func appendDigit(_ digit: Int) {
        guard pin.count < 4, busyId == nil else { return }
        pinError = nil
        pin.append(String(digit))
        if pin.count == 4, let target = pinTarget {
            let code = pin
            Task { await perform(target, pin: code) }
        }
    }

    private func deleteDigit() {
        guard !pin.isEmpty else { return }
        pin.removeLast()
    }

    private func cancelPin() {
        pinTarget = nil
        pin = ""
        pinError = nil
    }

    private func perform(_ profile: Profile, pin code: String?) async {
        busyId = profile.id
        defer { busyId = nil }
        do {
            try await model.switchProfile(profile, pin: code)
            cancelPin()
        } catch {
            if pinTarget != nil {
                pinError = error.localizedDescription
                pin = ""
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Tile

private struct ProfileTileLabel<Art: View>: View {
    let name: String
    let size: CGFloat
    var isCurrent = false
    @ViewBuilder var art: Art
    @Environment(\.isFocused) private var isFocused

    /// tvOS: light ring around the focused avatar. iOS/macOS: around the profile in use.
    private var ringed: Bool {
        #if os(tvOS)
        isFocused
        #else
        isCurrent
        #endif
    }

    var body: some View {
        VStack(spacing: size * 0.12) {
            art
                .overlay {
                    Circle()
                        .stroke(Color.white.opacity(ringed ? 0.95 : 0), lineWidth: 4)
                        .padding(-9)
                        .animation(.spring(duration: 0.25), value: ringed)
                }
            Text(name)
                .font(.sora(PickerMetrics.name, .semibold, relativeTo: .headline))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: size * 1.2)
        }
        .contentShape(Rectangle())
    }
}

/// tvOS: the focused avatar scales up with a light ring. iOS/macOS: the current profile has the ring.
private struct ProfileTileButtonStyle: ButtonStyle {
    let isCurrent: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isCurrent: isCurrent)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        let isCurrent: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.95 : (isFocused ? 1.12 : 1))
                .opacity(isFocusedOrNotTV ? 1 : 0.72)
                .shadow(color: .black.opacity(isFocused ? 0.5 : 0), radius: 24, y: 14)
                .animation(.spring(duration: 0.28), value: isFocused)
                .animation(.spring(duration: 0.2), value: configuration.isPressed)
        }

        private var isFocusedOrNotTV: Bool {
            #if os(tvOS)
            isFocused
            #else
            true
            #endif
        }
    }
}

/// Glass capsule (bottom actions, PIN pad). Focused on tvOS: white with black text.
struct ProfileCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                #if os(tvOS)
                .font(.system(size: 28, weight: .semibold))
                .padding(.horizontal, 36)
                .padding(.vertical, 18)
                #else
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                #endif
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .skjoldGlass(.clear, in: Capsule(), tint: isFocused ? Color.white : Color.white.opacity(0.06), interactive: true)
                .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.06 : 1))
                .animation(.spring(duration: 0.25), value: isFocused)
                .contentShape(Capsule())
        }
    }
}

// MARK: - PIN pad

private struct PinPadView: View {
    let profile: Profile
    @Binding var pin: String
    let error: String?
    let isBusy: Bool
    let onDigit: (Int) -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: PickerMetrics.spacing * 0.6) {
            ProfileAvatarView(profile: profile, size: PickerMetrics.avatar * 0.6)
            Text("Skriv inn PIN for \(profile.name)")
                .font(.sora(PickerMetrics.title * 0.6, .semibold, relativeTo: .title2))
                .foregroundStyle(.white)
            HStack(spacing: PickerMetrics.key * 0.28) {
                ForEach(0..<4, id: \.self) { index in
                    Circle()
                        .fill(index < pin.count ? Color.white : Color.white.opacity(0.18))
                        .frame(width: PickerMetrics.key * 0.2, height: PickerMetrics.key * 0.2)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(pin.count) av 4 sifre")
            .overlay {
                if isBusy { ProgressView().tint(.white).offset(y: PickerMetrics.key * 0.5) }
            }
            if let error {
                OnboardingErrorRow(message: error)
            }
            keypad
        }
    }

    private var keypad: some View {
        Grid(horizontalSpacing: PickerMetrics.key * 0.3, verticalSpacing: PickerMetrics.key * 0.22) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(1...3, id: \.self) { column in
                        let digit = row * 3 + column
                        key(Text("\(digit)")) { onDigit(digit) }
                            .accessibilityLabel("\(digit)")
                    }
                }
            }
            GridRow {
                key(Image(systemName: "xmark")) { onCancel() }
                    .accessibilityLabel("Avbryt")
                key(Text("0")) { onDigit(0) }
                    .accessibilityLabel("0")
                key(Image(systemName: "delete.left")) { onDelete() }
                    .accessibilityLabel("Slett")
            }
        }
        .skjoldFocusSection()
        .disabled(isBusy)
    }

    private func key<Label: View>(_ label: Label, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .font(.sora(PickerMetrics.key * 0.36, .regular))
                .frame(width: PickerMetrics.key, height: PickerMetrics.key)
        }
        .buttonStyle(PinKeyStyle())
    }
}

private struct PinKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }

    private struct StyleBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Color.black : Color.white)
                .skjoldGlass(.clear, in: Circle(), tint: isFocused || configuration.isPressed ? Color.white : Color.white.opacity(0.06),
                             interactive: true)
                .scaleEffect(isFocused ? 1.1 : (configuration.isPressed ? 0.94 : 1))
                .animation(.spring(duration: 0.22), value: isFocused)
                .contentShape(Circle())
        }
    }
}

// MARK: - New profile (admin)

struct NewProfileSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = "😎"
    @State private var color = "#F0C46A"
    @State private var isKid = false
    @State private var rating: KidRating = .nine
    @State private var pin = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    private static let emojis = ["😎", "🦊", "🐻", "🐼", "🦁", "🐸", "🚀", "⚽️", "🎮", "🌸", "🦄", "🐙"]
    private static let colors = ["#F0C46A", "#D9A441", "#5B6CFF", "#2FB380", "#E5534B", "#9B59D0", "#3A9BDC", "#8B8B86"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        ProfileAvatarView(name: name, avatarUrl: nil, avatar: ProfileAvatar(value: emoji, bg: color), size: 96)
                        Spacer()
                    }
                    TextField("Navn", text: $name)
                        #if os(iOS)
                        .textInputAutocapitalization(.words)
                        #endif
                }
                Section("Avatar") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(Self.emojis, id: \.self) { value in
                                Button { emoji = value } label: {
                                    Text(value)
                                        .font(.system(size: 30))
                                        .frame(width: 52, height: 52)
                                        .background(Circle().fill(Color.white.opacity(emoji == value ? 0.22 : 0.06)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(Self.colors, id: \.self) { value in
                                Button { color = value } label: {
                                    Circle()
                                        .fill(Color(hexString: value) ?? Brand.gold)
                                        .frame(width: 40, height: 40)
                                        .overlay(Circle().stroke(Color.white, lineWidth: color == value ? 3 : 0))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Farge \(value)")
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                Section {
                    Toggle("Barneprofil", isOn: $isKid)
                    if isKid {
                        Picker("Aldersgrense", selection: $rating) {
                            ForEach(KidRating.allCases) { Text($0.label).tag($0) }
                        }
                    }
                } footer: {
                    Text("Barneprofiler ser bare filmer og serier innenfor aldersgrensen.")
                }
                Section {
                    SecureField("PIN (4 sifre, valgfritt)", text: $pin)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .onChange(of: pin) { _, value in
                            let digits = String(value.filter(\.isNumber).prefix(4))
                            if digits != value { pin = digits }
                        }
                } footer: {
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(OnboardingPalette.errorRed)
                    } else {
                        Text("Med PIN må koden skrives inn før profilen kan brukes på denne enheten.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Ny profil")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Avbryt") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Lagrer …" : "Lagre") { Task { await save() } }
                        .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty || (!pin.isEmpty && pin.count != 4))
                }
            }
        }
        .tint(Theme.accent)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let body = NewProfileBody(name: name.trimmingCharacters(in: .whitespaces),
                                  avatar: ProfileAvatar(value: emoji, bg: color),
                                  isKid: isKid,
                                  maxRating: isKid ? rating.rawValue : nil,
                                  pin: pin.count == 4 ? pin : nil)
        do {
            try await model.createProfile(body)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
