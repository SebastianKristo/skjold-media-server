#if os(macOS)
import Foundation

// Endepunktene webklienten bruker, men som de andre Apple-klientene ikke trenger (web/src/api/*.ts, docs/API.md):
// biblioteksfaner, A–Å-skinnen, ekstramateriale, temamusikk, samlinger, aktivitet, vurderinger og apper.

/// Feltene i `/api/system/info` som bare Mac-appen (som webklienten) bruker.
struct MacSystemExtras: Decodable, Sendable {
    struct Engine: Decodable, Sendable { var mode: String? }
    struct LiveTV: Decodable, Sendable { var channels: Int? }
    struct FreeFilms: Decodable, Sendable { var enabled: Bool?; var visibility: String? }

    var engine: Engine?
    var liveTv: LiveTV?
    var freeFilms: FreeFilms?

    var liveChannels: Int { liveTv?.channels ?? 0 }
    var usesJellyfin: Bool { engine?.mode == "jellyfin" }

    /// «Gratis filmer» (docs/GRATIS-FILMER.md): bare når modulen er på og brukeren har tilgang.
    func freeFilmsVisible(isAdmin: Bool, isKid: Bool) -> Bool {
        guard freeFilms?.enabled == true, !isKid else { return false }
        return freeFilms?.visibility == "all" || isAdmin
    }
}

/// `/api/home` med rekkefølgen på Hjem-seksjonene (`sectionOrder`).
struct MacHomeResponse: Decodable, Sendable {
    var continueWatching: [ItemSummary]
    var nextUp: [ItemSummary]
    var rows: [HomeRow]
    var sectionOrder: [String]?
    /// «Nylig utgitte episoder» og «Nylig utgitte filmer» (nyere servere; tomme ellers).
    var recentlyReleasedEpisodes: [ItemSummary]
    var recentlyReleasedMovies: [ItemSummary]

    enum CodingKeys: String, CodingKey { case continueWatching, nextUp, rows, sectionOrder, recentlyReleasedEpisodes, recentlyReleasedMovies }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        continueWatching = c.value(.continueWatching, [])
        nextUp = c.value(.nextUp, [])
        recentlyReleasedEpisodes = c.value(.recentlyReleasedEpisodes, [])
        recentlyReleasedMovies = c.value(.recentlyReleasedMovies, [])
        rows = c.value(.rows, [])
        sectionOrder = c.optional(.sectionOrder)
    }
}

/// En rad i «Anbefalt» på biblioteksidene (`GET /api/recommended`).
struct MacRecommendedRow: Decodable, Identifiable, Sendable {
    var key: String
    var title: String
    /// Spørrestreng til Bibliotek-fanen, f.eks. «?tab=library&sort=added&order=desc».
    var seeAll: String?
    var items: [ItemSummary]
    var id: String { key }

    enum CodingKeys: String, CodingKey { case key, title, seeAll, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.value(.title, "")
        key = c.value(.key, title)
        seeAll = c.optional(.seeAll)
        items = c.value(.items, [])
    }
}

private struct MacRecommendedResponse: Decodable {
    var rows: [MacRecommendedRow]
}

/// A–Å-skinnen: første plass per bokstav i listen sortert på tittel.
struct MacLetterIndex: Decodable, Hashable, Sendable {
    var letter: String
    var offset: Int
    var count: Int
}

private struct MacLettersResponse: Decodable {
    var letters: [MacLetterIndex]
}

/// Trailere og ekstramateriale (`GET /api/items/:id/extras`).
struct MacExtra: Decodable, Identifiable, Hashable, Sendable {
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

/// Temamusikk (`GET /api/items/:id/theme`).
struct MacThemeInfo: Decodable, Sendable {
    var available: Bool
    var url: String?
    var title: String?
    var ownerId: String?
}

/// Samlinger (docs/API.md «Samlinger»).
struct MacCollection: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var kind: String
    var name: String
    var description: String?
    var count: Int
    var posterUrl: String?
    var posters: [String]
    var canEdit: Bool
    var contains: Bool?
    var items: [ItemSummary]

    enum CodingKeys: String, CodingKey { case id, kind, name, description, count, posterUrl, posters, canEdit, contains, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = c.value(.kind, "personal")
        name = c.value(.name, "")
        description = c.optional(.description)
        count = c.value(.count, 0)
        posterUrl = c.optional(.posterUrl)
        posters = c.value(.posters, [])
        canEdit = c.value(.canEdit, false)
        contains = c.optional(.contains)
        items = c.value(.items, [])
    }

    var isServer: Bool { kind == "server" }
}

struct MacCollectionsResponse: Decodable, Sendable {
    struct Server: Decodable, Sendable { var supported: Bool?; var canEdit: Bool? }
    var collections: [MacCollection]
    var server: Server?

    enum CodingKeys: String, CodingKey { case collections, server }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collections = c.value(.collections, [])
        server = c.optional(.server)
    }
}

/// Bakgrunnsoppgaver og avspillinger (aktivitetsknappen i toppfeltet, bare for administratorer).
struct MacTask: Decodable, Identifiable, Sendable {
    var id: String
    var title: String
    var progress: Double
    var status: String

    enum CodingKeys: String, CodingKey { case id, title, progress, status }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        title = c.value(.title, "Oppgave")
        progress = c.value(.progress, 0)
        status = c.value(.status, "")
    }

    var isRunning: Bool { ["running", "queued", "pending"].contains(status) }

    var statusLabel: String {
        switch status {
        case "queued": "I kø"
        case "pending": "Venter"
        case "running": "Kjører"
        case "completed", "done": "Fullført"
        case "failed": "Feilet"
        case "cancelled": "Avbrutt"
        default: status
        }
    }
}

struct MacPlaybackSession: Decodable, Identifiable, Sendable {
    var id: String
    var user: String?
    var itemId: String
    var device: String?
    var method: String?
    var active: Bool?
    var title: String?

    enum CodingKeys: String, CodingKey { case id, user, itemId, device, method, active, title }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        user = c.optional(.user)
        itemId = c.value(.itemId, "")
        device = c.optional(.device)
        method = c.optional(.method)
        active = c.optional(.active)
        title = c.optional(.title)
    }

    var methodLabel: String {
        switch method {
        case "direct": "Direkte"
        case "remux": "Remux"
        default: "Omkoding"
        }
    }
}

/// Appvelgeren («Skjold-tjenestene», `GET /api/apps`).
struct MacAppsResponse: Decodable, Sendable {
    struct App: Decodable, Identifiable, Sendable {
        var id: String
        var name: String?
        var color: String?
        var url: String?
        var description: String?
        var her: Bool?
    }
    var cloud_url: String?
    var apps: [App]?
}

/// Feltene i `/api/people/:id` som bare personsiden på Mac (og web) bruker.
struct MacPersonExtras: Decodable, Sendable {
    struct Link: Decodable, Hashable, Sendable { var kind: String; var url: String }
    var jobs: [String]?
    var alsoKnownAs: [String]?
    var links: [Link]?
}

/// Direkte-TV (docs/DIREKTE-TV.md): kanalene med programmet som går nå.
struct MacLiveChannel: Decodable, Identifiable, Sendable {
    struct Program: Decodable, Sendable {
        var id: String?
        var title: String?
        var start: String?
        var end: String?
        var placeholder: Bool?
        /// Opptak: "program" (sendingen tas opp) eller "series" (serien tas opp)
        var recording: String?
        /// Sendingen tas opp akkurat nå (pulserende prikk)
        var recordingNow: Bool?
    }
    var id: String
    var number: Int?
    var name: String
    /// Kanalens egen logo (Skjolds bildeproxy); nil = vis navnet på kanalfargen
    var logoUrl: String?
    /// Bakgrunnen logoen vises på (#RRGGBB): lys brikke, kanalfargen eller logoens egen bakgrunn
    var logoBackground: String?
    var color: String?
    var now: Program?
    var next: Program?
}

private struct MacRatingBody: Encodable { var rating: Int? }
private struct MacRating: Decodable { var rating: Double? }
private struct MacCollectionBody: Encodable { var name: String; var description: String?; var itemIds: [String]? }
private struct MacItemIdsBody: Encodable { var itemIds: [String] }
private struct MacAdminSettings: Decodable { var allowMediaDeletion: Bool? }
private struct MacServerSettings: Decodable { var tmdbApiKey: String? }

/// Spørringen bak bibliotekets rutenett (samme parametre som web: `sort` kan også være «premiere» og «runtime»).
struct MacItemQuery: Hashable, Sendable {
    var libraryId: String?
    var types: [String] = []
    var genre: String?
    var search: String?
    var sort = "title"
    var order = "asc"
    var unplayed = false
    var favorite = false
    var limit = 60
    var offset = 0

    var queryItems: [URLQueryItem] {
        var q: [URLQueryItem] = []
        if let libraryId { q.append(.init(name: "libraryId", value: libraryId)) }
        if !types.isEmpty { q.append(.init(name: "type", value: types.joined(separator: ","))) }
        if let genre, !genre.isEmpty { q.append(.init(name: "genre", value: genre)) }
        if let search, !search.isEmpty { q.append(.init(name: "search", value: search)) }
        q.append(.init(name: "sort", value: sort))
        q.append(.init(name: "order", value: order))
        if unplayed { q.append(.init(name: "unplayed", value: "1")) }
        if favorite { q.append(.init(name: "favorite", value: "1")) }
        q.append(.init(name: "limit", value: String(limit)))
        q.append(.init(name: "offset", value: String(offset)))
        return q
    }
}

extension APIClient {
    private func mp(_ id: String) -> String { APIClient.pathComponent(id) }

    func macSystemExtras() async throws -> MacSystemExtras {
        try await get("/api/system/info")
    }

    func macHome() async throws -> MacHomeResponse {
        try await get("/api/home")
    }

    func macItems(_ query: MacItemQuery) async throws -> ItemsPage {
        try await get("/api/items", query: query.queryItems)
    }

    func macLetters(_ query: MacItemQuery) async throws -> [MacLetterIndex] {
        let items = query.queryItems.filter { !["sort", "limit", "offset"].contains($0.name) }
        let response: MacLettersResponse = try await get("/api/items/letters", query: items)
        return response.letters
    }

    func macRecommended(type: String, libraryId: String?) async throws -> [MacRecommendedRow] {
        var q = [URLQueryItem(name: "type", value: type)]
        if let libraryId { q.append(URLQueryItem(name: "libraryId", value: libraryId)) }
        let response: MacRecommendedResponse = try await get("/api/recommended", query: q)
        return response.rows
    }

    func macGenres(type: String, libraryId: String?) async throws -> [Genre] {
        var q = [URLQueryItem(name: "type", value: type)]
        if let libraryId { q.append(URLQueryItem(name: "libraryId", value: libraryId)) }
        return try await get("/api/genres", query: q)
    }

    func macExtras(_ id: String) async throws -> [MacExtra] {
        let list: LenientList<MacExtra> = try await get("/api/items/\(mp(id))/extras")
        return list.values
    }

    func macTheme(_ id: String) async throws -> MacThemeInfo {
        try await get("/api/items/\(mp(id))/theme")
    }

    func macRating(_ id: String) async throws -> Int? {
        let r: MacRating = try await get("/api/items/\(mp(id))/rating")
        return r.rating.map { Int($0.rounded()) }
    }

    func macSetRating(_ id: String, rating: Int?) async throws {
        try await perform("PUT", "/api/items/\(mp(id))/rating", body: MacRatingBody(rating: rating))
    }

    func macHideResume(_ id: String) async throws {
        try await perform("POST", "/api/items/\(mp(id))/hide-resume")
    }

    func macCollections(itemId: String? = nil) async throws -> MacCollectionsResponse {
        try await get("/api/collections", query: itemId.map { [URLQueryItem(name: "itemId", value: $0)] } ?? [])
    }

    func macCollection(_ id: String) async throws -> MacCollection {
        try await get("/api/collections/\(mp(id))")
    }

    @discardableResult
    func macCreateCollection(name: String, description: String?, itemIds: [String]?) async throws -> MacCollection {
        try await send("POST", "/api/collections", body: MacCollectionBody(name: name, description: description, itemIds: itemIds))
    }

    func macRenameCollection(_ id: String, name: String) async throws {
        try await perform("PATCH", "/api/collections/\(mp(id))", body: MacCollectionBody(name: name, description: nil, itemIds: nil))
    }

    func macDeleteCollection(_ id: String) async throws {
        try await perform("DELETE", "/api/collections/\(mp(id))")
    }

    func macAddToCollection(_ id: String, itemIds: [String]) async throws {
        try await perform("POST", "/api/collections/\(mp(id))/items", body: MacItemIdsBody(itemIds: itemIds))
    }

    func macRemoveFromCollection(_ id: String, itemIds: [String]) async throws {
        try await perform("DELETE", "/api/collections/\(mp(id))/items", query: itemIds.map { URLQueryItem(name: "ids", value: $0) })
    }

    func macTasks() async throws -> [MacTask] {
        let list: LenientList<MacTask> = try await get("/api/tasks")
        return list.values
    }

    func macSessions() async throws -> [MacPlaybackSession] {
        let list: LenientList<MacPlaybackSession> = try await get("/api/sessions")
        return list.values
    }

    func macApps() async throws -> MacAppsResponse {
        try await get("/api/apps")
    }

    func macPerson(_ id: String) async throws -> (PersonDetail, MacPersonExtras) {
        let data = try await self.data("GET", "/api/people/\(mp(id))")
        let decoder = JSONDecoder()
        do {
            let person = try decoder.decode(PersonDetail.self, from: data)
            let extras = (try? decoder.decode(MacPersonExtras.self, from: data)) ?? MacPersonExtras()
            return (person, extras)
        } catch {
            throw APIError.decoding("Personen kunne ikke leses.")
        }
    }

    /// «Tillat sletting av media» (Biblioteker › Innstillinger, bare administratorer).
    func macAllowsMediaDeletion() async -> Bool {
        let settings: MacAdminSettings? = try? await get("/api/admin/settings")
        return settings?.allowMediaDeletion == true
    }

    func macDeleteMedia(_ id: String) async throws {
        try await perform("DELETE", "/api/admin/items/\(mp(id))/media")
    }

    /// Mangler TMDB-nøkkelen? (bare den innebygde motoren trenger den).
    func macMissingTMDBKey() async -> Bool {
        guard let settings: MacServerSettings = try? await get("/api/settings") else { return false }
        return settings.tmdbApiKey?.trimmingCharacters(in: .whitespaces).isEmpty ?? true
    }

    func macScanLibrary(_ id: String, full: Bool) async throws {
        try await perform("POST", "/api/libraries/\(mp(id))/scan", query: [URLQueryItem(name: "full", value: full ? "true" : "false")])
    }

    func macLiveChannels() async throws -> [MacLiveChannel] {
        let list: LenientList<MacLiveChannel> = try await get("/api/livetv/channels")
        return list.values
    }
}
#endif
