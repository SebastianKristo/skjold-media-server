import Foundation

// MARK: - Tolerant decoding helpers

extension KeyedDecodingContainer {
    /// Decodes a value, falling back to `fallback` when the key is missing, null or of the wrong type.
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }

    /// Decodes an optional value, returning nil when missing, null or of the wrong type.
    func optional<T: Decodable>(_ key: Key) -> T? {
        try? decodeIfPresent(T.self, forKey: key)
    }
}

// MARK: - System / auth

struct SystemInfo: Codable, Hashable, Sendable {
    var name: String
    var version: String
    /// Fast id for serveren (`serverId.ts`). Lokal forbindelse (ServerRoutes.swift) godtar en lokal adresse bare når
    /// den svarer med samme id. nil på eldre servere.
    var serverId: String?
    var setupRequired: Bool
    var remoteUrl: String?
    /// True when the request reached the server via Cloudflare / the internet.
    var isRemote: Bool
    /// Passwordless sign-in methods (v2). nil on older servers.
    var auth: AuthCapabilities?
    /// Sonarr / Radarr (docs/ARR.md). nil when not set up or on older servers.
    var arr: ArrCapabilities?
    /// Household profiles (docs/PROFILES.md). nil on older servers.
    var profiles: ProfilesCapabilities?
    /// Direkte-TV (docs/DIREKTE-TV.md): antall kanaler og opptak som feilet. nil på eldre servere.
    var liveTv: LiveTVInfo?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.value(.name, "Skjold")
        version = c.value(.version, "")
        serverId = c.optional(.serverId)
        setupRequired = c.value(.setupRequired, false)
        remoteUrl = c.optional(.remoteUrl)
        isRemote = c.value(.isRemote, false)
        auth = c.optional(.auth)
        arr = c.optional(.arr)
        profiles = c.optional(.profiles)
        liveTv = c.optional(.liveTv)
    }
}

struct AuthResponse: Codable, Sendable {
    var token: String
    var user: User
}

struct User: Codable, Hashable, Sendable {
    var id: String
    var username: String
    var isAdmin: Bool
    var preferences: Preferences
    /// Household profile fields (docs/PROFILES.md) – all optional, older servers send none of them.
    var name: String?
    var avatarUrl: String?
    var avatar: ProfileAvatar?
    var isKid: Bool
    /// This session came from «Logg inn med Skjold» / Skjold Cloud (only on /api/me and login responses).
    var skjoldSession: Bool
    /// «skjold» = the account was created from a Skjold account (Skjold Cloud).
    var source: String?
    /// The account is tied to a Skjold account (from Skjold Cloud or linked under Innlogging) – /api/me.
    var skjoldLinked: Bool

    /// The Skjold ring around the profile picture: Skjold session, or an account tied to Skjold.
    var showsSkjoldRing: Bool { skjoldSession || skjoldLinked || source == "skjold" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = c.value(.username, "")
        isAdmin = c.value(.isAdmin, false)
        preferences = c.value(.preferences, Preferences())
        name = c.optional(.name)
        avatarUrl = c.optional(.avatarUrl)
        avatar = c.optional(.avatar)
        isKid = c.value(.isKid, false)
        skjoldSession = c.value(.skjoldSession, false)
        source = c.optional(.source)
        skjoldLinked = c.value(.skjoldLinked, false)
    }

    /// Name shown in the profile menu / picker.
    var displayName: String {
        if let name, !name.isEmpty { return name }
        return username
    }
}

enum SubtitleMode: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case off, auto, always, forcedOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Av"
        case .auto: "Automatisk"
        case .always: "Alltid"
        case .forcedOnly: "Kun tvungne"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SubtitleMode(rawValue: raw) ?? .auto
    }
}

struct Preferences: Codable, Hashable, Sendable {
    var subtitleLanguage: String?
    var subtitleMode: SubtitleMode = .auto
    var audioLanguage: String?
    var qualityWifi: String = "original"
    var qualityCellular: String = "720p-3"
    var autoPlayNext: Bool = true
    var metadataLanguage: String = "nb-NO"
    /// Reklamepauser i opptak: "ask" = knappen «Hopp over reklame», "auto" = hopper over selv, "off" = ingen knapp
    var skipCommercials: String = "ask"
    /// «Hopp over» per bruker, likt i alle klientene (docs/API.md › Playback preferences):
    /// "auto" = Hopp automatisk, "ask" = Vis knapp, "off" = Av.
    var skipIntro: String = "ask"
    var skipRecap: String = "ask"
    var skipCredits: String = "ask"
    /// «Slett etter sett»: standardvalget for nye nedlastinger
    var downloadsDeleteWatched: Bool = false

    /// Den gamle bryteren «Hopp over intro automatisk» (intro og sammendrag). Speiler `skipIntro`.
    var autoSkipIntro: Bool {
        get { skipIntro == "auto" }
        set {
            skipIntro = newValue ? "auto" : "ask"
            skipRecap = newValue ? "auto" : "ask"
        }
    }

    /// «Hopp automatisk over reklame» i avspillingsinnstillingene
    var autoSkipCommercials: Bool {
        get { skipCommercials == "auto" }
        set { skipCommercials = newValue ? "auto" : "ask" }
    }

    enum CodingKeys: String, CodingKey {
        case subtitleLanguage, subtitleMode, audioLanguage, qualityWifi, qualityCellular,
             autoSkipIntro, autoPlayNext, metadataLanguage, skipCommercials,
             skipIntro, skipRecap, skipCredits, downloadsDeleteWatched
    }

    private static let skipModes: Set<String> = ["ask", "auto", "off"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subtitleLanguage = c.optional(.subtitleLanguage)
        subtitleMode = c.value(.subtitleMode, .auto)
        audioLanguage = c.optional(.audioLanguage)
        qualityWifi = c.value(.qualityWifi, "original")
        qualityCellular = c.value(.qualityCellular, "720p-3")
        autoPlayNext = c.value(.autoPlayNext, true)
        metadataLanguage = c.value(.metadataLanguage, "nb-NO")
        skipCommercials = c.value(.skipCommercials, "ask")
        // Eldre servere sender bare `autoSkipIntro`
        let legacy = c.value(.autoSkipIntro, false) ? "auto" : "ask"
        let mode = { (key: CodingKeys, fallback: String) -> String in
            let v: String = c.value(key, fallback)
            return Self.skipModes.contains(v) ? v : fallback
        }
        skipIntro = mode(.skipIntro, legacy)
        skipRecap = mode(.skipRecap, legacy)
        skipCredits = mode(.skipCredits, "ask")
        downloadsDeleteWatched = c.value(.downloadsDeleteWatched, false)
    }

    /// Encodes `nil` languages as explicit JSON `null` so PATCH can clear them.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(subtitleLanguage, forKey: .subtitleLanguage)
        try c.encode(subtitleMode, forKey: .subtitleMode)
        try c.encode(audioLanguage, forKey: .audioLanguage)
        try c.encode(qualityWifi, forKey: .qualityWifi)
        try c.encode(qualityCellular, forKey: .qualityCellular)
        try c.encode(autoSkipIntro, forKey: .autoSkipIntro)
        try c.encode(autoPlayNext, forKey: .autoPlayNext)
        try c.encode(metadataLanguage, forKey: .metadataLanguage)
        try c.encode(skipCommercials, forKey: .skipCommercials)
        try c.encode(skipIntro, forKey: .skipIntro)
        try c.encode(skipRecap, forKey: .skipRecap)
        try c.encode(skipCredits, forKey: .skipCredits)
        try c.encode(downloadsDeleteWatched, forKey: .downloadsDeleteWatched)
    }
}

// MARK: - Qualities

struct QualityProfile: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var label: String
    var maxHeight: Int?
    var videoBitrate: Int?
    var audioBitrate: Int?

    static let defaults: [QualityProfile] = [
        .init(id: "original", label: "Original"),
        .init(id: "1080p-8", label: "1080p (8 Mbps)", maxHeight: 1080, videoBitrate: 8000, audioBitrate: 192),
        .init(id: "1080p-4", label: "1080p (4 Mbps)", maxHeight: 1080, videoBitrate: 4000, audioBitrate: 160),
        .init(id: "720p-3", label: "720p (3 Mbps)", maxHeight: 720, videoBitrate: 3000, audioBitrate: 128),
        .init(id: "720p-1.5", label: "720p (1,5 Mbps)", maxHeight: 720, videoBitrate: 1500, audioBitrate: 128),
        .init(id: "480p-1", label: "480p (1 Mbps)", maxHeight: 480, videoBitrate: 1000, audioBitrate: 96),
        .init(id: "360p-0.5", label: "360p (0,5 Mbps)", maxHeight: 360, videoBitrate: 500, audioBitrate: 64),
    ]

    init(id: String, label: String, maxHeight: Int? = nil, videoBitrate: Int? = nil, audioBitrate: Int? = nil) {
        self.id = id
        self.label = label
        self.maxHeight = maxHeight
        self.videoBitrate = videoBitrate
        self.audioBitrate = audioBitrate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = c.value(.label, id)
        maxHeight = c.optional(.maxHeight)
        videoBitrate = c.optional(.videoBitrate)
        audioBitrate = c.optional(.audioBitrate)
    }

    static func label(for id: String, in list: [QualityProfile] = defaults) -> String {
        list.first(where: { $0.id == id })?.label ?? defaults.first(where: { $0.id == id })?.label ?? id
    }
}

// MARK: - Items

enum ItemType: String, Codable, Hashable, Sendable {
    case movie, show, season, episode, unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ItemType(rawValue: raw) ?? .unknown
    }
}

struct UserData: Codable, Hashable, Sendable {
    var played: Bool = false
    var position: Double = 0
    var progress: Double = 0
    var lastPlayedAt: String?
    var favorite: Bool = false
    var playCount: Int = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        played = c.value(.played, false)
        position = c.value(.position, 0)
        progress = c.value(.progress, 0)
        lastPlayedAt = c.optional(.lastPlayedAt)
        favorite = c.value(.favorite, false)
        playCount = c.value(.playCount, 0)
    }

    /// True when the item is partially watched and can be resumed.
    var isResumable: Bool { position > 5 && progress > 0 && progress < 0.95 && !played }
}

struct ItemSummary: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var type: ItemType
    var title: String
    var year: Int?
    var posterUrl: String?
    var backdropUrl: String?
    var thumbUrl: String?
    var logoUrl: String?
    var rating: Double?
    /// Critics' score 0–100 (Jellyfin engine), nil without one.
    var criticRating: Double?
    var officialRating: String?
    var runtime: Double?
    var genres: [String]
    var showId: String?
    var showTitle: String?
    var seasonId: String?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var episodeEnd: Int?
    /// Episoder: tittelen er bare «Episode 3» (serveren fant ikke noe ekte navn). nil fra eldre servere – se Format.episodeTitle.
    var titleIsGeneric: Bool?
    var childCount: Int?
    var unplayedCount: Int?
    var premiereDate: String?
    var addedAt: String?
    /// Episodes (lists) and full details.
    var overview: String?
    /// Quality pills from the server («4K», «1080P», «DOLBY VISION», «ATMOS», «EAC3» …).
    var badges: [String]
    var userData: UserData
    /// Fant ingen treff i metadatakildene («UTEN TREFF» på kortene på Mac og web).
    var unmatched: Bool = false

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = c.value(.type, .unknown)
        // «Season 1» → «Sesong 1» overalt (kort, rader, sesongvelgeren og sesongsiden)
        let rawTitle: String = c.value(.title, "")
        title = type == .season ? Format.seasonTitle(rawTitle) : rawTitle
        year = c.optional(.year)
        posterUrl = c.optional(.posterUrl)
        backdropUrl = c.optional(.backdropUrl)
        thumbUrl = c.optional(.thumbUrl)
        logoUrl = c.optional(.logoUrl)
        rating = c.optional(.rating)
        criticRating = c.optional(.criticRating)
        officialRating = c.optional(.officialRating)
        runtime = c.optional(.runtime)
        genres = c.value(.genres, [])
        showId = c.optional(.showId)
        showTitle = c.optional(.showTitle)
        seasonId = c.optional(.seasonId)
        seasonNumber = c.optional(.seasonNumber)
        episodeNumber = c.optional(.episodeNumber)
        episodeEnd = c.optional(.episodeEnd)
        titleIsGeneric = c.optional(.titleIsGeneric)
        childCount = c.optional(.childCount)
        unplayedCount = c.optional(.unplayedCount)
        premiereDate = c.optional(.premiereDate)
        addedAt = c.optional(.addedAt)
        overview = c.optional(.overview)
        badges = c.value(.badges, [])
        userData = c.value(.userData, UserData())
        unmatched = c.value(.unmatched, false)
    }
}

struct ExternalIds: Codable, Hashable, Sendable {
    var tmdb: Int?
    var imdb: String?
    var tvdb: Int?
}

struct Credit: Codable, Hashable, Sendable, Identifiable {
    var personId: String
    var name: String
    var role: String
    var profileUrl: String?
    /// Episodes: guest star of this episode (the show's regulars come first).
    var guest: Bool = false

    var id: String { personId + "|" + role }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        personId = c.value(.personId, UUID().uuidString)
        name = c.value(.name, "")
        role = c.value(.role, "")
        profileUrl = c.optional(.profileUrl)
        guest = c.value(.guest, false)
    }
}

enum HDRFormat: String, Codable, Hashable, Sendable {
    case sdr = "SDR", hdr10 = "HDR10", hlg = "HLG", dolbyVision = "DV"

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = HDRFormat(rawValue: raw) ?? .sdr
    }

    var badge: String? {
        switch self {
        case .sdr: nil
        case .hdr10: "HDR10"
        case .hlg: "HLG"
        case .dolbyVision: "Dolby Vision"
        }
    }
}

struct VideoInfo: Codable, Hashable, Sendable {
    var codec: String
    var width: Int
    var height: Int
    var profile: String?
    var hdr: HDRFormat
    var bitDepth: Int
    /// Bildefrekvens (23,976, 25, 50 …) – Apple TV bytter skjermmodus til den. nil på eldre servere.
    var fps: Double?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        codec = c.value(.codec, "")
        width = c.value(.width, 0)
        height = c.value(.height, 0)
        profile = c.optional(.profile)
        hdr = c.value(.hdr, .sdr)
        bitDepth = c.value(.bitDepth, 8)
        fps = c.optional(.fps)
    }
}

struct AudioTrack: Codable, Hashable, Sendable, Identifiable {
    var index: Int
    var language: String?
    var title: String?
    var codec: String
    var channels: Int
    var `default`: Bool

    var id: Int { index }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = c.value(.index, 0)
        language = c.optional(.language)
        title = c.optional(.title)
        codec = c.value(.codec, "")
        channels = c.value(.channels, 2)
        `default` = c.value(.default, false)
    }

    var displayName: String {
        var parts = [Lang.name(language)]
        if let title, !title.isEmpty, title.lowercased() != Lang.name(language).lowercased() { parts.append(title) }
        parts.append(Format.channels(channels) + " " + codec.uppercased())
        return parts.joined(separator: " · ")
    }
}

enum SubtitleSource: String, Codable, Hashable, Sendable {
    case embedded, external, downloaded, uploaded

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SubtitleSource(rawValue: raw) ?? .external
    }
}

struct SubtitleTrack: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var language: String?
    var title: String?
    var format: String
    var source: SubtitleSource
    var forced: Bool
    var `default`: Bool
    var textBased: Bool
    var offsetMs: Double
    var edited: Bool
    var url: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        language = c.optional(.language)
        title = c.optional(.title)
        format = c.value(.format, "vtt")
        source = c.value(.source, .external)
        forced = c.value(.forced, false)
        `default` = c.value(.default, false)
        textBased = c.value(.textBased, true)
        offsetMs = c.value(.offsetMs, 0)
        edited = c.value(.edited, false)
        url = c.optional(.url)
    }

    var displayName: String {
        var name = Lang.name(language)
        if let title, !title.isEmpty, title.lowercased() != name.lowercased() { name += " – " + title }
        if forced { name += " (tvungen)" }
        if !textBased { name += " (bilde)" }
        return name
    }
}

struct MediaSource: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var path: String
    var container: String
    var size: Int64
    var duration: Double
    var bitrate: Double
    var video: VideoInfo?
    var audioTracks: [AudioTrack]
    var subtitleTracks: [SubtitleTrack]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        path = c.value(.path, "")
        container = c.value(.container, "")
        size = c.value(.size, 0)
        duration = c.value(.duration, 0)
        bitrate = c.value(.bitrate, 0)
        video = c.optional(.video)
        audioTracks = c.value(.audioTracks, [])
        subtitleTracks = c.value(.subtitleTracks, [])
    }

    /// Badges shown on the detail page (4K, HDR10, Dolby Vision, 5.1, Atmos ...).
    var badges: [String] {
        var result: [String] = []
        if let video {
            if video.width >= 3200 || video.height >= 2000 { result.append("4K") }
            else if video.height >= 1000 || video.width >= 1900 { result.append("HD") }
            if let hdr = video.hdr.badge { result.append(hdr) }
        }
        if let best = audioTracks.max(by: { $0.channels < $1.channels }) {
            let title = (best.title ?? "").lowercased()
            if title.contains("atmos") {
                result.append("Dolby Atmos")
            } else if best.channels >= 6 {
                result.append(best.channels >= 8 ? "7.1" : "5.1")
            }
        }
        return result
    }
}

enum SegmentType: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case intro, recap, credits, preview
    /// Reklamepause (opptak fra Direkte-TV, funnet med Comskip eller svart bilde + stillhet)
    case commercial

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SegmentType(rawValue: raw) ?? .preview
    }

    var label: String {
        switch self {
        case .intro: "Intro"
        case .recap: "Sammendrag"
        case .credits: "Rulletekst"
        case .preview: "Forhåndsvisning"
        case .commercial: "Reklame"
        }
    }
}

struct MediaSegment: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var type: SegmentType
    var start: Double
    var end: Double
    var source: String

    init(id: String = UUID().uuidString, type: SegmentType, start: Double, end: Double, source: String = "manual") {
        self.id = id
        self.type = type
        self.start = start
        self.end = end
        self.source = source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID().uuidString)
        type = c.value(.type, .preview)
        start = c.value(.start, 0)
        end = c.value(.end, 0)
        source = c.value(.source, "detected")
    }
}

/// `ItemDetail = ItemSummary & {...}` – all summary fields (incl. overview, premiereDate) are reachable
/// through dynamic member lookup.
@dynamicMemberLookup
struct ItemDetail: Codable, Hashable, Sendable, Identifiable {
    var summary: ItemSummary
    var originalTitle: String?
    var tagline: String?
    var studios: [String]
    var status: String?
    var externalIds: ExternalIds?
    var cast: [Credit]
    var crew: [Credit]
    var mediaSources: [MediaSource]
    var seasons: [ItemSummary]?
    var nextUp: ItemSummary?
    var segments: [MediaSegment]
    var lockedFields: [String]
    var trailerUrl: String?

    var id: String { summary.id }

    subscript<T>(dynamicMember keyPath: WritableKeyPath<ItemSummary, T>) -> T {
        get { summary[keyPath: keyPath] }
        set { summary[keyPath: keyPath] = newValue }
    }

    enum CodingKeys: String, CodingKey {
        case originalTitle, tagline, studios, status, externalIds, cast, crew,
             mediaSources, seasons, nextUp, segments, lockedFields, trailerUrl
    }

    init(from decoder: Decoder) throws {
        summary = try ItemSummary(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        originalTitle = c.optional(.originalTitle)
        tagline = c.optional(.tagline)
        studios = c.value(.studios, [])
        status = c.optional(.status)
        externalIds = c.optional(.externalIds)
        cast = c.value(.cast, [])
        crew = c.value(.crew, [])
        mediaSources = c.value(.mediaSources, [])
        seasons = c.optional(.seasons)
        nextUp = c.optional(.nextUp)
        segments = c.value(.segments, [])
        lockedFields = c.value(.lockedFields, [])
        trailerUrl = c.optional(.trailerUrl)
    }

    func encode(to encoder: Encoder) throws {
        try summary.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(originalTitle, forKey: .originalTitle)
        try c.encodeIfPresent(tagline, forKey: .tagline)
        try c.encode(studios, forKey: .studios)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(externalIds, forKey: .externalIds)
        try c.encode(cast, forKey: .cast)
        try c.encode(crew, forKey: .crew)
        try c.encode(mediaSources, forKey: .mediaSources)
        try c.encodeIfPresent(seasons, forKey: .seasons)
        try c.encodeIfPresent(nextUp, forKey: .nextUp)
        try c.encode(segments, forKey: .segments)
        try c.encode(lockedFields, forKey: .lockedFields)
        try c.encodeIfPresent(trailerUrl, forKey: .trailerUrl)
    }
}

// MARK: - Home / libraries / search

struct HomeRow: Codable, Hashable, Sendable {
    var title: String
    var reason: String
    var items: [ItemSummary]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.value(.title, "")
        reason = c.value(.reason, "genre")
        items = c.value(.items, [])
    }
}

struct HomeResponse: Codable, Hashable, Sendable {
    var continueWatching: [ItemSummary]
    var nextUp: [ItemSummary]
    var recentMovies: [ItemSummary]
    var recentShows: [ItemSummary]
    /// «Nylig utgitte episoder»: utgitt de siste 60 dagene, nyeste først, sette og usette (nyere servere).
    var recentlyReleasedEpisodes: [ItemSummary]
    /// «Nylig utgitte filmer»: samme utvalg for filmer (nyere servere).
    var recentlyReleasedMovies: [ItemSummary]
    var featured: [ItemDetail]
    var rows: [HomeRow]
    /// «Populært på serveren» (optional; newer servers).
    var popular: [ItemSummary]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        popular = c.value(.popular, [])
        continueWatching = c.value(.continueWatching, [])
        nextUp = c.value(.nextUp, [])
        recentMovies = c.value(.recentMovies, [])
        recentShows = c.value(.recentShows, [])
        recentlyReleasedEpisodes = c.value(.recentlyReleasedEpisodes, [])
        recentlyReleasedMovies = c.value(.recentlyReleasedMovies, [])
        featured = c.value(.featured, [])
        rows = c.value(.rows, [])
    }
}

/// `/api/calendar` – episodes (and, with Sonarr/Radarr, upcoming releases) grouped by air date.
struct CalendarDay: Decodable, Hashable, Sendable, Identifiable {
    var date: String
    var items: [CalendarEntry]
    var id: String { date }

    enum CodingKeys: String, CodingKey { case date, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.value(.date, "")
        // Element-wise, so one odd Sonarr/Radarr entry does not empty the whole day.
        items = (c.optional(.items) as [Lenient<CalendarEntry>]?)?.compactMap(\.value) ?? []
    }

    /// Only the entries that are in the Skjold library (for rows that navigate / play).
    var libraryItems: [ItemSummary] {
        items.filter(\.isInLibrary).map(\.librarySummary)
    }
}

struct CalendarResponse: Decodable, Sendable {
    var days: [CalendarDay]

    enum CodingKeys: String, CodingKey { case days }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = c.value(.days, [])
    }
}

struct Library: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var type: String
    var paths: [String]?
    var itemCount: Int?
    var lastScanAt: String?
}

struct ItemsPage: Codable, Sendable {
    var items: [ItemSummary]
    var total: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.value(.items, [])
        total = c.value(.total, items.count)
    }
}

struct Genre: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var count: Int?
    var backdropUrl: String?
    /// Dempet farge til flisen i «Kategorier» («#386270»). Mangler hos eldre servere.
    var color: String?
    var id: String { name }
}

/// En rad i «Anbefalt» på biblioteksidene (`GET /api/recommended?layout=extended`).
struct LibraryRow: Decodable, Identifiable, Sendable {
    var key: String
    var title: String
    /// Spørrestreng til «Se alle» («?tab=library&sort=added&order=desc»).
    var seeAll: String?
    var items: [ItemSummary]
    var id: String { key }

    enum CodingKeys: String, CodingKey { case key, title, seeAll, items }

    init(key: String, title: String, seeAll: String? = nil, items: [ItemSummary]) {
        self.key = key
        self.title = title
        self.seeAll = seeAll
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.value(.title, "")
        key = c.value(.key, title)
        seeAll = c.optional(.seeAll)
        items = c.value(.items, [])
    }
}

struct LibraryRowsResponse: Decodable, Sendable {
    var rows: [LibraryRow]

    enum CodingKeys: String, CodingKey { case rows }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rows = c.value(.rows, [])
    }
}

struct Person: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var profileUrl: String?
    var knownFor: String?
}

struct PersonCreditItem: Decodable, Hashable, Sendable, Identifiable {
    var summary: ItemSummary
    var role: String
    /// Biblioteket tittelen ligger i (personsiden: «Mediebiblioteker»).
    var libraryId: String?

    var id: String { summary.id + "|" + role }

    enum CodingKeys: String, CodingKey { case role, libraryId }

    init(from decoder: Decoder) throws {
        summary = try ItemSummary(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = c.value(.role, "")
        libraryId = c.optional(.libraryId)
    }
}

/// Personsiden (docs/API.md «Personsiden»): en lenke til en profil (Instagram, X, IMDb …).
struct PersonLink: Decodable, Hashable, Sendable {
    var kind: String
    var url: String
}

/// Et bibliotek personen finnes i («Mediebiblioteker»).
struct PersonLibrary: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var type: String
    var count: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.value(.name, "")
        type = c.value(.type, "movies")
        count = c.value(.count, 0)
    }

    enum CodingKeys: String, CodingKey { case id, name, type, count }
}

/// «Kjent for»: en kjent tittel fra TMDB, også titler som ikke finnes på serveren (`item` er satt når den gjør det).
struct PersonKnownFor: Decodable, Hashable, Sendable, Identifiable {
    var tmdbId: Int
    var mediaType: String
    var title: String
    var year: Int?
    var posterUrl: String?
    var episodeCount: Int?
    var seasonCount: Int?
    var itemId: String?
    var item: ItemSummary?

    var id: String { "\(mediaType):\(tmdbId)" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tmdbId = try c.decode(Int.self, forKey: .tmdbId)
        mediaType = c.value(.mediaType, "movie")
        title = c.value(.title, "")
        year = c.optional(.year)
        posterUrl = c.optional(.posterUrl)
        episodeCount = c.optional(.episodeCount)
        seasonCount = c.optional(.seasonCount)
        itemId = c.optional(.itemId)
        item = c.optional(.item)
    }

    enum CodingKeys: String, CodingKey { case tmdbId, mediaType, title, year, posterUrl, episodeCount, seasonCount, itemId, item }
}

/// «Utvalgte videoer»: en trailer eller et ekstramateriale fra en tittel personen er med i.
struct PersonExtra: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var kind: String
    var runtime: Double?
    var thumbUrl: String?
    var premiereDate: String?
    var parentId: String
    var parentTitle: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = c.value(.title, "")
        kind = c.value(.kind, "other")
        runtime = c.optional(.runtime)
        thumbUrl = c.optional(.thumbUrl)
        premiereDate = c.optional(.premiereDate)
        parentId = c.value(.parentId, "")
        parentTitle = c.value(.parentTitle, "")
    }

    enum CodingKeys: String, CodingKey { case id, title, kind, runtime, thumbUrl, premiereDate, parentId, parentTitle }
}

/// Én rad i filmografien: skuespiller (`acting`), opptreden som seg selv (`self`) eller stab (`crew`, med avdeling).
struct FilmographyEntry: Decodable, Hashable, Sendable, Identifiable {
    var tmdbId: Int?
    var mediaType: String
    var title: String
    var year: Int?
    var kind: String
    var role: String?
    var department: String?
    var episodeCount: Int?
    var itemId: String?

    var id: String { [kind, department ?? "", mediaType, tmdbId.map(String.init) ?? itemId ?? title].joined(separator: "|") }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tmdbId = c.optional(.tmdbId)
        mediaType = c.value(.mediaType, "movie")
        title = c.value(.title, "")
        year = c.optional(.year)
        kind = c.value(.kind, "acting")
        role = c.optional(.role)
        department = c.optional(.department)
        episodeCount = c.optional(.episodeCount)
        itemId = c.optional(.itemId)
    }

    enum CodingKeys: String, CodingKey { case tmdbId, mediaType, title, year, kind, role, department, episodeCount, itemId }
}

struct PersonDetail: Decodable, Hashable, Sendable {
    var id: String
    var name: String
    var profileUrl: String?
    var knownFor: String?
    var biography: String?
    var birthday: String?
    var deathday: String?
    var placeOfBirth: String?
    var items: [PersonCreditItem]
    // Personsiden (docs/API.md «Personsiden»); tomme fra eldre servere.
    var jobs: [String] = []
    var links: [PersonLink] = []
    var serverName: String?
    var libraries: [PersonLibrary] = []
    var knownForTitles: [PersonKnownFor] = []
    var watched: [ItemSummary] = []
    var extras: [PersonExtra] = []
    var filmography: [FilmographyEntry] = []

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.value(.name, "")
        profileUrl = c.optional(.profileUrl)
        knownFor = c.optional(.knownFor)
        biography = c.optional(.biography)
        birthday = c.optional(.birthday)
        deathday = c.optional(.deathday)
        placeOfBirth = c.optional(.placeOfBirth)
        items = (c.optional(.items) as LenientList<PersonCreditItem>?)?.values ?? []
        jobs = c.value(.jobs, [])
        links = (c.optional(.links) as LenientList<PersonLink>?)?.values ?? []
        serverName = c.optional(.serverName)
        libraries = (c.optional(.libraries) as LenientList<PersonLibrary>?)?.values ?? []
        knownForTitles = (c.optional(.knownForTitles) as LenientList<PersonKnownFor>?)?.values ?? []
        watched = (c.optional(.watched) as LenientList<ItemSummary>?)?.values ?? []
        extras = (c.optional(.extras) as LenientList<PersonExtra>?)?.values ?? []
        filmography = (c.optional(.filmography) as LenientList<FilmographyEntry>?)?.values ?? []
    }

    enum CodingKeys: String, CodingKey {
        case id, name, profileUrl, knownFor, biography, birthday, deathday, placeOfBirth, items
        case jobs, links, serverName, libraries, knownForTitles, watched, extras, filmography
    }
}

struct SearchResults: Decodable, Sendable {
    var movies: [ItemSummary]
    var shows: [ItemSummary]
    var episodes: [ItemSummary]
    var people: [Person]

    var isEmpty: Bool { movies.isEmpty && shows.isEmpty && episodes.isEmpty && people.isEmpty }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        movies = c.value(.movies, [])
        shows = c.value(.shows, [])
        episodes = c.value(.episodes, [])
        people = c.value(.people, [])
    }

    enum CodingKeys: String, CodingKey { case movies, shows, episodes, people }
}

// MARK: - Admin / metadata

struct IdentifyResult: Decodable, Hashable, Sendable, Identifiable {
    var tmdbId: Int
    var title: String
    var year: Int?
    var overview: String?
    var posterUrl: String?
    var type: String?

    var id: Int { tmdbId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tmdbId = try c.decode(Int.self, forKey: .tmdbId)
        title = c.value(.title, "")
        year = c.optional(.year)
        overview = c.optional(.overview)
        posterUrl = c.optional(.posterUrl)
        type = c.optional(.type)
    }

    enum CodingKeys: String, CodingKey { case tmdbId, title, year, overview, posterUrl, type }
}

struct ItemPatch: Encodable, Sendable {
    var title: String?
    var sortTitle: String?
    var year: Int?
    var overview: String?
    var tagline: String?
    var genres: [String]?
    var officialRating: String?
}

struct TaskRef: Decodable, Sendable {
    var taskId: String?
}

/// A JSON id that may be either a string or a number; re-encoded in its original form.
enum FlexibleID: Codable, Hashable, Sendable {
    case string(String)
    case int(Int)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { self = .int(i) } else { self = .string(try c.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .int(let i): try c.encode(i)
        }
    }

    var stringValue: String {
        switch self {
        case .string(let s): s
        case .int(let i): String(i)
        }
    }
}

struct SubtitleSearchResult: Decodable, Hashable, Sendable, Identifiable {
    var provider: String
    var remoteId: FlexibleID
    var language: String?
    var release: String?
    var downloads: Int?
    var rating: Double?
    var hearingImpaired: Bool
    var fileName: String?

    var id: String { provider + ":" + remoteId.stringValue }

    enum CodingKeys: String, CodingKey {
        case provider, remoteId = "id", language, release, downloads, rating, hearingImpaired, fileName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.value(.provider, "")
        remoteId = try c.decode(FlexibleID.self, forKey: .remoteId)
        language = c.optional(.language)
        release = c.optional(.release)
        downloads = c.optional(.downloads)
        rating = c.optional(.rating)
        hearingImpaired = c.value(.hearingImpaired, false)
        fileName = c.optional(.fileName)
    }
}

// MARK: - Downloads

enum DownloadJobStatus: String, Codable, Hashable, Sendable {
    case queued, processing, ready, failed

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = DownloadJobStatus(rawValue: raw) ?? .queued
    }
}

struct DownloadJob: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var itemId: String
    var quality: String
    var status: DownloadJobStatus
    var progress: Double
    var size: Int64?
    var fileUrl: String?
    var item: ItemSummary?
    var subtitles: [SubtitleTrack]
    /// «Slett etter sett» (nil fra eldre servere)
    var deleteWatched: Bool?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        deleteWatched = c.optional(.deleteWatched)
        itemId = c.value(.itemId, "")
        quality = c.value(.quality, "original")
        status = c.value(.status, .queued)
        progress = c.value(.progress, 0)
        size = c.optional(.size)
        fileUrl = c.optional(.fileUrl)
        item = c.optional(.item)
        subtitles = c.value(.subtitles, [])
    }
}

// MARK: - Account

struct DeviceSession: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var type: String
    var createdAt: String?
    var lastSeenAt: String?
    var current: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.value(.name, "Ukjent enhet")
        type = c.value(.type, "")
        createdAt = c.optional(.createdAt)
        lastSeenAt = c.optional(.lastSeenAt)
        current = c.value(.current, false)
    }

    enum CodingKeys: String, CodingKey { case id, name, type, createdAt, lastSeenAt, current }

    var symbol: String {
        switch type {
        case "ios": "iphone"
        case "tvos", "androidtv": "appletv"
        case "macos": "laptopcomputer"
        case "android": "candybarphone"
        default: "globe"
        }
    }
}
