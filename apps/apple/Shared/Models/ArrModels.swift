import Foundation

// Sonarr / Radarr through Skjold (docs/ARR.md): calendar releases, «Ikke i biblioteket»-search, requests and the
// server's download queue. Everything is decoded leniently – the server side is new and every field is optional.

// MARK: - Capabilities (`/api/system/info`)

struct ArrCapabilities: Codable, Hashable, Sendable {
    var sonarr: Bool
    var radarr: Bool
    var requests: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sonarr = c.value(.sonarr, false)
        radarr = c.value(.radarr, false)
        requests = c.value(.requests, false)
    }

    enum CodingKeys: String, CodingKey { case sonarr, radarr, requests }

    var anyEnabled: Bool { sonarr || radarr }
}

// MARK: - Status

/// Status of a title / episode in Sonarr or Radarr as Skjold reports it.
enum ArrStatus: String, Codable, Hashable, Sendable {
    case available, requested, pending, downloading, queued, missing, notRequested, upcoming, unmonitored, unknown

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = ArrStatus(rawValue: raw) ?? .unknown
    }

    var label: String {
        switch self {
        case .available: "I biblioteket"
        case .requested: "Forespurt"
        case .pending: "Venter på godkjenning"
        case .downloading: "Lastes ned"
        case .queued: "I kø"
        case .missing: "Mangler"
        case .notRequested: "Ikke i biblioteket"
        case .upcoming: "Kommer"
        case .unmonitored: "Ikke overvåket"
        case .unknown: "Ukjent"
        }
    }

    /// «Last ned» / «Be om» makes sense.
    var canRequest: Bool {
        switch self {
        case .missing, .notRequested, .unmonitored, .unknown: true
        default: false
        }
    }

    var isActive: Bool { self == .downloading || self == .queued }
}

// MARK: - Calendar entry (`/api/calendar`, extended)

/// One element of a calendar day. Library episodes decode exactly as before (`summary`); Sonarr/Radarr entries add
/// `source`, `airDateUtc`, `downloadState` … and are linked to the library through `libraryItemId` when present.
@dynamicMemberLookup
struct CalendarEntry: Decodable, Hashable, Sendable, Identifiable {
    var summary: ItemSummary
    /// nil / "library" = Skjold's own library, "sonarr" / "radarr" = upcoming release.
    var source: String?
    var airDateUtc: String?
    var hasFile: Bool?
    var monitored: Bool?
    var libraryItemId: String?
    var premiere: Bool?
    var downloadState: ArrStatus?
    var progress: Double?
    /// Radarr: "cinema" | "digital" | "physical".
    var releaseKind: String?
    /// Not in the contract's example, but used for «Last ned» when the server includes them.
    var tvdbId: Int?
    var tmdbId: Int?

    var id: String { summary.id }

    subscript<T>(dynamicMember keyPath: KeyPath<ItemSummary, T>) -> T {
        summary[keyPath: keyPath]
    }

    enum CodingKeys: String, CodingKey {
        case source, airDateUtc, hasFile, monitored, libraryItemId, premiere, downloadState, progress, releaseKind,
             tvdbId, tmdbId
    }

    init(from decoder: Decoder) throws {
        summary = try ItemSummary(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = c.optional(.source)
        airDateUtc = c.optional(.airDateUtc)
        hasFile = c.optional(.hasFile)
        monitored = c.optional(.monitored)
        libraryItemId = c.optional(.libraryItemId)
        premiere = c.optional(.premiere)
        downloadState = c.optional(.downloadState)
        progress = c.optional(.progress)
        releaseKind = c.optional(.releaseKind)
        tvdbId = c.optional(.tvdbId)
        tmdbId = c.optional(.tmdbId)
    }

    var isArr: Bool { source == "sonarr" || source == "radarr" }

    /// In Skjold's library (own entry, or a Sonarr/Radarr entry linked to a library item).
    var isInLibrary: Bool { !isArr || (libraryItemId?.isEmpty == false) }

    /// The summary with the library id, so NavigationLink / play work.
    var librarySummary: ItemSummary {
        var copy = summary
        if isArr, let libraryItemId, !libraryItemId.isEmpty { copy.id = libraryItemId }
        return copy
    }

    var isPremiere: Bool {
        if let premiere { return premiere }
        return summary.type == .episode && summary.episodeNumber == 1
    }

    var airDate: Date? { ArrDate.parse(airDateUtc) }

    /// «21:00» in the device's time zone (only when the server sent a time).
    var timeText: String? {
        guard let airDateUtc, airDateUtc.contains("T"), let date = airDate else { return nil }
        return ArrDate.time(date)
    }

    /// Effective status: library entries count as available.
    var status: ArrStatus {
        if let downloadState { return downloadState }
        if isInLibrary { return .available }
        if hasFile == true { return .available }
        if let airDate, airDate > Date() { return .upcoming }
        return .missing
    }

    /// «Kino», «Digital», «Fysisk» for Radarr releases.
    var releaseLabel: String? {
        switch releaseKind {
        case "cinema": "Kino"
        case "digital": "Digital"
        case "physical": "Fysisk"
        default: nil
        }
    }
}

enum ArrDate {
    // Formaterne lages én gang og gjenbrukes (kalenderen formaterer mange datoer per visning).
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nb_NO")
        f.setLocalizedDateFormatFromTemplate("dMMM")
        return f
    }()

    static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let date = fractional.date(from: text) { return date }
        if let date = plain.date(from: text) { return date }
        return dayParser.date(from: String(text.prefix(10)))
    }

    static func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }

    /// «1. des.»
    static func shortDay(_ date: Date) -> String {
        shortDayFormatter.string(from: date)
    }
}

// MARK: - Search (`/api/arr/search`)

struct ArrMovie: Decodable, Hashable, Sendable, Identifiable {
    var tmdbId: Int
    var title: String
    var year: Int?
    var overview: String?
    var posterUrl: String?
    var status: ArrStatus
    var libraryItemId: String?
    var radarrId: Int?
    var requestId: String?

    var id: String { "movie:\(tmdbId)" }

    enum CodingKeys: String, CodingKey {
        case tmdbId, title, year, overview, posterUrl, status, libraryItemId, radarrId, requestId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tmdbId = try c.decode(Int.self, forKey: .tmdbId)
        title = c.value(.title, "")
        year = c.optional(.year)
        overview = c.optional(.overview)
        posterUrl = c.optional(.posterUrl)
        status = c.value(.status, .unknown)
        libraryItemId = c.optional(.libraryItemId)
        radarrId = c.optional(.radarrId)
        requestId = (c.optional(.requestId) as FlexibleID?)?.stringValue
    }
}

struct ArrShow: Decodable, Hashable, Sendable, Identifiable {
    var tvdbId: Int
    var tmdbId: Int?
    var title: String
    var year: Int?
    var network: String?
    var overview: String?
    var posterUrl: String?
    var seasonCount: Int?
    var status: ArrStatus
    var libraryItemId: String?
    var sonarrId: Int?
    var requestId: String?

    var id: String { "show:\(tvdbId)" }

    enum CodingKeys: String, CodingKey {
        case tvdbId, tmdbId, title, year, network, overview, posterUrl, seasonCount, status, libraryItemId, sonarrId, requestId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tvdbId = try c.decode(Int.self, forKey: .tvdbId)
        tmdbId = c.optional(.tmdbId)
        title = c.value(.title, "")
        year = c.optional(.year)
        network = c.optional(.network)
        overview = c.optional(.overview)
        posterUrl = c.optional(.posterUrl)
        seasonCount = c.optional(.seasonCount)
        status = c.value(.status, .unknown)
        libraryItemId = c.optional(.libraryItemId)
        sonarrId = c.optional(.sonarrId)
        requestId = (c.optional(.requestId) as FlexibleID?)?.stringValue
    }
}

struct ArrSearchResults: Decodable, Sendable {
    var movies: [ArrMovie]
    var shows: [ArrShow]

    var isEmpty: Bool { movies.isEmpty && shows.isEmpty }

    enum CodingKeys: String, CodingKey { case movies, shows }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Element-wise so one odd entry does not hide the rest.
        movies = (c.optional(.movies) as [Lenient<ArrMovie>]?)?.compactMap(\.value) ?? []
        shows = (c.optional(.shows) as [Lenient<ArrShow>]?)?.compactMap(\.value) ?? []
    }
}

// MARK: - Show detail (`/api/arr/show/:tvdbId`)

struct ArrEpisode: Decodable, Hashable, Sendable, Identifiable {
    var seasonNumber: Int
    var episodeNumber: Int
    var title: String
    var airDateUtc: String?
    var status: ArrStatus
    var libraryItemId: String?
    var hasFile: Bool?
    var overview: String?

    var id: String { "S\(seasonNumber)E\(episodeNumber)" }

    enum CodingKeys: String, CodingKey {
        case seasonNumber, episodeNumber, season, episode, title, airDateUtc, airDate, status, libraryItemId, hasFile,
             overview, inLibrary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seasonNumber = c.value(.seasonNumber, c.value(.season, 0))
        episodeNumber = c.value(.episodeNumber, c.value(.episode, 0))
        title = c.value(.title, "")
        let utc: String? = c.optional(.airDateUtc)
        let plainDate: String? = c.optional(.airDate)
        airDateUtc = utc ?? plainDate
        let inLibrary: Bool = c.value(.inLibrary, false)
        let decodedStatus: ArrStatus? = c.optional(.status)
        status = decodedStatus ?? (inLibrary ? .available : .unknown)
        libraryItemId = c.optional(.libraryItemId)
        hasFile = c.optional(.hasFile)
        overview = c.optional(.overview)
    }

    /// «S02E03»
    var code: String { String(format: "S%02dE%02d", seasonNumber, episodeNumber) }

    var airDate: Date? { ArrDate.parse(airDateUtc) }

    var hasAired: Bool {
        guard let airDate else { return status != .upcoming }
        return airDate <= Date()
    }

    /// Aired, not in the library and not on its way.
    var isMissing: Bool {
        guard seasonNumber > 0, libraryItemId == nil, hasAired else { return false }
        return status == .missing || status == .unmonitored || (status == .unknown && hasFile != true)
    }
}

struct ArrSeason: Decodable, Hashable, Sendable, Identifiable {
    var seasonNumber: Int
    var monitored: Bool?
    var episodes: [ArrEpisode]

    var id: Int { seasonNumber }

    enum CodingKeys: String, CodingKey { case seasonNumber, season, monitored, episodes }

    init(seasonNumber: Int, monitored: Bool?, episodes: [ArrEpisode]) {
        self.seasonNumber = seasonNumber
        self.monitored = monitored
        self.episodes = episodes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seasonNumber = c.value(.seasonNumber, c.value(.season, 0))
        monitored = c.optional(.monitored)
        episodes = (c.optional(.episodes) as [Lenient<ArrEpisode>]?)?.compactMap(\.value) ?? []
    }

    var title: String { seasonNumber == 0 ? "Spesialepisoder" : "Sesong \(seasonNumber)" }
}

struct ArrShowDetail: Decodable, Sendable {
    var tvdbId: Int?
    var title: String
    var status: ArrStatus
    var seasons: [ArrSeason]

    enum CodingKeys: String, CodingKey { case tvdbId, title, status, seasons, episodes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tvdbId = c.optional(.tvdbId)
        title = c.value(.title, "")
        status = c.value(.status, .unknown)
        var seasons = (c.optional(.seasons) as [Lenient<ArrSeason>]?)?.compactMap(\.value) ?? []
        // Some servers send a flat episode list (or seasons without episodes) – group it.
        let flat = (c.optional(.episodes) as [Lenient<ArrEpisode>]?)?.compactMap(\.value) ?? []
        if !flat.isEmpty {
            let grouped = Dictionary(grouping: flat, by: \.seasonNumber)
            for (number, list) in grouped {
                if let index = seasons.firstIndex(where: { $0.seasonNumber == number }) {
                    if seasons[index].episodes.isEmpty { seasons[index].episodes = list }
                } else {
                    seasons.append(ArrSeason(seasonNumber: number, monitored: nil, episodes: list))
                }
            }
        }
        var sorted: [ArrSeason] = []
        for season in seasons.sorted(by: { $0.seasonNumber < $1.seasonNumber }) {
            var copy = season
            copy.episodes.sort { $0.episodeNumber < $1.episodeNumber }
            sorted.append(copy)
        }
        self.seasons = sorted
    }

    var missingEpisodes: [ArrEpisode] {
        seasons.flatMap(\.episodes).filter(\.isMissing)
    }
}

// MARK: - Requests

/// `seasons: [1,2] | 'all' | 'future'`
enum ArrSeasonSelection: Encodable, Hashable, Sendable {
    case list([Int])
    case all
    case future

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .list(let seasons): try c.encode(seasons)
        case .all: try c.encode("all")
        case .future: try c.encode("future")
        }
    }
}

struct ArrEpisodeRef: Encodable, Hashable, Sendable {
    var season: Int
    var episode: Int
}

struct ArrRequestBody: Encodable, Sendable {
    var kind: String
    var tmdbId: Int?
    var tvdbId: Int?
    var seasons: ArrSeasonSelection?
    var episodes: [ArrEpisodeRef]?

    static func movie(tmdbId: Int) -> ArrRequestBody {
        ArrRequestBody(kind: "movie", tmdbId: tmdbId)
    }

    static func show(tvdbId: Int, seasons: ArrSeasonSelection) -> ArrRequestBody {
        ArrRequestBody(kind: "show", tvdbId: tvdbId, seasons: seasons)
    }

    static func episodes(tvdbId: Int, _ episodes: [ArrEpisodeRef]) -> ArrRequestBody {
        ArrRequestBody(kind: "episodes", tvdbId: tvdbId, episodes: episodes)
    }
}

enum ArrRequestStatus: String, Decodable, Hashable, Sendable {
    case pending, approved, declined, done, failed, unknown

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = ArrRequestStatus(rawValue: raw) ?? .unknown
    }

    var label: String {
        switch self {
        case .pending: "Venter"
        case .approved: "Godkjent"
        case .declined: "Avslått"
        case .done: "Fullført"
        case .failed: "Feilet"
        case .unknown: "Sendt"
        }
    }
}

/// Answer to `POST /api/arr/requests` (tolerant – an empty body counts as sent).
struct ArrRequestResult: Decodable, Sendable {
    var id: String?
    var status: ArrRequestStatus
    var message: String?

    enum CodingKeys: String, CodingKey { case id, status, message }

    init(status: ArrRequestStatus = .unknown) {
        self.status = status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (c.optional(.id) as FlexibleID?)?.stringValue
        status = c.value(.status, .unknown)
        message = c.optional(.message)
    }

    /// Short confirmation for the user.
    var confirmation: String {
        if let message, !message.isEmpty { return message }
        switch status {
        case .pending: return "Forespørselen er sendt. En administrator må godkjenne den."
        case .declined: return "Forespørselen ble avslått."
        case .failed: return "Nedlastingen kunne ikke startes."
        default: return "Lagt til – nedlastingen starter på serveren."
        }
    }
}

/// `GET /api/arr/requests?mine=1`
struct ArrRequestEntry: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: String
    var title: String
    var subtitle: String?
    var posterUrl: String?
    var status: ArrRequestStatus
    var created: String?
    var message: String?

    enum CodingKeys: String, CodingKey { case id, kind, title, subtitle, posterUrl, status, created, createdAt, message, payload }
    enum PayloadKeys: String, CodingKey { case title }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(FlexibleID.self, forKey: .id))?.stringValue ?? UUID().uuidString
        kind = c.value(.kind, "")
        var payloadTitle: String?
        if let payload = try? c.nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload) {
            payloadTitle = payload.optional(.title)
        }
        let ownTitle: String? = c.optional(.title)
        title = ownTitle ?? payloadTitle ?? "Forespørsel"
        subtitle = c.optional(.subtitle)
        posterUrl = c.optional(.posterUrl)
        status = c.value(.status, .unknown)
        let createdValue: String? = c.optional(.created)
        let createdAtValue: String? = c.optional(.createdAt)
        created = createdValue ?? createdAtValue
        message = c.optional(.message)
    }
}

// MARK: - Queue (`/api/arr/queue`)

struct ArrQueueItem: Decodable, Hashable, Sendable, Identifiable {
    var queueId: String
    var kind: String
    var title: String
    var subtitle: String?
    var posterUrl: String?
    var progress: Double
    var sizeLeft: Double?
    var timeLeft: String?
    var status: String?
    var quality: String?
    var requestedBy: String?

    var id: String { kind + ":" + queueId }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, subtitle, posterUrl, progress, sizeLeft, timeLeft, status, quality, requestedBy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queueId = (try? c.decode(FlexibleID.self, forKey: .id))?.stringValue ?? UUID().uuidString
        kind = c.value(.kind, "")
        title = c.value(.title, "")
        subtitle = c.optional(.subtitle)
        posterUrl = c.optional(.posterUrl)
        let raw: Double = c.value(.progress, 0)
        progress = raw > 1 ? raw / 100 : raw
        sizeLeft = c.optional(.sizeLeft)
        if let text: String = c.optional(.timeLeft) {
            timeLeft = text
        } else if let seconds: Double = c.optional(.timeLeft) {
            timeLeft = Format.clock(seconds)
        }
        status = c.optional(.status)
        quality = c.optional(.quality)
        if let name: String = c.optional(.requestedBy) {
            requestedBy = name
        }
    }

    /// «Lastes ned · 1,2 GB igjen · 00:12:30»
    var detailLine: String {
        var parts: [String] = [statusLabel]
        if let sizeLeft, sizeLeft > 0 { parts.append("\(Format.bytes(Int64(sizeLeft))) igjen") }
        if let timeLeft, !timeLeft.isEmpty { parts.append(timeLeft) }
        return parts.joined(separator: " · ")
    }

    var statusLabel: String {
        let raw = status ?? ""
        switch raw.lowercased() {
        case "", "downloading": return "Lastes ned"
        case "queued", "delay": return "I kø"
        case "paused": return "Pause"
        case "completed", "importpending", "importing": return "Importeres"
        case "failed", "warning": return "Problem"
        default: return raw.capitalized
        }
    }
}

// MARK: - Lenient decoding helpers

/// Decodes a value or nil – used element-wise so one odd entry does not fail a whole list.
struct Lenient<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// A list that may come bare (`[…]`) or wrapped (`{ items: […] }`, `{ queue: […] }` …).
struct LenientList<T: Decodable>: Decodable {
    var values: [T]

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        if let list = try? [Lenient<T>](from: decoder) {
            values = list.compactMap(\.value)
            return
        }
        let c = try decoder.container(keyedBy: AnyKey.self)
        for name in ["items", "queue", "requests", "profiles", "records", "data"] {
            if let key = AnyKey(stringValue: name), let list = try? c.decode([Lenient<T>].self, forKey: key) {
                values = list.compactMap(\.value)
                return
            }
        }
        values = []
    }
}
