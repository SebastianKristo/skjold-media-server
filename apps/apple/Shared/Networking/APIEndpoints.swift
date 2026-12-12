import Foundation

private func p(_ id: String) -> String { APIClient.pathComponent(id) }

enum ItemSort: String, CaseIterable, Identifiable, Sendable {
    case title, year, added, rating, played, random

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: "Tittel"
        case .year: "Utgivelsesår"
        case .added: "Nylig lagt til"
        case .rating: "Vurdering"
        case .played: "Sist sett"
        case .random: "Tilfeldig"
        }
    }

    var defaultAscending: Bool { self == .title }
}

struct ItemQuery: Hashable, Sendable {
    var libraryId: String?
    var types: [String] = []
    var genre: String?
    /// «Mer fra <studio>» (iPhone-detaljsiden): bare titler fra dette studioet.
    var studio: String?
    var search: String?
    var sort: ItemSort = .title
    var ascending = true
    var unplayedOnly = false
    var favoritesOnly = false
    var limit = 100
    var offset = 0

    var queryItems: [URLQueryItem] {
        var q: [URLQueryItem] = []
        if let libraryId { q.append(.init(name: "libraryId", value: libraryId)) }
        if !types.isEmpty { q.append(.init(name: "type", value: types.joined(separator: ","))) }
        if let genre { q.append(.init(name: "genre", value: genre)) }
        if let studio, !studio.isEmpty { q.append(.init(name: "studio", value: studio)) }
        if let search, !search.isEmpty { q.append(.init(name: "search", value: search)) }
        q.append(.init(name: "sort", value: sort.rawValue))
        q.append(.init(name: "order", value: ascending ? "asc" : "desc"))
        if unplayedOnly { q.append(.init(name: "unplayed", value: "1")) }
        if favoritesOnly { q.append(.init(name: "favorite", value: "1")) }
        q.append(.init(name: "limit", value: String(limit)))
        q.append(.init(name: "offset", value: String(offset)))
        return q
    }
}

private struct LoginBody: Encodable {
    var username: String
    var password: String
    var deviceName: String?
    var deviceType: String?
}

private struct SetupBody: Encodable {
    var username: String
    var password: String
    var serverName: String?
}

private struct DeviceStartBody: Encodable { var deviceName: String; var deviceType: String }
private struct ExchangeBody: Encodable { var code: String; var deviceName: String; var deviceType: String }

private struct PasswordBody: Encodable { var currentPassword: String; var newPassword: String }
private struct IdentifyBody: Encodable { var tmdbId: Int }

private struct UserRatingBody: Encodable { var rating: Int? }
private struct UserRatingResponse: Decodable { var rating: Double? }

/// Trailer eller ekstramateriale (`GET /api/items/:id/extras`). Spilles som et vanlig element (`model.play(id)`).
struct ItemExtra: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var kind: String
    var runtime: Double?
    var thumbUrl: String?

    var kindLabel: String {
        switch kind {
        case "trailer": "Trailer"
        case "behindTheScenes": "Bak kulissene"
        case "deletedScene": "Slettet scene"
        case "featurette": "Featurette"
        case "interview": "Intervju"
        case "short": "Kortfilm"
        default: "Ekstra"
        }
    }
}
private struct SegmentBody: Encodable { var type: String; var start: Double; var end: Double }
private struct SegmentsBody: Encodable { var segments: [SegmentBody] }
private struct DownloadBody: Encodable { var itemId: String; var quality: String; var audioIndex: Int?; var deleteWatched: Bool? }
private struct SubtitlePatch: Encodable { var offsetMs: Int }
private struct DeleteWatchedBody: Encodable { var deleteWatched: Bool }
private struct SubtitleDownloadBody: Encodable { var provider: String; var id: FlexibleID }

/// Decodes either a single object or an array of objects (POST /api/downloads).
private struct OneOrMany<T: Decodable>: Decodable {
    var values: [T]
    init(from decoder: Decoder) throws {
        if let many = try? [T](from: decoder) {
            values = many
        } else {
            values = [try T(from: decoder)]
        }
    }
}

extension APIClient {
    // MARK: System & auth

    func systemInfo() async throws -> SystemInfo {
        try await get("/api/system/info")
    }

    /// Adressene til serveren (lokal forbindelse, ServerRoutes.swift). Krever innlogging; 404 på eldre servere.
    func endpoints() async throws -> ServerEndpoints {
        try await get("/api/system/endpoints")
    }

    func login(username: String, password: String, deviceName: String, deviceType: String) async throws -> AuthResponse {
        try await send("POST", "/api/auth/login",
                       body: LoginBody(username: username, password: password, deviceName: deviceName, deviceType: deviceType))
    }

    func setup(username: String, password: String, serverName: String?) async throws -> AuthResponse {
        try await send("POST", "/api/setup", body: SetupBody(username: username, password: password, serverName: serverName))
    }

    // MARK: Passwordless sign-in (v2)

    /// New device: ask for a code + QR to show («Logg inn med kode»).
    func deviceLoginStart(deviceName: String, deviceType: String) async throws -> DeviceLoginStart {
        try await send("POST", "/api/auth/device/start", body: DeviceStartBody(deviceName: deviceName, deviceType: deviceType))
    }

    func deviceLoginPoll(pollToken: String) async throws -> DeviceLoginPoll {
        try await get("/api/auth/device/poll", query: [URLQueryItem(name: "pollToken", value: pollToken)])
    }

    /// Signed-in device: what is asking to be approved.
    func deviceLoginInfo(code: String) async throws -> DeviceLoginInfo {
        try await get("/api/auth/device/\(p(code))")
    }

    func approveDeviceLogin(code: String) async throws {
        try await perform("POST", "/api/auth/device/\(p(code))/approve")
    }

    func denyDeviceLogin(code: String) async throws {
        try await perform("POST", "/api/auth/device/\(p(code))/deny")
    }

    /// One-time code from the browser flow (`skjold://auth?code=…`) → session token.
    func exchangeLoginCode(_ code: String, deviceName: String, deviceType: String) async throws -> AuthResponse {
        try await send("POST", "/api/auth/exchange", body: ExchangeBody(code: code, deviceName: deviceName, deviceType: deviceType))
    }

    func logout() async throws {
        try await perform("POST", "/api/auth/logout")
    }

    func me() async throws -> User {
        try await get("/api/me")
    }

    func updatePreferences(_ preferences: Preferences) async throws -> User {
        try await send("PATCH", "/api/me/preferences", body: preferences)
    }

    func changePassword(current: String, new: String) async throws {
        try await perform("POST", "/api/me/password", body: PasswordBody(currentPassword: current, newPassword: new))
    }

    func devices() async throws -> [DeviceSession] {
        try await get("/api/devices")
    }

    func qualities() async throws -> [QualityProfile] {
        try await get("/api/qualities")
    }

    // MARK: Browsing

    func home() async throws -> HomeResponse {
        try await get("/api/home")
    }

    /// `from`/`to` as yyyy-MM-dd; `mine` keeps shows the user watches or has favourited.
    func calendar(from: String, to: String, mine: Bool) async throws -> CalendarResponse {
        try await get("/api/calendar", query: [
            URLQueryItem(name: "from", value: from),
            URLQueryItem(name: "to", value: to),
            URLQueryItem(name: "scope", value: mine ? "mine" : "all"),
            // dagene i brukerens tidssone, ikke datoen hos TV-kanalen
            URLQueryItem(name: "tz", value: TimeZone.current.identifier),
        ])
    }

    func libraries() async throws -> [Library] {
        try await get("/api/libraries")
    }

    func items(_ query: ItemQuery) async throws -> ItemsPage {
        try await get("/api/items", query: query.queryItems)
    }

    func item(_ id: String) async throws -> ItemDetail {
        let detail: ItemDetail = try await get("/api/items/\(p(id))")
        RecentDetails.shared.store(detail, key: recentKey(id))
        return detail
    }

    /// Detaljen som sist ble hentet for `id` (detaljsiden, forhåndslastet neste episode), når den er yngre enn
    /// `maxAge` sekunder. Spilleren starter med den i stedet for å vente på en ny `GET /api/items/:id`.
    func recentItem(_ id: String, maxAge: TimeInterval = 600) -> ItemDetail? {
        RecentDetails.shared.detail(key: recentKey(id), maxAge: maxAge)
    }

    /// Glemmer den lagrede detaljen (posisjonen eller «sett» har endret seg).
    func forgetRecentItem(_ id: String) {
        RecentDetails.shared.remove(key: recentKey(id))
    }

    /// Server + bruker + element: en annen profil har egen posisjon og eget «sett».
    private func recentKey(_ id: String) -> String {
        "\(baseURL.absoluteString)|\(token ?? "")|\(id)"
    }

    func children(_ id: String) async throws -> [ItemSummary] {
        try await get("/api/items/\(p(id))/children")
    }

    func similar(_ id: String) async throws -> [ItemSummary] {
        try await get("/api/items/\(p(id))/similar")
    }

    /// Trailere og ekstramateriale (`GET /api/items/:id/extras`), trailerne først.
    func extras(_ id: String) async throws -> [ItemExtra] {
        let list: LenientList<ItemExtra> = try await get("/api/items/\(p(id))/extras")
        return list.values
    }

    /// Brukerens egen vurdering (1–10, klientene viser 1–5 stjerner), nil når den ikke er satt.
    func userRating(_ id: String) async throws -> Int? {
        let response: UserRatingResponse = try await get("/api/items/\(p(id))/rating")
        return response.rating.map { Int($0.rounded()) }
    }

    /// Setter (1–10) eller fjerner (nil) brukerens vurdering.
    func setUserRating(_ id: String, _ rating: Int?) async throws {
        let _: UserRatingResponse = try await send("PUT", "/api/items/\(p(id))/rating", body: UserRatingBody(rating: rating))
    }

    func genres(type: String) async throws -> [Genre] {
        try await get("/api/genres", query: [URLQueryItem(name: "type", value: type)])
    }

    /// «Anbefalt» på biblioteksiden i det utvidede oppsettet (Begynn å se, Gjenoppdag, Mer i <sjanger> …).
    func libraryRows(type: String) async throws -> [LibraryRow] {
        let response: LibraryRowsResponse = try await get("/api/recommended", query: [
            URLQueryItem(name: "type", value: type),
            URLQueryItem(name: "layout", value: "extended"),
        ])
        return response.rows
    }

    func search(_ text: String) async throws -> SearchResults {
        try await get("/api/search", query: [URLQueryItem(name: "q", value: text)])
    }

    func person(_ id: String) async throws -> PersonDetail {
        try await get("/api/people/\(p(id))")
    }

    func setPlayed(_ id: String, _ played: Bool) async throws -> UserData {
        forgetRecentItem(id)
        return try await send(played ? "POST" : "DELETE", "/api/items/\(p(id))/played")
    }

    /// «Fjern fra Nylig sett» (docs/API.md): bare radene endres.
    func hideWatched(_ id: String) async throws {
        try await perform("POST", "/api/items/\(p(id))/hide-watched")
    }

    /// «Fjern fra Fortsett å se»: glemmer den lagrede posisjonen.
    func hideResume(_ id: String) async throws {
        forgetRecentItem(id)
        try await perform("POST", "/api/items/\(p(id))/hide-resume")
    }

    func setFavorite(_ id: String, _ favorite: Bool) async throws -> UserData {
        try await send(favorite ? "POST" : "DELETE", "/api/items/\(p(id))/favorite")
    }

    // MARK: Admin metadata

    func identifySearch(_ id: String, query: String, year: Int?) async throws -> [IdentifyResult] {
        var q = [URLQueryItem(name: "q", value: query)]
        if let year { q.append(URLQueryItem(name: "year", value: String(year))) }
        return try await get("/api/items/\(p(id))/identify", query: q)
    }

    func identify(_ id: String, tmdbId: Int) async throws -> ItemDetail {
        try await send("POST", "/api/items/\(p(id))/identify", body: IdentifyBody(tmdbId: tmdbId))
    }

    func refreshMetadata(_ id: String) async throws -> ItemDetail {
        try await send("POST", "/api/items/\(p(id))/refresh")
    }

    func updateItem(_ id: String, _ patch: ItemPatch) async throws -> ItemDetail {
        try await send("PATCH", "/api/items/\(p(id))", body: patch)
    }

    func segments(_ id: String) async throws -> [MediaSegment] {
        try await get("/api/items/\(p(id))/segments")
    }

    func saveSegments(_ id: String, _ segments: [MediaSegment]) async throws {
        let body = SegmentsBody(segments: segments.map { SegmentBody(type: $0.type.rawValue, start: $0.start, end: $0.end) })
        try await perform("PUT", "/api/items/\(p(id))/segments", body: body)
    }

    func detectSegments(_ id: String) async throws {
        try await perform("POST", "/api/items/\(p(id))/detect-segments")
    }

    // MARK: Playback

    func playback(_ id: String, _ request: PlaybackRequest) async throws -> PlaybackInfo {
        try await send("POST", "/api/items/\(p(id))/playback", body: request)
    }

    func reportProgress(_ report: ProgressReport) async throws {
        forgetRecentItem(report.itemId)
        try await perform("POST", "/api/playback/progress", body: report)
    }

    func stopHLS(_ sessionId: String) async throws {
        try await perform("DELETE", "/api/hls/\(p(sessionId))")
    }

    // MARK: Subtitles

    /// Raw text of a subtitle file (WebVTT).
    func text(_ path: String) async throws -> String {
        let data = try await self.data("GET", path)
        return String(decoding: data, as: UTF8.self)
    }

    func setSubtitleOffset(_ id: String, offsetMs: Int) async throws {
        try await perform("PATCH", "/api/subtitles/\(p(id))", body: SubtitlePatch(offsetMs: offsetMs))
    }

    func searchSubtitles(_ itemId: String, languages: [String]) async throws -> [SubtitleSearchResult] {
        try await get("/api/items/\(p(itemId))/subtitles/search",
                      query: [URLQueryItem(name: "language", value: languages.joined(separator: ","))])
    }

    func downloadSubtitle(_ itemId: String, result: SubtitleSearchResult) async throws -> SubtitleTrack {
        try await send("POST", "/api/items/\(p(itemId))/subtitles/download",
                       body: SubtitleDownloadBody(provider: result.provider, id: result.remoteId))
    }

    // MARK: Downloads

    func createDownload(itemId: String, quality: String, audioIndex: Int?, deleteWatched: Bool? = nil) async throws -> [DownloadJob] {
        let wrapper: OneOrMany<DownloadJob> = try await send("POST", "/api/downloads",
                                                            body: DownloadBody(itemId: itemId, quality: quality, audioIndex: audioIndex,
                                                                               deleteWatched: deleteWatched))
        return wrapper.values
    }

    func downloadJob(_ id: String) async throws -> DownloadJob {
        try await get("/api/downloads/\(p(id))")
    }

    func setDownloadDeleteWatched(_ id: String, _ on: Bool) async throws {
        try await perform("PATCH", "/api/downloads/\(p(id))", body: DeleteWatchedBody(deleteWatched: on))
    }

    func deleteDownload(_ id: String) async throws {
        try await perform("DELETE", "/api/downloads/\(p(id))")
    }
}

// MARK: - Sonarr / Radarr (docs/ARR.md)

extension APIClient {
    /// «Ikke i biblioteket»: Sonarr/Radarr lookup through Skjold. `type` = movie | show | all.
    func arrSearch(_ text: String, type: String = "all") async throws -> ArrSearchResults {
        try await get("/api/arr/search", query: [URLQueryItem(name: "q", value: text), URLQueryItem(name: "type", value: type)])
    }

    /// Seasons and episodes with status per episode.
    func arrShow(tvdbId: Int) async throws -> ArrShowDetail {
        try await get("/api/arr/show/\(tvdbId)")
    }

    /// Request / download a movie, a show (seasons) or single episodes. Tolerates an empty or unexpected body.
    @discardableResult
    func arrRequest(_ body: ArrRequestBody) async throws -> ArrRequestResult {
        let data = try await self.data("POST", "/api/arr/requests", body: body)
        return (try? JSONDecoder().decode(ArrRequestResult.self, from: data)) ?? ArrRequestResult()
    }

    func arrRequests(mine: Bool = true) async throws -> [ArrRequestEntry] {
        let list: LenientList<ArrRequestEntry> = try await get("/api/arr/requests",
                                                               query: mine ? [URLQueryItem(name: "mine", value: "1")] : [])
        return list.values
    }

    func deleteArrRequest(_ id: String) async throws {
        try await perform("DELETE", "/api/arr/requests/\(APIClient.pathComponent(id))")
    }

    /// Admin: remove an entry from the Sonarr/Radarr queue.
    func deleteArrQueueItem(kind: String, id: String) async throws {
        try await perform("DELETE", "/api/arr/queue/\(APIClient.pathComponent(kind))/\(APIClient.pathComponent(id))")
    }

    /// The server's Sonarr + Radarr download queue («På serveren»).
    func arrQueue() async throws -> [ArrQueueItem] {
        let list: LenientList<ArrQueueItem> = try await get("/api/arr/queue")
        return list.values
    }
}

// MARK: - Household profiles (docs/PROFILES.md)

extension APIClient {
    /// Only answers on a household device (403 otherwise).
    func profiles() async throws -> [Profile] {
        let list: LenientList<Profile> = try await get("/api/profiles")
        return list.values
    }

    /// New token for the same device. Maps `401 { error: "pin" }` to `.wrongPin` and the lock-out to `.locked`.
    func switchProfile(_ id: String, pin: String?) async throws -> AuthResponse {
        let request = try makeRequest("POST", "/api/profiles/\(APIClient.pathComponent(id))/switch", body: ProfileSwitchBody(pin: pin))
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = object?["error"] as? String
        let message = object?["message"] as? String
        switch status {
        case 200..<300:
            do {
                return try JSONDecoder().decode(AuthResponse.self, from: data)
            } catch {
                throw APIError.decoding("Mangler token for profilen.")
            }
        case 401 where code == "pin" || pin != nil:
            throw ProfileSwitchError.wrongPin
        case 401:
            throw APIError.unauthorized
        case 423, 429:
            throw ProfileSwitchError.locked(message ?? (code != "pin" ? code : nil))
        case 404:
            throw APIError.notFound
        default:
            throw ProfileSwitchError.failed(message ?? code ?? "Kunne ikke bytte profil (\(status)).")
        }
    }

    /// Admin: new household profile without password.
    func createProfile(_ body: NewProfileBody) async throws {
        try await perform("POST", "/api/profiles", body: body)
    }
}

/// Siste `ItemDetail` per element, i minnet. Gjør at «Spill av» fra detaljsiden og neste episode slipper en ekstra
/// runde mot serveren før avspillingen kan bestilles. Fremdrift og «sett»/«usett» fjerner elementet, så en
/// gjenopptakelse aldri starter fra en gammel posisjon.
final class RecentDetails: @unchecked Sendable {
    static let shared = RecentDetails()

    private let lock = NSLock()
    private var entries: [String: (detail: ItemDetail, at: Date)] = [:]

    func store(_ detail: ItemDetail, key: String) {
        lock.withLock {
            if entries.count > 40 {
                let cutoff = Date().addingTimeInterval(-600)
                entries = entries.filter { $0.value.at > cutoff }
            }
            entries[key] = (detail, Date())
        }
    }

    func detail(key: String, maxAge: TimeInterval) -> ItemDetail? {
        lock.withLock {
            guard let entry = entries[key], Date().timeIntervalSince(entry.at) <= maxAge else { return nil }
            return entry.detail
        }
    }

    func remove(key: String) {
        lock.withLock { entries[key] = nil }
    }
}

// MARK: - Raskere lasting

/// Henter bare når `condition` er sann; feil (også avbrudd) gir nil. Brukes med `async let`, så uavhengige
/// forespørsler går samtidig i stedet for etter hverandre.
func fetchIf<T>(_ condition: Bool, _ fetch: () async throws -> T) async -> T? {
    guard condition else { return nil }
    return try? await fetch()
}

/// Husker når en side sist ble lastet. `.task(id: model.libraryVersion)` kjører hver gang siden vises igjen (tilbake
/// fra en underside); med denne hoppes lastingen over når versjonen er den samme og dataene er ferske.
/// Ny versjon (avspilling, «sett», endringer i biblioteket) eller eldre enn `maxAge` sekunder gir ny lasting.
/// Dra for å oppdatere kaller `load()` direkte og laster alltid.
/// `key` er resten av det sidene laster etter (filter, sortering, modus); en annen nøkkel gir alltid ny lasting.
struct LoadStamp: Equatable {
    private(set) var version: Int?
    private(set) var key: AnyHashable?
    private(set) var at: Date = .distantPast

    func isFresh(_ version: Int, key: AnyHashable? = nil, maxAge: TimeInterval = 60) -> Bool {
        self.version == version && self.key == key && Date().timeIntervalSince(at) < maxAge
    }

    mutating func mark(_ version: Int, key: AnyHashable? = nil) {
        self.version = version
        self.key = key
        at = Date()
    }
}
