#if os(macOS)
import SwiftUI
import AppKit
import UniformTypeIdentifiers

// «<brukernavn>» i innstillingene på Mac, som web/src/pages/settings/AccountPages.tsx: Konto (profilbilde, navn,
// passord, Skjold-konto, logg ut), Innlogging og sikkerhet, Enheter (husstandsdeling + innloggede enheter med «Logg ut»)
// og Profiler. Samme API-kall som webklienten (docs/API.md).

// MARK: - API

/// En JSON-verdi i en PATCH-kropp (bare nøklene som er endret sendes, `null` tømmer et valg).
enum MacJSON: Encodable, Sendable {
    case string(String)
    case int(Int)
    case bool(Bool)
    case null

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let value): try c.encode(value)
        case .int(let value): try c.encode(value)
        case .bool(let value): try c.encode(value)
        case .null: try c.encodeNil()
        }
    }
}

/// Feltene i `/api/me` som bare innstillingene på Mac trenger.
struct MacMe: Decodable, Sendable {
    struct Prefs: Decodable, Sendable {
        var skipIntro: String?
        var skipRecap: String?
        var skipCredits: String?
        var skipCommercials: String?
        var resumeRewind: Int?

        enum CodingKeys: String, CodingKey { case skipIntro, skipRecap, skipCredits, skipCommercials, resumeRewind }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            skipIntro = c.optional(.skipIntro)
            skipRecap = c.optional(.skipRecap)
            skipCredits = c.optional(.skipCredits)
            skipCommercials = c.optional(.skipCommercials)
            resumeRewind = c.optional(.resumeRewind)
        }
    }

    var hasPassword: Bool
    var hasPin: Bool
    var preferences: Prefs

    enum CodingKeys: String, CodingKey { case hasPassword, hasPin, preferences }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hasPassword = c.value(.hasPassword, true)
        hasPin = c.value(.hasPin, false)
        preferences = c.value(.preferences, Prefs())
    }
}

/// `GET /api/me/devices` (alle brukere med `all=1` for administratorer).
struct MacDeviceInfo: Decodable, Identifiable, Sendable {
    var id: String
    var username: String?
    var name: String
    var type: String
    var lastSeenAt: String?
    var ip: String?
    var current: Bool

    enum CodingKeys: String, CodingKey { case id, username, name, type, lastSeenAt, ip, current }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = c.optional(.username)
        name = c.value(.name, "Ukjent enhet")
        type = c.value(.type, "")
        lastSeenAt = c.optional(.lastSeenAt)
        ip = c.optional(.ip)
        current = c.value(.current, false)
    }

    /// Ikonet som `deviceIcon` på web: TV, telefon eller skjerm.
    var symbol: String {
        let t = type.lowercased()
        if t.contains("tv") { return "tv" }
        if ["ios", "android", "phone", "mobile"].contains(where: { t.contains($0) }) { return "iphone" }
        return "display"
    }
}

private struct MacRevokeResult: Decodable { var current: Bool? }

/// «Del enheten med husstanden» (`GET/PATCH /api/me/device`).
struct MacHouseholdDevice: Decodable, Sendable {
    var householdDevice: Bool
    var canChange: Bool

    enum CodingKeys: String, CodingKey { case householdDevice, canChange }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        householdDevice = c.value(.householdDevice, false)
        canChange = c.value(.canChange, false)
    }
}

/// `GET /api/auth/skjold/link`
struct MacSkjoldLink: Decodable, Sendable {
    var linked: Bool
    var email: String?
    var name: String?
    var createdAt: String?

    enum CodingKeys: String, CodingKey { case linked, email, name, createdAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        linked = c.value(.linked, false)
        email = c.optional(.email)
        name = c.optional(.name)
        createdAt = c.optional(.createdAt)
    }
}

/// En bruker i `GET /api/users` (Profiler for administratorer).
struct MacUserRow: Decodable, Identifiable, Sendable {
    var id: String
    var username: String
    var displayName: String?
    var isAdmin: Bool
    var avatarUrl: String?
    var avatar: ProfileAvatar?
    var isKid: Bool
    var maxRating: String?
    var hasPin: Bool
    var inHousehold: Bool?
    var active: Bool?
    var skjoldLinked: Bool

    enum CodingKeys: String, CodingKey {
        case id, username, displayName, isAdmin, avatarUrl, avatar, isKid, maxRating, hasPin, inHousehold, active, skjoldLinked
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (c.optional(.id) as FlexibleID?)?.stringValue ?? UUID().uuidString
        username = c.value(.username, "")
        displayName = c.optional(.displayName)
        isAdmin = c.value(.isAdmin, false)
        avatarUrl = c.optional(.avatarUrl)
        avatar = c.optional(.avatar)
        isKid = c.value(.isKid, false)
        maxRating = c.optional(.maxRating)
        hasPin = c.value(.hasPin, false)
        inHousehold = c.optional(.inHousehold)
        active = c.optional(.active)
        skjoldLinked = c.value(.skjoldLinked, false)
    }

    var name: String { (displayName?.isEmpty == false ? displayName : nil) ?? username }
}

private struct MacHouseholdBody: Encodable { var householdDevice: Bool }
private struct MacErrorBody: Decodable { var error: String? }
private struct MacAvatarBody: Encodable { var avatar: ProfileAvatar }

extension APIClient {
    func macMe() async throws -> MacMe {
        try await get("/api/me")
    }

    /// Bare de endrede nøklene (som `updatePreferences(patch)` på web), så valgene appen ikke kjenner blir stående.
    func macPatchPreferences(_ patch: [String: MacJSON]) async throws {
        try await perform("PATCH", "/api/me/preferences", body: patch)
    }

    func macDevices(all: Bool) async throws -> [MacDeviceInfo] {
        let list: LenientList<MacDeviceInfo> = try await get("/api/me/devices", query: all ? [URLQueryItem(name: "all", value: "1")] : [])
        return list.values
    }

    /// Logger ut en enhet. `true` = det var denne Macen.
    func macRevokeDevice(_ id: String) async throws -> Bool {
        let result: MacRevokeResult = try await send("DELETE", "/api/me/devices/\(APIClient.pathComponent(id))")
        return result.current == true
    }

    func macHouseholdDevice() async throws -> MacHouseholdDevice {
        try await get("/api/me/device")
    }

    func macSetHouseholdDevice(_ on: Bool) async throws -> MacHouseholdDevice {
        try await send("PATCH", "/api/me/device", body: MacHouseholdBody(householdDevice: on))
    }

    func macSkjoldLink() async throws -> MacSkjoldLink {
        try await get("/api/auth/skjold/link")
    }

    func macSkjoldUnlink() async throws {
        try await perform("DELETE", "/api/auth/skjold/link")
    }

    func macUsers() async throws -> [MacUserRow] {
        let list: LenientList<MacUserRow> = try await get("/api/users")
        return list.values
    }

    func macUpdateProfile(_ id: String, _ patch: [String: MacJSON]) async throws {
        try await perform("PATCH", "/api/profiles/\(APIClient.pathComponent(id))", body: patch)
    }

    func macSetAvatar(_ id: String, _ avatar: ProfileAvatar) async throws {
        try await perform("PATCH", "/api/profiles/\(APIClient.pathComponent(id))", body: MacAvatarBody(avatar: avatar))
    }

    func macDeleteAvatar() async throws {
        try await perform("DELETE", "/api/me/avatar")
    }

    /// Laster opp et profilbilde (`PUT /api/me/avatar` med bildet som kropp, som `uploadAvatar` på web).
    func macUploadAvatar(_ data: Data, contentType: String) async throws {
        var request = try makeRequest("PUT", "/api/me/avatar")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let (body, response) = try await APIClient.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { throw APIError.unauthorized }
            let message = (try? JSONDecoder().decode(MacErrorBody.self, from: body))?.error
            throw APIError.server(status: http.statusCode, message: message)
        }
    }
}

/// «for 2 t siden» (`fmtAgo` i settings/ui.tsx).
enum MacAgo {
    static func text(_ iso: String?) -> String {
        guard let iso, let date = MacRelative.parse(iso) else { return "aldri" }
        let d = Date().timeIntervalSince(date)
        if d < 60 { return "nå nettopp" }
        if d < 3600 { return "for \(Int(d / 60)) min siden" }
        if d < 86400 { return "for \(Int(d / 3600)) t siden" }
        return "for \(Int(d / 86400)) d siden"
    }
}

// MARK: - Konto

/// Navnet (bare administratorer kan endre det) med lagrelinjen.
@MainActor
@Observable
final class MacNameForm: MacDraftForm {
    var name: String
    private(set) var base: String
    private(set) var isSaving = false
    private let model: AppModel
    private let router: MacRouter

    init(model: AppModel, router: MacRouter) {
        self.model = model
        self.router = router
        let current = model.user?.displayName ?? ""
        name = current
        base = current
    }

    var isDirty: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return model.user?.isAdmin == true && !trimmed.isEmpty && trimmed != base
    }

    func save() async {
        guard let id = model.user?.id else { return }
        isSaving = true
        defer { isSaving = false }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        do {
            try await model.api.macUpdateProfile(id, ["name": .string(trimmed)])
            await model.refreshSession(routeMaxAge: 3600)
            base = trimmed
            name = trimmed
            router.show("Endringene er lagret", tone: .success)
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }

    func discard() {
        name = base
        router.show("Endringene er forkastet")
    }
}

struct MacAccountPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @State private var nameForm: MacNameForm?
    @State private var me: MacMe?
    @State private var picking = false
    @State private var busy = false
    @State private var confirmLogout = false

    var body: some View {
        MacSettingsPageLayout(page: .konto) {
            MacSettingsGroup(title: "Profil") {
                MacSettingsRow(title: "Profilbilde", detail: "Vises i menyen, i «Hvem ser på?» og for administratoren.") {
                    CurrentProfileAvatar(size: 44)
                    if !model.isDemo {
                        Button { chooseFile() } label: { Label("Last opp bilde", systemImage: "camera") }
                            .buttonStyle(.webSmall)
                            .disabled(busy)
                        Button("Velg figur") { picking = true }
                            .buttonStyle(.webSmall)
                            .disabled(busy)
                        if model.user?.avatarUrl != nil {
                            Button("Fjern bilde") {
                                Task { await avatarAction("Bildet er fjernet") { try await model.api.macDeleteAvatar() } }
                            }
                            .buttonStyle(.webSmallGhost)
                            .disabled(busy)
                        }
                    }
                }
                MacSettingsRow(title: "Navn", detail: isAdmin ? "Vises i stedet for brukernavnet." : "Bare en administrator kan endre navnet.") {
                    if isAdmin, let nameForm, !model.isDemo {
                        WebTextField(label: "Navn", text: Binding(get: { nameForm.name }, set: { nameForm.name = String($0.prefix(40)) }))
                    } else {
                        Text(model.user?.displayName ?? "–").font(.web(WebUI.fsControl))
                    }
                }
                MacSettingsRow(title: "Brukernavn", detail: "Brukes når du logger inn med passord.") {
                    Text(model.user?.username ?? "–").font(.webMono(WebUI.fsSmall)).foregroundStyle(WebUI.text2).textSelection(.enabled)
                }
                MacSettingsRow(title: "Rolle") {
                    MacAPill(text: isAdmin ? "Administrator" : (model.user?.isKid == true ? "Barneprofil" : "Bruker"), tone: isAdmin ? .gold : .plain)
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
                if let me {
                    MacPasswordSection(initiallyNoPassword: !me.hasPassword)
                } else {
                    MacPasswordSection(initiallyNoPassword: false)
                }
                MacSkjoldAccountSection()
                MacSettingsGroup {
                    MacSettingsRow(title: "Logg ut", detail: "Logger ut denne Macen. Andre enheter logges ut under Enheter.") {
                        Button { confirmLogout = true } label: {
                            Label("Logg ut", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                        .buttonStyle(WebButtonStyle(kind: .danger))
                    }
                }
            }
        }
        .modifier(MacOptionalDraft(form: isAdmin && !model.isDemo ? nameForm : nil))
        .sheet(isPresented: $picking) {
            MacAvatarFigureSheet(hasPhoto: model.user?.avatarUrl != nil) { avatar in
                await avatarAction("Profilbildet er oppdatert") {
                    if model.user?.avatarUrl != nil { try await model.api.macDeleteAvatar() }
                    if let id = model.user?.id { try await model.api.macSetAvatar(id, avatar) }
                }
            }
            .environment(model)
        }
        .confirmationDialog("Logge ut av \(model.serverInfo?.name ?? "serveren")?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Logg ut", role: .destructive) { Task { await model.logout() } }
            Button("Avbryt", role: .cancel) {}
        }
        .task {
            nameForm = MacNameForm(model: model, router: router)
            if !model.isDemo { me = try? await model.api.macMe() }
        }
    }

    private var isAdmin: Bool { model.user?.isAdmin == true }

    private func avatarAction(_ ok: String, _ work: () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do {
            try await work()
            await model.refreshSession(routeMaxAge: 3600)
            await model.loadProfiles()
            router.show(ok, tone: .success)
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }

    /// «Last opp bilde»: PNG, JPEG, WebP eller GIF fra Macen.
    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType.png, UTType.jpeg, UTType.gif] + [UTType("org.webmproject.webp")].compactMap { $0 }
        panel.message = "Velg et profilbilde"
        panel.prompt = "Last opp"
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        Task {
            await avatarAction("Profilbildet er oppdatert") {
                try await model.api.macUploadAvatar(data, contentType: type)
            }
        }
    }
}

/// Kobler skjemaet til lagrelinjen bare når det finnes (navnet er bare et skjema for administratorer).
private struct MacOptionalDraft: ViewModifier {
    let form: (any MacDraftForm)?

    func body(content: Content) -> some View {
        if let form {
            content.macDraftForm(form)
        } else {
            content
        }
    }
}

/// «Passord» (eller «Velg passord» når kontoen kom fra Skjold og ikke har passord ennå).
private struct MacPasswordSection: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    let initiallyNoPassword: Bool
    @State private var setPassword = false
    @State private var current = ""
    @State private var next = ""
    @State private var confirm = ""
    @State private var busy = false
    @State private var error: String?

    private var noPassword: Bool { initiallyNoPassword && !setPassword }

    var body: some View {
        MacSettingsGroup(title: noPassword ? "Velg passord" : "Passord",
                         description: noPassword ? "Kontoen ble opprettet med Skjold og har ikke passord ennå." : nil) {
            if !noPassword {
                MacSettingsRow(title: "Nåværende passord") {
                    WebTextField(label: "Nåværende passord", text: $current, secure: true)
                }
            }
            MacSettingsRow(title: "Nytt passord", detail: "Minst 6 tegn.") {
                WebTextField(label: "Nytt passord", text: $next, secure: true, invalid: error != nil && next.count < 6)
            }
            MacSettingsRow(title: "Gjenta nytt passord", error: error) {
                WebTextField(label: "Gjenta nytt passord", text: $confirm, secure: true, invalid: error != nil && next != confirm,
                             onSubmit: { Task { await submit() } })
            }
            HStack {
                Spacer()
                Button(busy ? "Lagrer …" : noPassword ? "Lagre passord" : "Endre passord") { Task { await submit() } }
                    .buttonStyle(.webPrimary)
                    .disabled(busy || (!noPassword && current.isEmpty) || next.isEmpty || confirm.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    private func submit() async {
        guard !busy else { return }
        if next != confirm { error = "De nye passordene er ikke like"; return }
        if next.count < 6 { error = "Passordet må ha minst 6 tegn"; return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            try await model.api.changePassword(current: current, new: next)
            router.show(noPassword ? "Passordet er lagret – du kan nå også logge inn med passord" : "Passordet er endret", tone: .success)
            current = ""
            next = ""
            confirm = ""
            setPassword = true
        } catch APIError.unauthorized {
            error = "Nåværende passord er feil."
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// «Skjold-konto»: koblet til (navn, e-post, «Koble fra») eller «Koble til» (runden via Skjold skjer i nettleseren).
private struct MacSkjoldAccountSection: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var link: MacSkjoldLink?
    @State private var busy = false
    @State private var confirm = false

    var body: some View {
        let enabled = model.serverInfo?.supportsSkjoldID == true
        Group {
            if enabled || link?.linked == true {
                MacSettingsGroup(title: "Skjold-konto") {
                    if let link, link.linked {
                        MacSettingsRow(title: link.name ?? link.email ?? "Skjold-konto", detail: linkedHelp(link)) {
                            Button("Koble fra") { confirm = true }.buttonStyle(.web).disabled(busy)
                        }
                    } else {
                        MacSettingsRow(title: "Ikke koblet til", detail: "Koble Skjold-kontoen din til denne brukeren for å logge inn med ett trykk.") {
                            Button("Koble til") {
                                if let url = model.api.url("/settings/konto") { openURL(url) }
                            }
                            .buttonStyle(.webPrimary)
                            .disabled(busy || !enabled)
                            .help("Åpner Konto i nettleseren, der du logger inn med Skjold.")
                        }
                    }
                }
            }
        }
        .task { link = try? await model.api.macSkjoldLink() }
        .confirmationDialog("Koble fra Skjold-kontoen?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Koble fra", role: .destructive) { Task { await unlink() } }
            Button("Avbryt", role: .cancel) {}
        } message: {
            Text("Du kan fortsatt logge inn med passord og passkeys.")
        }
    }

    private func linkedHelp(_ link: MacSkjoldLink) -> String {
        let label = model.serverInfo?.auth?.skjoldId.label
        let button = (label?.isEmpty == false ? label : nil) ?? "«Logg inn med Skjold»"
        let mail = link.email != nil && link.name != nil ? "\(link.email ?? "") · " : ""
        return "\(mail)koblet \(MacRelative.text(link.createdAt) ?? ""). Du kan logge inn med \(button)."
    }

    private func unlink() async {
        busy = true
        defer { busy = false }
        do {
            try await model.api.macSkjoldUnlink()
            link = try? await model.api.macSkjoldLink()
            router.show("Skjold-kontoen er koblet fra", tone: .success)
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }
}

/// «Velg figur» (AvatarSheet på web): forhåndsvisning, figurene og fargene.
private struct MacAvatarFigureSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let hasPhoto: Bool
    let onSave: (ProfileAvatar) async -> Void
    @State private var avatar = ProfileAvatar(value: MacAvatarFigureSheet.emoji[0], bg: MacAvatarFigureSheet.colors[0])
    @State private var saving = false

    static let emoji = ["🙂", "😎", "🦊", "🐻", "🐼", "🦁", "🐸", "🐙", "🦄", "🚀", "⚽", "🎸", "🌟", "🍕", "🐶", "🐱"]
    static let colors = ["#F0C46A", "#D9A441", "#7DD3A8", "#6EA8FE", "#B794F6", "#F78DA7", "#FF8A5B", "#5EC8D8"]

    var body: some View {
        WebDialog("Velg figur", width: 420, onClose: { dismiss() }) {
            HStack {
                Spacer()
                ProfileAvatarView(name: model.user?.username ?? "", avatarUrl: nil, avatar: avatar, size: 72)
                Spacer()
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 8), count: 7), alignment: .leading, spacing: 8) {
                ForEach(Self.emoji, id: \.self) { e in
                    let on = avatar.value == e
                    Button { avatar.value = e } label: {
                        Text(e)
                            .font(.system(size: 20))
                            .frame(width: 44, height: 44)
                            .background(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).fill(on ? WebUI.accentBase.opacity(0.14) : WebUI.surface3))
                            .overlay(RoundedRectangle(cornerRadius: WebUI.rMD, style: .continuous).strokeBorder(on ? WebUI.accentBase : WebUI.line, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .skjoldPlainButton()
                    .accessibilityLabel("Figur \(e)")
                }
            }
            HStack(spacing: 8) {
                ForEach(Self.colors, id: \.self) { c in
                    let on = avatar.bg == c
                    Button { avatar.bg = c } label: {
                        Circle()
                            .fill(Color(macHex: UInt32(c.dropFirst(), radix: 16) ?? 0xD9A441))
                            .frame(width: 28, height: 28)
                            .overlay(Circle().strokeBorder(on ? Color.white : .clear, lineWidth: 2))
                            .contentShape(Circle())
                    }
                    .skjoldPlainButton()
                    .accessibilityLabel("Farge \(c)")
                }
            }
            if hasPhoto {
                Text("Profilbildet ditt erstattes av figuren.").font(.web(WebUI.fsSmall)).foregroundStyle(WebUI.text2)
            }
        } footer: {
            Button("Avbryt") { dismiss() }.buttonStyle(.web)
            Button(saving ? "Lagrer …" : "Bruk figuren") {
                Task {
                    saving = true
                    await onSave(avatar)
                    saving = false
                    dismiss()
                }
            }
            .buttonStyle(.webPrimary)
            .disabled(saving)
            .keyboardShortcut(.defaultAction)
        }
        .onAppear {
            if let current = model.user?.avatar, current.kind == "emoji", !current.value.isEmpty {
                avatar = ProfileAvatar(value: current.value, bg: current.bg ?? Self.colors[0])
            }
        }
    }
}

// MARK: - Innlogging og sikkerhet

struct MacSignInPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.openURL) private var openURL

    var body: some View {
        let info = model.serverInfo
        let skjold = info?.auth?.skjoldId
        MacSettingsPageLayout(page: .innlogging) {
            MacSettingsGroup(title: "Passkeys", description: "Face ID, Touch ID, Windows Hello eller en sikkerhetsnøkkel i stedet for passord.") {
                if let account = info?.passkeyAccountURL {
                    MacSettingsRow(title: "Skjold-passkey",
                                   detail: "Serveren bruker passkeyen på Skjold-kontoen din. Den legges til og fjernes på Skjold-kontoen.") {
                        Button("Administrer") { openURL(account) }.buttonStyle(.webSmall)
                    }
                } else if info?.supportsPasskeys == true {
                    MacSettingsRow(title: "Passkeys på denne serveren",
                                   detail: "Legg til og fjern passkeys i nettleseren – den lagrer dem i passordbehandleren.") {
                        Button {
                            if let url = model.api.url("/settings/innlogging") { openURL(url) }
                        } label: {
                            Label("Åpne i nettleseren", systemImage: "arrow.up.right")
                        }
                        .buttonStyle(.webSmall)
                    }
                } else {
                    MacSettingsRow(title: "Passkeys", detail: "Ikke slått på på denne serveren.") {
                        MacAPill(text: "Av")
                    }
                }
            }
            MacSettingsGroup(title: "Koble til en enhet") {
                MacSettingsRow(title: "Godkjenn en kode",
                               detail: "Logg inn en TV, telefon eller nettleser med koden den viser – uten å skrive passord der.") {
                    Button { model.linkRequest = LinkRequest(code: nil) } label: {
                        Label("Skriv inn kode", systemImage: "link")
                    }
                    .buttonStyle(.web)
                }
            }
            MacSettingsGroup(title: "Logg inn med Skjold") {
                MacSettingsRow(title: (skjold?.label.isEmpty == false ? skjold?.label : nil) ?? "Logg inn med Skjold",
                               detail: skjold?.enabled == true
                                   ? "Knappen vises på innloggingen. Kontoen din kobles under Konto."
                                   : (model.isAdmin ? "Kobles til automatisk når serveren er koblet til Skjold Cloud." : "Ikke satt opp på denne serveren.")) {
                    MacAPill(text: skjold?.enabled == true ? "På" : "Av", tone: skjold?.enabled == true ? .green : .plain)
                    if model.isAdmin && skjold?.enabled != true {
                        Button("Koble til Skjold Cloud") { router.replace(.settings(.fjerntilgang)) }.buttonStyle(.webSmall)
                    }
                    if skjold?.enabled == true {
                        Button("Til Konto") { router.replace(.settings(.konto)) }.buttonStyle(.webSmall)
                    }
                }
            }
        }
    }
}

// MARK: - Enheter

struct MacDevicesPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @State private var all = false
    @State private var devices: [MacDeviceInfo]?
    @State private var error: String?
    @State private var household: MacHouseholdDevice?
    @State private var householdBusy = false
    @State private var revoking: MacDeviceInfo?

    var body: some View {
        MacSettingsPageLayout(page: .enheter) {
            if model.isAdmin {
                WebSeg(value: $all, options: [(false, "Mine"), (true, "Alle brukere")])
            }
        } content: {
            if let household {
                MacSettingsGroup(title: "Denne enheten") {
                    MacSettingsRow(title: "Del enheten med husstanden",
                                   detail: "Viser «Hvem ser på?» når Skjold åpnes, så alle kan bytte til sin egen profil uten passord.",
                                   disabledReason: household.canChange ? nil : "Bare en administrator kan dele en enhet med husstanden.") {
                        WebSwitch(isOn: Binding(get: { household.householdDevice }, set: { on in Task { await setHousehold(on) } }),
                                  label: "Del enheten med husstanden")
                            .disabled(householdBusy || !household.canChange)
                    }
                }
            }
            MacSettingsGroup(title: all ? "Alle innloggede enheter" : "Innloggede enheter", aside: devices.map { "\($0.count)" }) {
                if let devices {
                    if devices.isEmpty {
                        MacSettingsEmpty(title: "Ingen enheter")
                    } else {
                        ForEach(devices) { device in row(device) }
                    }
                } else if let error {
                    MacSettingsEmpty(title: "Kunne ikke hente enhetene", message: error)
                } else {
                    MacSettingsEmpty(title: "Laster …")
                }
            }
        }
        .task(id: all) { await load() }
        .task { household = try? await model.api.macHouseholdDevice() }
        .confirmationDialog(revoking.map { $0.current ? "Logge ut denne enheten (deg selv)?" : "Logge ut «\($0.name)»?" } ?? "",
                            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible, presenting: revoking) { device in
            Button("Logg ut", role: .destructive) { Task { await revoke(device) } }
            Button("Avbryt", role: .cancel) {}
        }
    }

    private func row(_ device: MacDeviceInfo) -> some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: device.symbol).font(.system(size: 14)).foregroundStyle(WebUI.text2)
                    Text(device.name).font(.web(WebUI.fsBody, .medium)).lineLimit(1)
                    if device.current { MacAPill(text: "Denne enheten", tone: .gold) }
                }
                Text([all ? device.username : nil, device.type, "sist brukt \(MacAgo.text(device.lastSeenAt))", device.ip]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.web(WebUI.fsSmall))
                    .foregroundStyle(WebUI.text2)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            Button("Logg ut") { revoking = device }.buttonStyle(.webSmallDanger)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(minHeight: 64)
    }

    private func load() async {
        do {
            devices = try await model.api.macDevices(all: all)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
            devices = nil
        }
    }

    private func setHousehold(_ on: Bool) async {
        householdBusy = true
        defer { householdBusy = false }
        do {
            household = try await model.api.macSetHouseholdDevice(on)
            await model.loadProfiles()
            router.show(on ? "Enheten deles nå med husstanden" : "Enheten deles ikke lenger", tone: .success)
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }

    private func revoke(_ device: MacDeviceInfo) async {
        revoking = nil
        do {
            if try await model.api.macRevokeDevice(device.id) {
                await model.logout()
                return
            }
            router.show("Enheten er logget ut", tone: .success)
            await load()
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }
}

// MARK: - Profiler

struct MacProfilesPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacRouter.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var users: [MacUserRow]?
    @State private var error: String?
    @State private var me: MacMe?
    @State private var pinOpen = false

    var body: some View {
        Group {
            if model.isAdmin {
                admin
            } else {
                mine
            }
        }
        .task {
            if model.isAdmin {
                do {
                    users = try await model.api.macUsers()
                } catch {
                    self.error = error.localizedDescription
                }
            } else {
                me = try? await model.api.macMe()
            }
        }
        .sheet(isPresented: $pinOpen) {
            MacPinSheet { pin in await setPin(pin) }
        }
    }

    private func openWeb() {
        if let url = model.api.url("/settings/profiler") { openURL(url) }
    }

    // Administratorer: alle profilene, med «Ny profil» og «Rediger» (skuffen åpnes i nettleseren).
    private var admin: some View {
        MacSettingsPageLayout(page: .profiler,
                              summary: "Husstandsprofiler i «Hvem ser på?». Barneprofiler ser bare innhold innenfor aldersgrensen.") {
            if model.profilesEnabled {
                Button("Bytt profil …") { model.showProfilePicker = true }.buttonStyle(.web)
            }
            Button { openWeb() } label: { Label("Ny profil", systemImage: "plus") }.buttonStyle(.webPrimary)
        } content: {
            MacSettingsGroup(title: "Profiler", aside: users.map { "\($0.count)" }) {
                if let users {
                    ForEach(users) { user in
                        MacSettingsMediaRow {
                            ProfileAvatarView(name: user.name, avatarUrl: user.avatarUrl, avatar: user.avatar, size: 40)
                        } title: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Text(user.name)
                                    if user.id == model.user?.id { Text("(deg)").foregroundStyle(WebUI.text3) }
                                }
                                badges(user)
                            }
                        } control: {
                            Button("Rediger") { openWeb() }.buttonStyle(.webSmall)
                        }
                    }
                } else if let error {
                    MacSettingsEmpty(title: "Kunne ikke laste", message: error)
                } else {
                    MacSettingsEmpty(title: "Laster …")
                }
            }
        }
    }

    private func badges(_ user: MacUserRow) -> some View {
        HStack(spacing: 6) {
            if user.isAdmin {
                MacAPill(text: "Administrator", tone: .gold)
            } else if user.isKid {
                MacAPill(text: "Barn · maks \(user.maxRating == "A" ? "A" : "\(user.maxRating ?? "7") år")", tone: .green)
            } else {
                MacAPill(text: "Bruker")
            }
            if user.hasPin { MacAPill(text: "PIN") }
            if user.inHousehold == false { MacAPill(text: "Ikke i husstanden") }
            if user.active == false { MacAPill(text: "Deaktivert", tone: .red) }
        }
    }

    // Andre brukere: sin egen profil, PIN-koden og husstanden.
    private var mine: some View {
        MacSettingsPageLayout(page: .profiler) {
            if model.profilesEnabled {
                Button("Bytt profil …") { model.showProfilePicker = true }.buttonStyle(.web)
            }
        } content: {
            MacSettingsGroup(title: "Din profil") {
                MacSettingsMediaRow(leading: { CurrentProfileAvatar(size: 40) },
                                    title: { Text(model.user?.displayName ?? "–") },
                                    detail: "Bilde og navn endres under Konto.",
                                    control: { Button("Til Konto") { router.replace(.settings(.konto)) }.buttonStyle(.webSmall) })
                MacSettingsRow(title: "PIN-kode",
                               detail: me?.hasPin == true ? "Profilen er beskyttet med en PIN-kode." : "Fire sifre som må skrives inn når noen bytter til profilen din.") {
                    Button(me?.hasPin == true ? "Endre" : "Legg til") { pinOpen = true }.buttonStyle(.webSmall)
                    if me?.hasPin == true {
                        Button("Fjern") { Task { await setPin(nil) } }.buttonStyle(.webSmallGhost)
                    }
                }
            }
            if !model.profiles.isEmpty {
                MacSettingsGroup(title: "Husstanden") {
                    ForEach(model.profiles) { profile in
                        MacSettingsMediaRow {
                            ProfileAvatarView(profile: profile, size: 36)
                        } title: {
                            Text(profile.name)
                        } control: {
                            if profile.isKid { MacAPill(text: "Barn", tone: .green) }
                            if profile.hasPin { MacAPill(text: "PIN") }
                        }
                    }
                }
            }
        }
    }

    private func setPin(_ pin: String?) async {
        guard let id = model.user?.id else { return }
        do {
            try await model.api.macUpdateProfile(id, ["pin": pin.map(MacJSON.string) ?? .null])
            me = try? await model.api.macMe()
            router.show(pin == nil ? "PIN-koden er fjernet" : "PIN-koden er lagret", tone: .success)
            pinOpen = false
        } catch {
            router.show(error.localizedDescription, tone: .error)
        }
    }
}

/// «PIN-kode» (Sheet på web): fire sifre.
private struct MacPinSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (String) async -> Void
    @State private var pin = ""

    private var valid: Bool { pin.count == 4 && pin.allSatisfy(\.isNumber) }

    var body: some View {
        WebDialog("PIN-kode", width: 420, onClose: { dismiss() }) {
            WebFieldGroup(label: "Ny PIN-kode (fire sifre)") {
                WebTextField(label: "Ny PIN-kode",
                             text: Binding(get: { pin }, set: { pin = String($0.filter(\.isNumber).prefix(4)) }),
                             prompt: "••••", secure: false, width: nil, mono: true,
                             onSubmit: { if valid { Task { await onSave(pin) } } })
            }
        } footer: {
            Button("Avbryt") { dismiss() }.buttonStyle(.web)
            Button("Lagre") { Task { await onSave(pin) } }
                .buttonStyle(.webPrimary)
                .disabled(!valid)
                .keyboardShortcut(.defaultAction)
        }
    }
}
#endif
