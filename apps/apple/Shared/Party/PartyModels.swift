import Foundation

// «Se sammen» (watch party) – kontrakten i docs/API.md › Se sammen. Rom der alle spiller av samme film eller episode
// samtidig. Hver deltaker strømmer i sin egen kvalitet; bare tidslinjen (tittel, spiller/pause, posisjon) deles.

enum PartyMode: String, Codable, Hashable, Sendable {
    case host, vote

    var title: String { self == .host ? "Verten velger" : "Alle stemmer" }
    var subtitle: String { self == .host ? "Du velger, alle ser." : "Alle foreslår, rommet stemmer." }
    var symbol: String { self == .host ? "crown" : "checkmark.rectangle.stack" }
}

/// Filmen eller episoden rommet viser (eller et forslag).
struct PartyItem: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var type: String
    var title: String
    var year: Int?
    var showId: String?
    var showTitle: String?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var runtime: Double?
    var posterUrl: String?
    var backdropUrl: String?
    var thumbUrl: String?

    enum CodingKeys: String, CodingKey {
        case id, type, title, year, showId, showTitle, seasonNumber, episodeNumber, runtime, posterUrl, backdropUrl, thumbUrl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(FlexibleID.self, forKey: .id).stringValue
        type = c.value(.type, "movie")
        title = c.value(.title, "")
        year = c.optional(.year)
        showId = (c.optional(.showId) as FlexibleID?)?.stringValue
        showTitle = c.optional(.showTitle)
        seasonNumber = c.optional(.seasonNumber)
        episodeNumber = c.optional(.episodeNumber)
        runtime = c.optional(.runtime)
        posterUrl = c.optional(.posterUrl)
        backdropUrl = c.optional(.backdropUrl)
        thumbUrl = c.optional(.thumbUrl)
    }

    var isEpisode: Bool { type == "episode" }

    /// Serien for episoder, ellers filmens tittel.
    var mainTitle: String { isEpisode ? (showTitle ?? title) : title }

    /// «S1:E2 · Episodetittel» eller «2024 · 1 t 52 min».
    var line: String {
        if isEpisode {
            return [Format.episodeCode(season: seasonNumber, episode: episodeNumber), title.isEmpty ? nil : title]
                .compactMap { $0 }.joined(separator: " · ")
        }
        return [year.map(String.init), Format.runtime(runtime)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Bredt bilde (16:9) for «Det som vises».
    var wideImage: String? { isEpisode ? (thumbUrl ?? backdropUrl ?? posterUrl) : (backdropUrl ?? thumbUrl ?? posterUrl) }
    /// Plakat (2:3) for forslag og søketreff.
    var posterImage: String? { posterUrl ?? thumbUrl }
}

struct PartyMember: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var avatarUrl: String?
    var avatar: ProfileAvatar?
    var isHost: Bool
    var online: Bool

    enum CodingKeys: String, CodingKey { case id, name, avatarUrl, avatar, isHost, online }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(FlexibleID.self, forKey: .id).stringValue
        name = c.value(.name, "")
        avatarUrl = c.optional(.avatarUrl)
        avatar = c.optional(.avatar)
        isHost = c.value(.isHost, false)
        online = c.value(.online, true)
    }
}

/// Tidslinjen: «ved servertid `at` (ms) var posisjonen `position` (s)»; mens den spiller vokser posisjonen med `rate`.
struct PartyPlayback: Decodable, Hashable, Sendable {
    var playing: Bool
    var position: Double
    var at: Double
    var rate: Double
    /// Vokser ved hver endring – hver endring brukes én gang.
    var seq: Int
    var by: String?
    var action: String?

    enum CodingKeys: String, CodingKey { case playing, position, at, rate, seq, by, action }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playing = c.value(.playing, false)
        position = c.value(.position, 0)
        at = c.value(.at, 0)
        rate = c.value(.rate, 1)
        seq = c.value(.seq, 0)
        by = (c.optional(.by) as FlexibleID?)?.stringValue
        action = c.optional(.action)
    }
}

struct PartySuggestion: Decodable, Hashable, Sendable, Identifiable {
    var item: PartyItem
    var by: String
    var votes: [String]
    var mine: Bool

    var id: String { item.id }

    enum CodingKeys: String, CodingKey { case item, by, votes, mine }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        item = try c.decode(PartyItem.self, forKey: .item)
        by = (c.optional(.by) as FlexibleID?)?.stringValue ?? ""
        votes = (c.optional(.votes) as [FlexibleID]?)?.map(\.stringValue) ?? []
        mine = c.value(.mine, false)
    }
}

struct PartyRoom: Decodable, Hashable, Sendable, Identifiable {
    var code: String
    var mode: PartyMode
    var hostId: String
    /// Min bruker-id.
    var you: String
    var isHost: Bool
    /// Jeg kan spille av, pause og spole.
    var canControl: Bool
    var members: [PartyMember]
    var item: PartyItem?
    var started: Bool
    var playback: PartyPlayback
    var suggestions: [PartySuggestion]
    /// Stemmer som starter et forslag.
    var majority: Int
    /// Servertid (ms) da svaret ble laget.
    var serverTime: Double

    var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code, mode, hostId, you, isHost, canControl, members, item, started, playback, suggestions, majority, serverTime
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.value(.code, "")
        mode = c.value(.mode, .host)
        hostId = (c.optional(.hostId) as FlexibleID?)?.stringValue ?? ""
        you = (c.optional(.you) as FlexibleID?)?.stringValue ?? ""
        isHost = c.value(.isHost, false)
        canControl = c.value(.canControl, false)
        members = c.value(.members, [])
        item = c.optional(.item)
        started = c.value(.started, false)
        playback = try c.decode(PartyPlayback.self, forKey: .playback)
        suggestions = c.value(.suggestions, [])
        majority = c.value(.majority, 2)
        serverTime = c.value(.serverTime, Date().timeIntervalSince1970 * 1000)
    }

    var host: PartyMember? { members.first(where: \.isHost) }
    var isVote: Bool { mode == .vote }
    /// Verten velger tittel; i et stemmerom kan alle foreslå.
    var canPick: Bool { isHost || isVote }
}

enum PartyCode {
    /// Ingen 0/O, 1/I/L – lett å lese høyt og skrive.
    static let alphabet = Set("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    static let length = 8

    /// «abcd-1234 » → «ABCD1234» (bare gyldige tegn, høyst åtte).
    static func clean(_ text: String) -> String {
        String(text.uppercased().filter { alphabet.contains($0) }.prefix(length))
    }

    /// En invitasjonslenke («…/se-sammen/ABCD1234») eller selve koden.
    static func extract(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = trimmed.split(whereSeparator: { "/?#=".contains($0) }).last.map(String.init) ?? ""
        let fromLast = clean(last)
        return fromLast.count == length ? fromLast : clean(trimmed)
    }

    /// «ABCD 1234» – lettere å lese på en TV.
    static func spaced(_ code: String) -> String {
        guard code.count == length else { return code }
        return String(code.prefix(4)) + " " + String(code.suffix(4))
    }
}

private struct PartyCreateBody: Encodable { var mode: String; var itemId: String? }
private struct PartyItemBody: Encodable { var itemId: String? }
private struct PartyStartBody: Encodable { var position: Double? }
private struct PartyPlaybackBody: Encodable { var action: String; var position: Double; var playing: Bool? }
private struct PartyHostBody: Encodable { var userId: String }
private struct PartyEmptyBody: Encodable {}
struct PartyClock: Decodable, Sendable { var serverTime: Double }

extension APIClient {
    private func partyPath(_ code: String, _ rest: String = "") -> String {
        "/api/party/\(APIClient.pathComponent(code))\(rest)"
    }

    func partyRooms() async throws -> [PartyRoom] {
        try await get("/api/party")
    }

    func partyCreate(mode: PartyMode, itemId: String?) async throws -> PartyRoom {
        try await send("POST", "/api/party", body: PartyCreateBody(mode: mode.rawValue, itemId: itemId))
    }

    func partyRoom(_ code: String) async throws -> PartyRoom {
        try await get(partyPath(code))
    }

    func partyJoin(_ code: String) async throws -> PartyRoom {
        try await send("POST", partyPath(code, "/join"), body: PartyEmptyBody())
    }

    func partyLeave(_ code: String) async throws {
        try await perform("POST", partyPath(code, "/leave"), body: PartyEmptyBody())
    }

    func partyHeartbeat(_ code: String) async throws -> PartyClock {
        try await send("POST", partyPath(code, "/heartbeat"), body: PartyEmptyBody())
    }

    func partySetItem(_ code: String, itemId: String) async throws -> PartyRoom {
        try await send("POST", partyPath(code, "/item"), body: PartyItemBody(itemId: itemId))
    }

    func partyStart(_ code: String, position: Double?) async throws -> PartyRoom {
        try await send("POST", partyPath(code, "/start"), body: PartyStartBody(position: position))
    }

    func partyPlayback(_ code: String, action: String, position: Double, playing: Bool? = nil) async throws -> PartyRoom {
        try await send("POST", partyPath(code, "/playback"),
                       body: PartyPlaybackBody(action: action, position: max(0, position), playing: playing))
    }

    func partySetHost(_ code: String, userId: String) async throws -> PartyRoom {
        try await send("POST", partyPath(code, "/host"), body: PartyHostBody(userId: userId))
    }

    func partySuggest(_ code: String, itemId: String) async throws -> PartyRoom {
        try await send("POST", partyPath(code, "/suggest"), body: PartyItemBody(itemId: itemId))
    }

    /// nil tar stemmen tilbake.
    func partyVote(_ code: String, itemId: String?) async throws -> PartyRoom {
        try await send("POST", partyPath(code, "/vote"), body: PartyItemBody(itemId: itemId))
    }

    func partyRemoveSuggestion(_ code: String, itemId: String) async throws -> PartyRoom {
        try await send("DELETE", partyPath(code, "/suggestions/\(APIClient.pathComponent(itemId))"))
    }

    func partyWinner(_ code: String) async throws -> PartyRoom {
        try await send("POST", partyPath(code, "/winner"), body: PartyEmptyBody())
    }

    func partyEnd(_ code: String) async throws {
        try await perform("POST", partyPath(code, "/end"), body: PartyEmptyBody())
    }

    /// `GET /api/party/:code/events` – Server-Sent Events (token i headeren og som `?token=`).
    func partyEventsRequest(_ code: String) throws -> URLRequest {
        var request = try makeRequest("GET", partyPath(code, "/events"))
        if let token, let url = self.url(partyPath(code, "/events"), authenticated: true) {
            request.url = url
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.timeoutInterval = 45
        return request
    }

    /// Film eller episode å se for et kort: serier og sesonger bruker neste episode (eller den første).
    func partyPlayableId(for item: ItemSummary) async throws -> String? {
        switch item.type {
        case .movie, .episode:
            return item.id
        default:
            let detail = try await self.item(item.id)
            if let next = detail.nextUp { return next.id }
            let children = try await self.children(item.id)
            if let episode = children.first(where: { $0.type == .episode }) { return episode.id }
            if let season = children.first(where: { $0.type == .season }) {
                return try await self.children(season.id).first(where: { $0.type == .episode })?.id
            }
            return nil
        }
    }
}
