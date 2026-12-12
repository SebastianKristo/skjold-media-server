import Foundation
import Observation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case home, movies, shows, search, downloads, settings, libraries, discover, calendar, party, livetv

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Hjem"
        case .movies: "Filmer"
        case .shows: "Serier"
        case .search: "Søk"
        case .downloads: "Nedlastinger"
        case .settings: "Innstillinger"
        case .libraries: "Biblioteker"
        case .discover: "For deg"
        case .calendar: "Kalender"
        case .party: "Se sammen"
        case .livetv: "Direkte-TV"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .movies: "film"
        case .shows: "tv"
        case .search: "magnifyingglass"
        case .downloads: "arrow.down.circle"
        case .settings: "gearshape"
        case .libraries: "books.vertical"
        case .discover: "sparkles"
        case .calendar: "calendar"
        case .party: "person.2"
        case .livetv: "dot.radiowaves.left.and.right"
        }
    }
}

/// App-wide state: server, session, preferences, connectivity, downloads.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case launching, needsServer, needsLogin, ready
    }

    private(set) var phase: Phase = .launching
    private(set) var serverURL: URL?
    private(set) var serverInfo: SystemInfo?
    private(set) var token: String?
    private(set) var user: User?
    private(set) var qualities: [QualityProfile] = QualityProfile.defaults

    var selectedTab: AppTab = .home
    /// iPhone: Direkte-TV som ark (åpnes fra profilmenyen; fanelinjen har ikke plass til en sjette fane).
    var showLiveTV = false
    /// Bumped whenever watched state / metadata changes so screens reload.
    var libraryVersion = 0
    /// Tittelen i spilleren (PlayerTitleLinks.swift): en side appen bak spilleren skal åpne. Navigasjonen som viser
    /// siden (TabRoot, TV-stakkene, Mac-ruteren) tar den og setter den tilbake til nil.
    var openItemRequest: OpenItemRequest?
    /// «Koble til en enhet» opened from a `skjold://link?code=…` link; shown once signed in.
    var linkRequest: LinkRequest?

    /// Household profiles of this device (empty when the device is not a household device or the server has none).
    private(set) var profiles: [Profile] = []
    /// «Hvem ser på?» is showing (after sign-in on household devices, or from the avatar / «Bytt profil»).
    var showProfilePicker = false
    /// Oppsettveiviseren for serveren (Screens/ServerSetupWizard.swift, Mac/MacSetupWizard.swift) vises i stedet for
    /// appen: rett etter at administratoren er opprettet, og fra «Kjør veiviseren» i innstillingene. Ikke på Apple TV.
    var showSetupWizard = false

    /// «Prøv uten server»: eksempelinnhold fra demo-serveren i appen (Shared/Demo). Adresse, token og bruker lagres
    /// aldri, så neste oppstart begynner på oppsettet igjen.
    private(set) var isDemo = false

    /// Testkrok for skjermbilder fra simulatoren (.github/workflows/apple-skjermbilder.yml i skjold-media-server):
    /// `-SkjoldOpen item:<id> | person:<id> | seeAll:shows | seeAll:movies | search | home`. Hentes én gang av Hjem
    /// (`takeLaunchRoute()`). Uten startargumentet er den tom og gjør ingenting – også i utgivelsesbygg.
    @ObservationIgnored private var launchRoute = UserDefaults.standard.string(forKey: "SkjoldOpen")

    /// Når appen sist startet en innlogging i nettleseren. `skjold://auth?code=…` godtas bare like etter, så en lenke
    /// fra en nettside eller en annen app ikke kan logge enheten inn på en fremmed konto.
    @ObservationIgnored private var webSignInStarted: Date?

    let network = NetworkMonitor()
    /// Lokal forbindelse: adressene til serveren og den som brukes nå (Networking/ServerRoutes.swift).
    let routes = ServerRoutes()
    let progressQueue = ProgressQueue()
    /// «Neste episode»: episoder på rad som har startet av seg selv (lever mellom spillerne, lagres ikke).
    let autoNext = AutoNextChain()
    #if !os(tvOS)
    let downloads = DownloadManager()
    #endif

    private static let serverKey = "serverURL"
    private static let userKey = "cachedUser"

    init() {
        if let saved = UserDefaults.standard.string(forKey: Self.serverKey) {
            if let url = URL(string: saved), url.scheme != nil, url.host() != nil {
                serverURL = url
            } else {
                // Ugyldig lagret adresse: nullstill, så appen viser oppsettet i stedet for å feile senere.
                StartupLog.warning("Lagret serveradresse kunne ikke leses og ble fjernet")
                UserDefaults.standard.removeObject(forKey: Self.serverKey)
            }
        }
        if let serverURL { routes.load(entered: serverURL) }
        routes.allowsLocal = { [weak self] in self?.network.isCellularOnly != true }
        routes.isEnabled = { [weak self] in self?.isDemo != true }
        routes.vpnActive = { [weak self] in self?.network.isVPN == true }
        routes.onRouteChange = { [weak self] info in
            guard let self, !self.isDemo else { return }
            // Svaret fra den nye ruten: riktig `isRemote` (kvaliteten) og eventuelt ny serverId.
            self.serverInfo = info
            if self.routes.learn(info) { self.migrateToken() }
        }
        let routeStore = routes
        APIClient.failover = { [weak routeStore] failed in
            await routeStore?.recover(after: failed)
        }
        network.onReconnect = { [weak self] in
            Task { await self?.refreshSession(routeMaxAge: 0) }
        }
        network.onPathChange = { [weak self] in
            self?.checkRoutes(maxAge: 0)
        }
        // Forgrunnen: kanskje på et annet nett enn sist. Mac blir «aktiv» ofte, så der holder det med en ny sjekk i minuttet.
        #if os(macOS)
        let foreground = NSApplication.didBecomeActiveNotification
        let foregroundMaxAge: TimeInterval = 60
        #else
        let foreground = UIApplication.willEnterForegroundNotification
        let foregroundMaxAge: TimeInterval = 0
        #endif
        _ = NotificationCenter.default.addObserver(forName: foreground, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkRoutes(maxAge: foregroundMaxAge) }
        }
        #if !os(tvOS)
        downloads.attach(to: self)
        #endif
        #if os(iOS)
        CastManager.shared.attach(model: self)
        #endif
        PartySession.shared.model = self
    }

    // MARK: Derived

    /// Klienten for neste forespørsel. Går til ruten ServerRoutes har valgt (lokal når den svarer), ellers den
    /// innskrevne adressen. Lages på nytt for hver forespørsel, så ruten byttes bare mellom forespørsler.
    var api: APIClient {
        let base = isDemo ? serverURL : (routes.active ?? serverURL)
        return APIClient(baseURL: base ?? URL(string: "http://localhost:7979")!, token: token)
    }

    var preferences: Preferences { user?.preferences ?? Preferences() }

    var isAdmin: Bool { user?.isAdmin == true }

    /// Sonarr/Radarr is set up on the server (`/api/system/info` → `arr`).
    var arrEnabled: Bool { serverInfo?.arr?.anyEnabled == true }

    /// «Last ned» / «Be om» buttons: arr is set up, the profile is not a kids profile, and either the user is an
    /// admin or the server lets users request content (`arr.requests`).
    var canRequestDownloads: Bool {
        guard arrEnabled, user?.isKid != true else { return false }
        return isAdmin || serverInfo?.arr?.requests == true
    }

    /// Admins (and auto-approved requests) download right away; others send a request.
    var requestVerb: String { isAdmin ? "Last ned" : "Be om" }

    /// Households: the server supports profiles and this device may switch between them.
    var profilesEnabled: Bool { serverInfo?.profiles?.enabled == true && !profiles.isEmpty }

    /// The profile this device uses right now (matches the signed-in user).
    var activeProfile: Profile? {
        profiles.first(where: { $0.id == user?.id }) ?? profiles.first(where: \.active)
    }

    /// Quality from preferences: cellular (NWPath.isExpensive) or remote access via the internet
    /// (`SystemInfo.isRemote`) use `qualityCellular`, otherwise `qualityWifi`.
    var preferredQuality: String {
        (network.isExpensive || serverInfo?.isRemote == true) ? preferences.qualityCellular : preferences.qualityWifi
    }

    static var deviceType: String {
        #if os(tvOS)
        "tvos"
        #elseif os(macOS)
        "macos"
        #else
        "ios"
        #endif
    }

    static var deviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }

    // MARK: Session lifecycle

    func bootstrap() async {
        guard phase == .launching else { return }
        StartupLog.step("bootstrap: start")
        // Testkrok: `-SkjoldDemo YES` starter demoen med en gang (skjermbilder fra simulatoren i CI).
        if UserDefaults.standard.bool(forKey: "SkjoldDemo") {
            StartupLog.step("bootstrap: demo (-SkjoldDemo)")
            LaunchHook.applyOrientation()
            startDemo()
            LaunchHook.openPostPlayIfAsked(model: self)
            LaunchHook.playIfAsked(model: self)
            LaunchHook.openLiveTVIfAsked(model: self)
            return
        }
        guard let serverURL else {
            StartupLog.step("bootstrap: ingen server lagret → oppsettet")
            phase = .needsServer
            return
        }
        StartupLog.step("bootstrap: leser token fra nøkkelringen")
        token = loadToken(for: serverURL)
        #if DEBUG
        // Testkrok (bare Debug): `-SkjoldTestToken <token>` logger inn uten nøkkelringen (oppstartstesten i CI, der et
        // ad hoc-signert bygg ellers får spørsmål om tilgang til nøkkelringen).
        if let testToken = UserDefaults.standard.string(forKey: "SkjoldTestToken"), !testToken.isEmpty {
            token = testToken
        }
        #endif
        guard token != nil else {
            StartupLog.step("bootstrap: ingen token → innlogging")
            phase = .needsLogin
            await routes.preferLocalAtLaunch()
            serverInfo = try? await api.systemInfo()
            if let serverInfo { routes.learn(serverInfo) }
            return
        }
        if let data = UserDefaults.standard.data(forKey: Self.userKey) {
            if let cached = try? JSONDecoder().decode(User.self, from: data) {
                user = cached
            } else {
                // Lagret bruker fra en eldre versjon som ikke kan leses: glem den, serveren sender den på nytt.
                StartupLog.warning("Bufret bruker kunne ikke leses og ble fjernet")
                UserDefaults.standard.removeObject(forKey: Self.userKey)
            }
        }
        // Hjemme: bruk den lokale adressen fra første forespørsel (høyst ca. 1,5 s, bare mot hjemmenettet). Ingen
        // kall ut av huset blokkerer oppstarten; den innskrevne / eksterne sjekkes etterpå i refreshSession.
        StartupLog.step("bootstrap: lokal forbindelse")
        await routes.preferLocalAtLaunch()
        StartupLog.step("bootstrap: innlogget → hovedvinduet")
        phase = .ready
        await refreshSession(routeMaxAge: 0)
        await loadProfiles(presentIfHousehold: true)
        StartupLog.step("bootstrap: økten er oppdatert")
    }

    /// Re-validates the token and refreshes user, server info and qualities. Silent when offline.
    /// `routeMaxAge`: sjekk rutene først når forrige sjekk er eldre enn dette (0 = alltid).
    func refreshSession(routeMaxAge: TimeInterval = 30) async {
        guard phase == .ready else { return }
        if !isDemo { await routes.evaluate(maxAge: routeMaxAge) }
        do {
            let info = try await api.systemInfo()
            serverInfo = info
            if !isDemo, routes.learn(info) { migrateToken() }
            let me = try await api.me()
            setUser(me)
            if !isDemo { await refreshEndpoints() }
            if let list = try? await api.qualities(), !list.isEmpty { qualities = list }
            // Demoen rører ikke køen med fremdrift eller nedlastingene fra en ekte server.
            guard !isDemo else { return }
            await flushProgress()
            #if !os(tvOS)
            downloads.resumePending()
            #endif
        } catch APIError.unauthorized {
            signOutLocally()
        } catch {
            // Offline or server unreachable: keep cached user so downloads keep working.
        }
    }

    /// Protocol choice under «Avanserte valg» on the connect screen.
    enum ConnectProtocol: String, CaseIterable, Identifiable, Sendable {
        case auto, https, http
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: "Auto"
            case .https: "HTTPS"
            case .http: "HTTP"
            }
        }
    }

    /// Connect screen entry point. `.auto` tries HTTPS, then HTTP, then Skjold's port 7979 –
    /// probed in parallel, the first working candidate in that order wins.
    @discardableResult
    func connect(host input: String, protocol proto: ConnectProtocol, port: Int?) async throws -> SystemInfo {
        let candidates = Self.candidateURLs(input, protocol: proto, port: port)
        guard !candidates.isEmpty else { throw APIError.invalidURL }
        let results: [Int: SystemInfo] = await withTaskGroup(of: (Int, SystemInfo?).self) { group in
            for (index, url) in candidates.enumerated() {
                group.addTask {
                    let info = await Self.probe(url)
                    return (index, info)
                }
            }
            var found: [Int: SystemInfo] = [:]
            for await (index, info) in group {
                if let info { found[index] = info }
            }
            return found
        }
        guard let best = results.keys.min(), let info = results[best] else {
            throw APIError.server(status: 0, message: "Fant ingen Skjold-server på denne adressen. Sjekk adressen, eller velg protokoll og port under Avanserte valg.")
        }
        return await finishConnect(url: candidates[best], info: info)
    }

    /// Asks a candidate address for /api/system/info, giving up after 6 seconds.
    nonisolated private static func probe(_ url: URL) async -> SystemInfo? {
        await withTaskGroup(of: SystemInfo?.self) { group in
            group.addTask { try? await APIClient(baseURL: url, token: nil).systemInfo() }
            group.addTask {
                try? await Task.sleep(for: .seconds(6))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Candidate base URLs for what the user typed, in priority order.
    nonisolated static func candidateURLs(_ input: String, protocol proto: ConnectProtocol, port: Int?) -> [URL] {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        var typedScheme: String?
        if let range = text.range(of: "://") {
            typedScheme = String(text[..<range.lowerBound]).lowercased()
            text = String(text[range.upperBound...])
        }
        guard let parsed = URLComponents(string: "http://" + text), let host = parsed.host, !host.isEmpty else { return [] }
        let path = parsed.path == "/" ? "" : parsed.path
        let chosenPort = port ?? parsed.port

        func make(_ scheme: String, _ port: Int?) -> URL? {
            var c = URLComponents()
            c.scheme = scheme
            c.host = host
            c.port = port
            c.path = path
            return c.url
        }

        var list: [URL?] = []
        let scheme: String? = proto == .auto ? typedScheme : proto.rawValue
        if let scheme {
            list.append(make(scheme, chosenPort))
            if chosenPort == nil, scheme == "http" { list.append(make("http", 7979)) }
        } else {
            list.append(make("https", chosenPort))
            list.append(make("http", chosenPort))
            if chosenPort == nil { list.append(make("http", 7979)) }
        }
        var seen = Set<String>()
        return list.compactMap { $0 }.filter { seen.insert($0.absoluteString).inserted }
    }

    /// Validates the address and stores it. Adds a scheme / default port when missing.
    @discardableResult
    func connect(to address: String) async throws -> SystemInfo {
        guard let url = Self.normalizeServerURL(address) else { throw APIError.invalidURL }
        let info = try await APIClient(baseURL: url, token: nil).systemInfo()
        return await finishConnect(url: url, info: info)
    }

    private func finishConnect(url: URL, info: SystemInfo) async -> SystemInfo {
        serverURL = url
        serverInfo = info
        UserDefaults.standard.set(url.absoluteString, forKey: Self.serverKey)
        // Tokenet under serverId gjenbrukes bare når adressen alt hører til serverens adressesett. En ny adresse som bare
        // påstår å ha samme serverId, får ikke tokenet (da logger brukeren inn på nytt).
        let knownAddress = info.serverId != nil && routes.addresses?.serverId == info.serverId
            && routes.addresses?.all.contains(where: { ServerRoutes.same($0, url) }) == true
        routes.connect(entered: url, info: info)
        token = knownAddress ? loadToken(for: url) : Keychain.token(for: url.absoluteString)
        if token != nil, !info.setupRequired {
            phase = .ready
            await refreshSession()
        } else {
            token = nil
            phase = .needsLogin
        }
        return info
    }

    func login(username: String, password: String) async throws {
        let response = try await api.login(username: username, password: password,
                                           deviceName: Self.deviceName, deviceType: Self.deviceType)
        completeSignIn(response)
    }

    func setupServer(username: String, password: String, serverName: String?) async throws {
        let response = try await api.setup(username: username, password: password, serverName: serverName)
        #if !os(tvOS)
        // Veiviseren kommer før vanlig innhold (settes før fasen blir .ready, så Hjem ikke blinker forbi).
        showSetupWizard = !isDemo
        #endif
        completeSignIn(response)
        serverInfo = try? await api.systemInfo()
    }

    /// «Kjør veiviseren» (bare administratorer).
    func runSetupWizard() {
        #if !os(tvOS)
        guard isAdmin, !isDemo, phase == .ready else { return }
        showSetupWizard = true
        #endif
    }

    /// «Gå til Skjold»: lukker veiviseren og henter servernavnet og bibliotekene på nytt.
    func finishSetupWizard() {
        showSetupWizard = false
        libraryVersion += 1
        Task {
            if let info = try? await api.systemInfo() { serverInfo = info }
        }
    }

    // MARK: Passwordless sign-in

    /// The code sign-in on this device was approved: store the token (fetch the user if the poll didn't include it).
    func completeDeviceLogin(token: String, user: User?) async throws {
        let resolved: User
        if let user {
            resolved = user
        } else {
            resolved = try await APIClient(baseURL: api.baseURL, token: token).me()
        }
        completeSignIn(AuthResponse(token: token, user: resolved))
    }

    /// Exchanges the one-time code from the browser flow for a session.
    func exchange(code: String) async throws {
        let response = try await api.exchangeLoginCode(code, deviceName: Self.deviceName, deviceType: Self.deviceType)
        completeSignIn(response)
    }

    /// `<server>/auth/app?redirect=skjold://auth&deviceName=…&method=passkey|skjold`.
    /// Koblet til Skjold Cloud: passkey går rett til `/api/auth/skjold/start?passkey=1`, så Cloud starter Face ID /
    /// Touch ID med en gang (universell Skjold-passkey, `login_hint=passkey`). Ellers serverens egne passkeys.
    func webSignInURL(_ method: WebSignInMethod) -> URL? {
        if method == .passkey, serverInfo?.usesUniversalPasskey == true {
            return api.url("/api/auth/skjold/start", query: [
                URLQueryItem(name: "redirect", value: "skjold://auth"),
                URLQueryItem(name: "passkey", value: "1"),
            ])
        }
        return api.url("/auth/app", query: [
            URLQueryItem(name: "redirect", value: "skjold://auth"),
            URLQueryItem(name: "deviceName", value: Self.deviceName),
            URLQueryItem(name: "deviceType", value: Self.deviceType),
            URLQueryItem(name: "method", value: method.rawValue),
        ])
    }

    #if os(iOS) || os(macOS)
    /// «Logg inn med passkey» / «Logg inn med Skjold»: the server's web page in ASWebAuthenticationSession,
    /// then POST /api/auth/exchange with the returned code. Throws CancellationError when the user closes it.
    func signInInBrowser(_ method: WebSignInMethod) async throws {
        guard let url = webSignInURL(method) else { throw APIError.invalidURL }
        webSignInStarted = Date()
        let callback = try await WebAuthenticator.authenticate(url: url, callbackScheme: "skjold")
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = items.first(where: { $0.name == "error" })?.value, !error.isEmpty {
            throw APIError.server(status: 0, message: Self.webSignInErrorMessage(error))
        }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw APIError.server(status: 0, message: "Innloggingen ga ingen kode tilbake. Prøv igjen.")
        }
        try await exchange(code: code)
    }
    #endif

    private static func webSignInErrorMessage(_ code: String) -> String {
        switch code {
        case "access_denied", "cancelled", "canceled": "Innloggingen ble avbrutt."
        case "no_account", "user_not_found": "Fant ingen konto på serveren for denne innloggingen. Spør administratoren."
        default: code.contains(" ") ? code : "Innloggingen mislyktes (\(code))."
        }
    }

    /// `skjold://link?code=…` (approve another device), `skjold://auth?code=…` (browser sign-in that came back
    /// outside ASWebAuthenticationSession) and web links ending in `/link?code=…`.
    func handleOpenURL(_ url: URL) {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let code = components?.queryItems?.first(where: { $0.name.lowercased() == "code" })?.value
        let target: String
        if url.scheme?.lowercased() == "skjold" {
            target = (url.host() ?? url.pathComponents.dropFirst().first ?? "").lowercased()
        } else {
            target = url.pathComponents.contains(where: { $0.lowercased() == "se-sammen" }) ? "se-sammen" : url.lastPathComponent.lowercased()
        }
        // Demoen har verken «Se sammen» eller «Koble til en enhet».
        if isDemo, ["party", "se-sammen", "link"].contains(target) {
            DemoMode.presentUnavailableNotice()
            return
        }
        switch target {
        case "party", "se-sammen":
            // skjold://party?code=ABCD1234, skjold://se-sammen/ABCD1234 or <server>/se-sammen/ABCD1234 («Se sammen»).
            let raw = code ?? url.lastPathComponent
            let party = PartyCode.extract(from: raw)
            if party.count == PartyCode.length { PartySession.shared.pendingJoinCode = party }
        case "link":
            linkRequest = LinkRequest(code: code.map(DeviceCode.normalize))
        case "auth":
            guard let code, !code.isEmpty, phase == .needsLogin,
                  let started = webSignInStarted, Date().timeIntervalSince(started) < 15 * 60 else { return }
            webSignInStarted = nil
            Task { try? await exchange(code: code) }
        default:
            break
        }
    }

    private func completeSignIn(_ response: AuthResponse) {
        token = response.token
        storeToken(response.token)
        setUser(response.user)
        phase = .ready
        Task {
            await refreshSession(routeMaxAge: 0)
            await loadProfiles(presentIfHousehold: true)
        }
    }

    // MARK: Household profiles

    /// Loads the household profiles. `GET /api/profiles` only answers on household devices; anything else
    /// (older server, ordinary device) leaves the list empty and hides «Bytt profil».
    func loadProfiles(presentIfHousehold: Bool = false) async {
        guard phase == .ready, serverInfo?.profiles?.enabled == true else {
            profiles = []
            return
        }
        guard let list = try? await api.profiles() else { return }
        profiles = list
        if presentIfHousehold, list.count > 1 { showProfilePicker = true }
    }

    /// Switches this device to another profile: new token in AppModel + Keychain, then everything reloads.
    func switchProfile(_ profile: Profile, pin: String?) async throws {
        if profile.id == user?.id {
            showProfilePicker = false
            return
        }
        await flushProgress()
        // «Se sammen» belongs to the user – a new profile starts outside the room.
        await PartySession.shared.leave()
        let response = try await api.switchProfile(profile.id, pin: pin)
        token = response.token
        storeToken(response.token)
        setUser(response.user)
        selectedTab = .home
        showProfilePicker = false
        libraryVersion += 1
        await refreshSession()
        await loadProfiles()
    }

    func createProfile(_ body: NewProfileBody) async throws {
        try await api.createProfile(body)
        await loadProfiles()
    }

    /// Ber appen bak spilleren åpne en side (serie, sesong, episode eller film).
    func openItem(_ id: String) {
        openItemRequest = OpenItemRequest(itemId: id)
    }

    /// Ruten fra `-SkjoldOpen` (bare første gang); nil uten startargumentet.
    func takeLaunchRoute() -> LaunchHook.Route? {
        defer { launchRoute = nil }
        return launchRoute.flatMap(LaunchHook.Route.init)
    }

    // MARK: Demo («Prøv uten server»)

    /// Åpner appen med eksempelinnholdet. Ingenting lagres i UserDefaults eller nøkkelringen.
    func startDemo() {
        guard !isDemo else { return }
        PartySession.shared.clear()
        DemoServer.shared.reset()
        DemoMode.isActive = true
        isDemo = true
        serverURL = DemoMode.baseURL
        token = DemoMode.token
        serverInfo = try? JSONDecoder().decode(SystemInfo.self, from: DemoServer.shared.systemInfoJSON())
        user = try? JSONDecoder().decode(User.self, from: DemoServer.shared.userJSON())
        qualities = QualityProfile.defaults
        profiles = []
        showProfilePicker = false
        linkRequest = nil
        selectedTab = .home
        libraryVersion += 1
        phase = .ready
        Task { await refreshSession() }
    }

    /// «Avslutt demo»: tilbake til oppsettet, med den sist brukte ekte serveren (om noen) i adressefeltet.
    func exitDemo() {
        guard isDemo else { return }
        PartySession.shared.clear()
        isDemo = false
        DemoMode.isActive = false
        token = nil
        user = nil
        serverInfo = nil
        profiles = []
        showProfilePicker = false
        qualities = QualityProfile.defaults
        serverURL = UserDefaults.standard.string(forKey: Self.serverKey).flatMap { URL(string: $0) }
        if let serverURL { routes.load(entered: serverURL) }
        selectedTab = .home
        libraryVersion += 1
        phase = .needsServer
    }

    func logout() async {
        if isDemo {
            exitDemo()
            return
        }
        await PartySession.shared.leave()
        // Fremdrift som venter, sendes med brukerens eget token før det blir ugyldig (som ved profilbytte).
        await flushProgress()
        try? await api.logout()
        signOutLocally()
    }

    func signOutLocally() {
        if isDemo {
            exitDemo()
            return
        }
        storeToken(nil)
        PartySession.shared.clear()
        token = nil
        user = nil
        profiles = []
        showProfilePicker = false
        showSetupWizard = false
        UserDefaults.standard.removeObject(forKey: Self.userKey)
        phase = .needsLogin
    }

    func changeServer() {
        if isDemo {
            exitDemo()
            return
        }
        PartySession.shared.clear()
        showProfilePicker = false
        showSetupWizard = false
        phase = .needsServer
        selectedTab = .home
    }

    // MARK: Lokal forbindelse og tokenet

    /// Sjekker rutene i bakgrunnen (nettet endret, appen i forgrunnen).
    func checkRoutes(maxAge: TimeInterval) {
        guard !isDemo, serverURL != nil, phase != .launching else { return }
        Task {
            let before = routes.active
            await routes.evaluate(maxAge: maxAge)
            // Ny rute mens appen er innlogget: hent økten på nytt (kø med fremdrift, nedlastinger som venter).
            if phase == .ready, !ServerRoutes.same(before, routes.active) { await refreshSession(routeMaxAge: .infinity) }
        }
    }

    /// «Sjekk tilkoblingen» i Innstillinger: let på hjemmenettet på nytt og bytt til den lokale adressen hvis den finnes.
    func recheckConnection() {
        guard !isDemo, serverURL != nil, phase != .launching else { return }
        Task {
            let before = routes.active
            await routes.recheck()
            if phase == .ready, !ServerRoutes.same(before, routes.active) { await refreshSession(routeMaxAge: .infinity) }
        }
    }

    /// Henter adressene (`/api/system/endpoints`). Nye lokale adresser: sjekk rutene på nytt med en gang.
    private func refreshEndpoints() async {
        guard let endpoints = try? await api.endpoints() else { return }
        if routes.learn(endpoints), !routes.isLocal { checkRoutes(maxAge: 0) }
    }

    /// Nøkkelringen: tokenet ligger under `serverId` og gjelder alle adressene til serveren (samme server, samme
    /// token). Eldre versjoner lagret det under den innskrevne adressen; det flyttes når serverId er kjent.
    private var tokenAccount: String? {
        routes.addresses?.serverId ?? serverURL?.absoluteString
    }

    private func loadToken(for url: URL) -> String? {
        let legacy = url.absoluteString
        guard let id = routes.addresses?.serverId else { return Keychain.token(for: legacy) }
        if let token = Keychain.token(for: id) { return token }
        guard let old = Keychain.token(for: legacy) else { return nil }
        Keychain.setToken(old, for: id)
        Keychain.setToken(nil, for: legacy)
        StartupLog.step("token flyttet til serverId i nøkkelringen")
        return old
    }

    private func storeToken(_ value: String?) {
        guard !isDemo, let account = tokenAccount else { return }
        Keychain.setToken(value, for: account)
        // Ingen gamle kopier under adressen.
        if let legacy = serverURL?.absoluteString, legacy != account { Keychain.setToken(nil, for: legacy) }
    }

    /// serverId ble kjent nå: flytt tokenet fra adressen til serverId.
    private func migrateToken() {
        guard !isDemo, let token, let id = routes.addresses?.serverId else { return }
        if Keychain.token(for: id) != token { Keychain.setToken(token, for: id) }
        if let legacy = serverURL?.absoluteString, legacy != id, Keychain.token(for: legacy) != nil {
            Keychain.setToken(nil, for: legacy)
            StartupLog.step("token flyttet til serverId i nøkkelringen")
        }
    }

    private func setUser(_ user: User) {
        self.user = user
        guard !isDemo else { return }
        if let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: Self.userKey)
        }
    }

    static func normalizeServerURL(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let hadScheme = text.contains("://")
        if !hadScheme { text = "http://" + text }
        guard var components = URLComponents(string: text), let host = components.host, !host.isEmpty else { return nil }
        let isLocal = host.split(separator: ".").allSatisfy { Int($0) != nil } // IPv4
            || host.hasSuffix(".local") || !host.contains(".") || host.contains(":")
        if !hadScheme, !isLocal {
            components.scheme = "https" // public hostname (e.g. Cloudflare tunnel)
        } else if components.port == nil, components.scheme == "http", isLocal {
            components.port = 7979
        }
        if components.path == "/" { components.path = "" }
        return components.url
    }

    // MARK: Preferences

    func updatePreferences(_ change: (inout Preferences) -> Void) {
        guard var current = user else { return }
        change(&current.preferences)
        setUser(current)
        let preferences = current.preferences
        Task {
            if let updated = try? await api.updatePreferences(preferences) {
                setUser(updated)
            }
        }
    }

    // MARK: Playback

    func play(_ itemId: String, startPosition: Double? = nil, subtitleChoice: String? = nil,
              audioIndex: Int? = nil, mediaSourceId: String? = nil, partyCode: String? = nil) {
        #if os(iOS)
        // A Chromecast is connected: play on the TV (the phone is the remote). «Se sammen» always plays here.
        if CastManager.shared.isConnected, partyCode == nil, !isDemo {
            // Bare én avspilling: minispilleren stoppes når TV-en tar over (Cast-minikontrollen vises i stedet)
            MiniPlayer.shared.close()
            CastManager.shared.cast(itemId: itemId, startPosition: startPosition, subtitleChoice: subtitleChoice)
            return
        }
        #endif
        let request = PlayRequest(itemId: itemId, startPosition: startPosition, subtitleChoice: subtitleChoice,
                                  audioIndex: audioIndex, mediaSourceId: mediaSourceId, partyCode: partyCode)
        #if os(macOS)
        // Mac: spilleren åpnes inne i hovedvinduet, over skallet (MacPlayerHost i Player/MacPlayerView.swift).
        MacPlayerHost.shared.open(request, model: self)
        #else
        PlayerPresenter.shared.present(request, model: self)
        #endif
    }

    /// Sends a progress report; queues it for later when offline.
    /// `finishInBackground`: appen er på vei i bakgrunnen – be systemet om litt tid så rapporten rekker frem
    /// (ellers legges den i køen og sendes ved neste tilkobling).
    func reportProgress(_ report: ProgressReport, finishInBackground: Bool = false) {
        let api = self.api
        #if os(iOS) || os(tvOS)
        let assertion: BackgroundAssertion? = finishInBackground && !isDemo
            ? BackgroundAssertion(name: "Skjold-fremdrift", onExpire: { [weak self] in self?.progressQueue.enqueue(report) })
            : nil
        #endif
        Task {
            do {
                try await api.reportProgress(report)
                if report.event == "stop" { libraryVersion += 1 }
            } catch {
                if !isDemo { progressQueue.enqueue(report) }
                if report.event == "stop" { libraryVersion += 1 }
            }
            #if os(iOS) || os(tvOS)
            assertion?.end()
            #endif
        }
    }

    func flushProgress() async {
        guard !isDemo, !progressQueue.pending.isEmpty else { return }
        await progressQueue.flush(using: api)
        libraryVersion += 1
    }

    // MARK: Item actions

    func togglePlayed(_ item: ItemSummary) async {
        _ = try? await api.setPlayed(item.id, !item.userData.played)
        libraryVersion += 1
    }

    func toggleFavorite(_ item: ItemSummary) async {
        _ = try? await api.setFavorite(item.id, !item.userData.favorite)
        libraryVersion += 1
    }

    /// «Fjern fra Nylig sett»: tittelen (og serien til en episode) tas ut av radene til den sees igjen.
    func hideFromWatched(_ item: ItemSummary) async {
        try? await api.hideWatched(item.id)
        libraryVersion += 1
    }

    /// «Fjern fra Fortsett å se»: glemmer posisjonen (sett-merket står som før).
    func hideFromResume(_ item: ItemSummary) async {
        try? await api.hideResume(item.id)
        libraryVersion += 1
    }
}

#if os(iOS) || os(tvOS)
/// Litt ekstra tid fra systemet mens appen går i bakgrunnen. `onExpire` kjøres hvis tiden går ut før `end()`.
@MainActor
final class BackgroundAssertion {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    init(name: String, onExpire: @escaping @MainActor () -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                onExpire()
                self?.end()
            }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
#endif

/// En side spilleren ber appen åpne. `nonce` gjør at samme side kan bes om to ganger på rad.
struct OpenItemRequest: Equatable, Sendable {
    let itemId: String
    let nonce = UUID()
}
