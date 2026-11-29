package no.skjold.core.model

import kotlinx.serialization.Serializable

// Models mirror docs/API.md. All fields have defaults so that a missing/new field on the
// server never breaks decoding (Json is configured with ignoreUnknownKeys + coerceInputValues).

@Serializable
data class SystemInfo(
    val name: String = "Skjold",
    val version: String = "",
    val setupRequired: Boolean = false,
    val remoteUrl: String? = null,
    /** The request reached the server via Cloudflare/internet → treat like mobile data. */
    val isRemote: Boolean = false,
    /** Passwordless sign-in methods (API v2). Defaults to "nothing" on older servers. */
    val auth: AuthMethods = AuthMethods(),
    /** Sonarr/Radarr (docs/ARR.md). Missing on servers without it → calendar releases, «Søk og last ned» and the server queue stay hidden. */
    val arr: ArrInfo? = null,
    /** Household profiles (docs/PROFILES.md). Missing → «Hvem ser på?» stays hidden. */
    val profiles: ProfilesInfo? = null,
)

@Serializable
data class AuthMethods(
    val passkeys: Boolean = false,
    val deviceLogin: Boolean = false,
    val skjoldId: SkjoldIdInfo = SkjoldIdInfo(),
)

@Serializable
data class SkjoldIdInfo(
    val enabled: Boolean = false,
    val label: String = "",
)

// ---- «Logg inn med kode» / «Koble til en enhet» / browser exchange (docs/API.md «Innlogging uten passord»)

@Serializable
data class DeviceStartRequest(val deviceName: String, val deviceType: String)

@Serializable
data class DeviceStartResponse(
    val code: String = "",
    val displayCode: String = "",
    val qrUrl: String = "",
    val pollToken: String = "",
    /** Seconds between polls. */
    val interval: Double = 2.0,
    /** ISO 8601 string or epoch (s/ms) – parsed by [no.skjold.core.auth.DeviceCode.parseExpiry]. */
    val expiresAt: kotlinx.serialization.json.JsonElement? = null,
)

@Serializable
data class DevicePollResponse(
    val status: String = "pending", // pending | approved | denied | expired
    val token: String? = null,
    val user: User? = null,
)

@Serializable
data class DeviceLinkInfo(
    val code: String = "",
    val deviceName: String = "",
    val deviceType: String = "",
    val createdAt: String? = null,
    val ip: String? = null,
)

@Serializable
data class ExchangeRequest(val code: String, val deviceName: String, val deviceType: String)

@Serializable
data class SetupRequest(
    val username: String,
    val password: String,
    val serverName: String? = null,
    val tmdbApiKey: String? = null,
)

@Serializable
data class LoginRequest(
    val username: String,
    val password: String,
    val deviceName: String? = null,
    val deviceType: String? = null,
)

@Serializable
data class AuthResponse(val token: String, val user: User)

@Serializable
data class User(
    val id: String,
    val username: String,
    val isAdmin: Boolean = false,
    val preferences: UserPreferences = UserPreferences(),
    // Household profiles (docs/PROFILES.md) – optional, older servers send none of these.
    val name: String? = null,
    val avatarUrl: String? = null,
    val avatar: ProfileAvatar? = null,
    val isKid: Boolean = false,
    val maxRating: String? = null,
) {
    val displayName: String get() = name?.takeIf { it.isNotBlank() } ?: username
}

/** `Preferences` in API.md. */
@Serializable
data class UserPreferences(
    val subtitleLanguage: String? = null,
    val subtitleMode: String = "auto", // off | auto | always | forcedOnly
    val audioLanguage: String? = null,
    val qualityWifi: String = "original",
    val qualityCellular: String = "720p-3",
    val autoSkipIntro: Boolean = false,
    val autoPlayNext: Boolean = true,
    val metadataLanguage: String = "nb-NO",
)

@Serializable
data class Quality(
    val id: String,
    val label: String,
    val maxHeight: Int? = null,
    val videoBitrate: Int? = null,
    val audioBitrate: Int? = null,
)

object Qualities {
    const val ORIGINAL = "original"

    /** Fallback if `/api/qualities` is unreachable. */
    val defaults = listOf(
        Quality("original", "Original"),
        Quality("1080p-8", "1080p (8 Mbps)", 1080, 8000, 192),
        Quality("1080p-4", "1080p (4 Mbps)", 1080, 4000, 160),
        Quality("720p-3", "720p (3 Mbps)", 720, 3000, 128),
        Quality("720p-1.5", "720p (1,5 Mbps)", 720, 1500, 128),
        Quality("480p-1", "480p (1 Mbps)", 480, 1000, 96),
        Quality("360p-0.5", "360p (0,5 Mbps)", 360, 500, 64),
    )

    fun label(id: String?): String = defaults.firstOrNull { it.id == id }?.label ?: (id ?: "Original")
}

@Serializable
data class UserData(
    val played: Boolean = false,
    val position: Double = 0.0,
    val progress: Double = 0.0,
    val lastPlayedAt: String? = null,
    val favorite: Boolean = false,
    val playCount: Int = 0,
)

object ItemType {
    const val MOVIE = "movie"
    const val SHOW = "show"
    const val SEASON = "season"
    const val EPISODE = "episode"
}

/** Common fields of [ItemSummary] and [ItemDetail] so UI components accept both. */
interface BaseItem {
    val id: String
    val type: String
    val title: String
    val year: Int?
    val posterUrl: String?
    val backdropUrl: String?
    val thumbUrl: String?
    val logoUrl: String?
    val rating: Double?
    val officialRating: String?
    val runtime: Double?
    val genres: List<String>
    val showId: String?
    val showTitle: String?
    val seasonId: String?
    val seasonNumber: Int?
    val episodeNumber: Int?
    val childCount: Int?
    val unplayedCount: Int?
    val userData: UserData
}

@Serializable
data class ItemSummary(
    override val id: String,
    override val type: String = ItemType.MOVIE,
    override val title: String = "",
    override val year: Int? = null,
    override val posterUrl: String? = null,
    override val backdropUrl: String? = null,
    override val thumbUrl: String? = null,
    override val logoUrl: String? = null,
    override val rating: Double? = null,
    override val officialRating: String? = null,
    override val runtime: Double? = null,
    override val genres: List<String> = emptyList(),
    override val showId: String? = null,
    override val showTitle: String? = null,
    override val seasonId: String? = null,
    override val seasonNumber: Int? = null,
    override val episodeNumber: Int? = null,
    override val childCount: Int? = null,
    override val unplayedCount: Int? = null,
    override val userData: UserData = UserData(),
    /** Multi-episode files (S01E01E02). */
    val episodeEnd: Int? = null,
    val premiereDate: String? = null,
    val addedAt: String? = null,
    /** Only present in `/api/people/:id` items. */
    val role: String? = null,
    /** Episodes only (for episode lists). */
    val overview: String? = null,
) : BaseItem

@Serializable
data class ExternalIds(
    val tmdb: Long? = null,
    val imdb: String? = null,
    val tvdb: Long? = null,
)

@Serializable
data class Credit(
    val personId: String,
    val name: String = "",
    val role: String = "",
    val profileUrl: String? = null,
    /** Episodes: guest star of this episode (the show's regulars come first). */
    val guest: Boolean = false,
)

@Serializable
data class VideoInfo(
    val codec: String = "",
    val width: Int = 0,
    val height: Int = 0,
    val profile: String? = null,
    val hdr: String = "SDR", // SDR | HDR10 | HLG | DV
    val bitDepth: Int = 8,
)

@Serializable
data class AudioTrack(
    val index: Int,
    val language: String? = null,
    val title: String? = null,
    val codec: String = "",
    val channels: Int = 2,
    val default: Boolean = false,
)

@Serializable
data class SubtitleTrack(
    val id: String,
    val language: String? = null,
    val title: String? = null,
    val format: String = "",
    val source: String = "embedded",
    val forced: Boolean = false,
    val default: Boolean = false,
    val textBased: Boolean = true,
    val offsetMs: Int = 0,
    val edited: Boolean = false,
    val url: String? = null,
)

@Serializable
data class MediaSource(
    val id: String,
    val path: String = "",
    val container: String = "",
    val size: Long = 0,
    val duration: Double = 0.0,
    val bitrate: Double = 0.0,
    val video: VideoInfo? = null,
    val audioTracks: List<AudioTrack> = emptyList(),
    val subtitleTracks: List<SubtitleTrack> = emptyList(),
)

object SegmentType {
    const val INTRO = "intro"
    const val RECAP = "recap"
    const val CREDITS = "credits"
    const val PREVIEW = "preview"
}

@Serializable
data class MediaSegment(
    val id: String = "",
    val type: String,
    val start: Double,
    val end: Double,
    val source: String = "manual",
)

@Serializable
data class ItemDetail(
    override val id: String,
    override val type: String = ItemType.MOVIE,
    override val title: String = "",
    override val year: Int? = null,
    override val posterUrl: String? = null,
    override val backdropUrl: String? = null,
    override val thumbUrl: String? = null,
    override val logoUrl: String? = null,
    override val rating: Double? = null,
    override val officialRating: String? = null,
    override val runtime: Double? = null,
    override val genres: List<String> = emptyList(),
    override val showId: String? = null,
    override val showTitle: String? = null,
    override val seasonId: String? = null,
    override val seasonNumber: Int? = null,
    override val episodeNumber: Int? = null,
    override val childCount: Int? = null,
    override val unplayedCount: Int? = null,
    override val userData: UserData = UserData(),
    val originalTitle: String? = null,
    val overview: String? = null,
    val tagline: String? = null,
    val premiereDate: String? = null,
    val studios: List<String> = emptyList(),
    val status: String? = null,
    val externalIds: ExternalIds = ExternalIds(),
    val cast: List<Credit> = emptyList(),
    val crew: List<Credit> = emptyList(),
    val mediaSources: List<MediaSource> = emptyList(),
    val seasons: List<ItemSummary>? = null,
    val nextUp: ItemSummary? = null,
    val segments: List<MediaSegment> = emptyList(),
    val lockedFields: List<String> = emptyList(),
    val trailerUrl: String? = null,
) : BaseItem

fun BaseItem.toSummary(): ItemSummary = this as? ItemSummary ?: ItemSummary(
    id = id, type = type, title = title, year = year, posterUrl = posterUrl, backdropUrl = backdropUrl,
    thumbUrl = thumbUrl, logoUrl = logoUrl, rating = rating, officialRating = officialRating, runtime = runtime,
    genres = genres, showId = showId, showTitle = showTitle, seasonId = seasonId, seasonNumber = seasonNumber,
    episodeNumber = episodeNumber, childCount = childCount, unplayedCount = unplayedCount, userData = userData,
    overview = (this as? ItemDetail)?.overview,
)

fun BaseItem.withUserData(data: UserData): BaseItem = when (this) {
    is ItemDetail -> copy(userData = data)
    is ItemSummary -> copy(userData = data)
    else -> toSummary().copy(userData = data)
}

@Serializable
data class HomeRow(
    val title: String = "",
    val reason: String = "",
    val items: List<ItemSummary> = emptyList(),
)

@Serializable
data class HomeResponse(
    val continueWatching: List<ItemSummary> = emptyList(),
    val nextUp: List<ItemSummary> = emptyList(),
    val recentMovies: List<ItemSummary> = emptyList(),
    val recentShows: List<ItemSummary> = emptyList(),
    val featured: List<ItemDetail> = emptyList(),
    val rows: List<HomeRow> = emptyList(),
)

@Serializable
data class Library(
    val id: String,
    val name: String = "",
    val type: String = "movies",
    val paths: List<String> = emptyList(),
    val itemCount: Int = 0,
    val lastScanAt: String? = null,
)

@Serializable
data class ItemsPage(
    val items: List<ItemSummary> = emptyList(),
    val total: Int = 0,
)

@Serializable
data class Genre(
    val name: String,
    val count: Int = 0,
    val backdropUrl: String? = null,
)

@Serializable
data class Person(
    val id: String,
    val name: String = "",
    val profileUrl: String? = null,
    val knownFor: String? = null,
)

@Serializable
data class PersonDetail(
    val id: String,
    val name: String = "",
    val profileUrl: String? = null,
    val knownFor: String? = null,
    val biography: String? = null,
    val birthday: String? = null,
    val deathday: String? = null,
    val placeOfBirth: String? = null,
    val items: List<ItemSummary> = emptyList(),
)

@Serializable
data class SearchResults(
    val movies: List<ItemSummary> = emptyList(),
    val shows: List<ItemSummary> = emptyList(),
    val episodes: List<ItemSummary> = emptyList(),
    val people: List<Person> = emptyList(),
) {
    val isEmpty: Boolean get() = movies.isEmpty() && shows.isEmpty() && episodes.isEmpty() && people.isEmpty()
}

@Serializable
data class IdentifyResult(
    val tmdbId: Long,
    val title: String = "",
    val year: Int? = null,
    val overview: String? = null,
    val posterUrl: String? = null, // absolute TMDB url
    val type: String = ItemType.MOVIE,
)

@Serializable
data class IdentifyRequest(val tmdbId: Long)

@Serializable
data class DeviceProfile(
    val name: String,
    val containers: List<String>,
    val videoCodecs: List<String>,
    val audioCodecs: List<String>,
    val maxHeight: Int? = null,
    val supportsHdr: Boolean? = null,
)

@Serializable
data class PlaybackInfo(
    val sessionId: String,
    val method: String = "direct", // direct | remux | transcode
    val url: String,
    val isHls: Boolean = false,
    val duration: Double = 0.0,
    val startPosition: Double = 0.0,
    val mediaSourceId: String = "",
    val quality: String = Qualities.ORIGINAL,
    val audioTracks: List<AudioTrack> = emptyList(),
    val subtitleTracks: List<SubtitleTrack> = emptyList(),
    val selectedAudioIndex: Int? = null,
    val selectedSubtitleId: String? = null,
    /** Image subtitle burned into the video – don't render it client side. */
    val subtitleBurnedIn: Boolean = false,
    val segments: List<MediaSegment> = emptyList(),
    val nextEpisode: ItemSummary? = null,
    /** Human readable (Norwegian), e.g. "lydkodek dts støttes ikke". */
    val transcodeReasons: List<String> = emptyList(),
    val trickplayUrl: String? = null,
    // Casting (docs/API.md «Casting») – absolute URLs, the receiver fetches them itself.
    val castTarget: String? = null,
    /** "hls" = text subtitles inside the HLS stream, otherwise "sidecar". */
    val subtitleDelivery: String? = null,
    val castBaseUrl: String? = null,
    val castUrl: String? = null,
    /** "ts" | "fmp4". */
    val hlsSegmentFormat: String? = null,
    val castSubtitles: List<CastSubtitle> = emptyList(),
)

/** Sidecar WebVTT for a cast receiver (absolute URL, no auth, CORS). */
@Serializable
data class CastSubtitle(
    val id: String,
    val language: String? = null,
    val title: String? = null,
    val forced: Boolean = false,
    val url: String,
)

@Serializable
data class ProgressReport(
    val itemId: String,
    val sessionId: String? = null,
    val position: Double,
    val paused: Boolean,
    val event: String? = null, // start | progress | stop
)

@Serializable
data class SegmentInput(val type: String, val start: Double, val end: Double)

@Serializable
data class SegmentsUpdate(val segments: List<SegmentInput>)

@Serializable
data class TaskRef(val taskId: String = "")

@Serializable
data class DownloadRequest(
    val itemId: String,
    val quality: String,
    val audioIndex: Int? = null,
)

object DownloadStatus {
    const val QUEUED = "queued"
    const val PROCESSING = "processing"
    const val READY = "ready"
    const val FAILED = "failed"
}

@Serializable
data class DownloadJob(
    val id: String,
    val itemId: String,
    val quality: String = Qualities.ORIGINAL,
    val status: String = DownloadStatus.QUEUED,
    val progress: Double = 0.0,
    val size: Long? = null,
    val fileUrl: String? = null,
    val item: ItemSummary,
    val subtitles: List<SubtitleTrack> = emptyList(),
)

@Serializable
data class ChangePasswordRequest(val currentPassword: String, val newPassword: String)

@Serializable
data class Device(
    val id: String,
    val name: String = "",
    val type: String = "",
    val createdAt: String? = null,
    val lastSeenAt: String? = null,
    val current: Boolean = false,
    /** «Del enheten med husstanden» (docs/PROFILES.md). Null on older servers. */
    val householdDevice: Boolean? = null,
)

@Serializable
data class SubtitleSearchResult(
    val provider: String,
    val id: String,
    val language: String? = null,
    val release: String? = null,
    val downloads: Int? = null,
    val rating: Double? = null,
    val hearingImpaired: Boolean = false,
    val fileName: String? = null,
)

@Serializable
data class SubtitleDownloadRequest(val provider: String, val id: String)
