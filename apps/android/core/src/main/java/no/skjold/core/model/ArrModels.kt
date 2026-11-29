package no.skjold.core.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

// Sonarr / Radarr through Skjold (docs/ARR.md). Every field is optional with a default – the server is built in
// parallel and Sonarr/Radarr data is messy, so unknown/missing values must never break decoding.

/** `/api/system/info` → `arr`. */
@Serializable
data class ArrInfo(
    val sonarr: Boolean = false,
    val radarr: Boolean = false,
    val requests: Boolean = false,
) {
    val any: Boolean get() = sonarr || radarr
}

/** Status values used by search results, show episodes, calendar items and requests. */
object ArrStatus {
    const val AVAILABLE = "available"
    const val REQUESTED = "requested"
    const val DOWNLOADING = "downloading"
    const val QUEUED = "queued"
    const val MISSING = "missing"
    const val UPCOMING = "upcoming"
    const val UNMONITORED = "unmonitored"
    const val NOT_REQUESTED = "notRequested"
}

object ArrRequestStatus {
    const val PENDING = "pending"
    const val APPROVED = "approved"
    const val DECLINED = "declined"
    const val DONE = "done"
    const val FAILED = "failed"
}

/** Numbers or strings (ids from SQLite/Sonarr) → plain text. */
fun JsonElement?.text(): String? = when (this) {
    null, JsonNull -> null
    is JsonPrimitive -> content.takeIf { it.isNotBlank() && it != "null" }
    is JsonObject -> (this["name"] ?: this["label"] ?: this["title"])?.text()
    else -> null
}

// ---- search: GET /api/arr/search?q=&type=movie|show|all

@Serializable
data class ArrMovie(
    val tmdbId: Long = 0,
    val imdbId: String? = null,
    val title: String = "",
    val year: Int? = null,
    val overview: String? = null,
    val posterUrl: String? = null,
    val status: String = ArrStatus.NOT_REQUESTED,
    val libraryItemId: String? = null,
    val radarrId: Long? = null,
    val requestId: JsonElement? = null,
    val runtime: Double? = null,
    val progress: Double? = null,
)

@Serializable
data class ArrShow(
    val tvdbId: Long = 0,
    val tmdbId: Long? = null,
    val title: String = "",
    val year: Int? = null,
    val overview: String? = null,
    val posterUrl: String? = null,
    val network: String? = null,
    val seasonCount: Int = 0,
    val status: String = ArrStatus.NOT_REQUESTED,
    val libraryItemId: String? = null,
    val sonarrId: Long? = null,
    val requestId: JsonElement? = null,
)

@Serializable
data class ArrSearchResults(
    val movies: List<ArrMovie> = emptyList(),
    val shows: List<ArrShow> = emptyList(),
) {
    val isEmpty: Boolean get() = movies.isEmpty() && shows.isEmpty()
}

// ---- GET /api/arr/show/:tvdbId

@Serializable
data class ArrEpisode(
    val id: JsonElement? = null,
    val seasonNumber: Int = 0,
    val episodeNumber: Int = 0,
    val title: String = "",
    val overview: String? = null,
    val airDateUtc: String? = null,
    val airDate: String? = null,
    val status: String = ArrStatus.MISSING,
    val hasFile: Boolean = false,
    val monitored: Boolean = false,
    val libraryItemId: String? = null,
    val inLibrary: Boolean? = null,
    val progress: Double? = null,
) {
    val isAvailable: Boolean get() = status == ArrStatus.AVAILABLE || inLibrary == true || libraryItemId != null
    val code: String get() = "S$seasonNumber E$episodeNumber"
}

@Serializable
data class ArrSeason(
    val seasonNumber: Int = 0,
    val monitored: Boolean = false,
    val episodeCount: Int? = null,
    val episodes: List<ArrEpisode> = emptyList(),
)

@Serializable
data class ArrShowDetail(
    val tvdbId: Long = 0,
    val tmdbId: Long? = null,
    val title: String = "",
    val year: Int? = null,
    val overview: String? = null,
    val posterUrl: String? = null,
    val backdropUrl: String? = null,
    val network: String? = null,
    val status: String = ArrStatus.NOT_REQUESTED,
    val sonarrId: Long? = null,
    val libraryItemId: String? = null,
    val monitored: Boolean? = null,
    val seasons: List<ArrSeason> = emptyList(),
    /** Some servers may send a flat episode list instead of nesting it per season. */
    val episodes: List<ArrEpisode> = emptyList(),
) {
    /** Seasons with their episodes, whichever shape the server used (specials/season 0 last). */
    fun allSeasons(): List<ArrSeason> {
        val flat = episodes.groupBy { it.seasonNumber }
        val numbers = (seasons.map { it.seasonNumber } + flat.keys).distinct()
            .sortedWith(compareBy({ it == 0 }, { it }))
        return numbers.map { n ->
            val season = seasons.firstOrNull { it.seasonNumber == n } ?: ArrSeason(seasonNumber = n)
            val eps = season.episodes.ifEmpty { flat[n].orEmpty() }.sortedBy { it.episodeNumber }
            season.copy(episodes = eps)
        }
    }

    /** Aired episodes that are neither in Skjold nor on their way. */
    fun missingEpisodes(nowMillis: Long = System.currentTimeMillis()): List<ArrEpisode> =
        allSeasons().filter { it.seasonNumber > 0 }.flatMap { it.episodes }.filter { ep ->
            !ep.isAvailable && ep.status != ArrStatus.DOWNLOADING && ep.status != ArrStatus.QUEUED &&
                ep.status != ArrStatus.UPCOMING && hasAired(ep, nowMillis)
        }

    private fun hasAired(ep: ArrEpisode, now: Long): Boolean {
        val millis = ArrTime.parseMillis(ep.airDateUtc ?: ep.airDate) ?: return ep.status == ArrStatus.MISSING
        return millis <= now
    }
}

// ---- POST /api/arr/requests

/** What to fetch for a show: chosen seasons, everything or only future episodes («Kun nye»). */
sealed interface SeasonSelection {
    data object All : SeasonSelection
    data object Future : SeasonSelection
    data class Seasons(val numbers: List<Int>) : SeasonSelection
}

@Serializable
data class EpisodeRef(val season: Int, val episode: Int)

@Serializable
data class ArrRequest(
    val id: JsonElement? = null,
    val userId: JsonElement? = null,
    val username: String? = null,
    val requestedBy: String? = null,
    val kind: String = "",
    val payload: JsonElement? = null,
    val status: String = "",
    val created: String? = null,
    val createdAt: String? = null,
    val decidedBy: JsonElement? = null,
    val message: String? = null,
    // Optional enrichment (title/poster of what was requested).
    val title: String? = null,
    val subtitle: String? = null,
    val year: Int? = null,
    val posterUrl: String? = null,
) {
    val idText: String? get() = id.text()
    val requester: String? get() = requestedBy ?: username
    val isPending: Boolean get() = status == ArrRequestStatus.PENDING
}

// ---- GET /api/arr/queue

@Serializable
data class ArrQueueItem(
    val id: JsonElement? = null,
    val kind: String = "",
    val title: String = "",
    val subtitle: String? = null,
    val posterUrl: String? = null,
    val progress: Double = 0.0,
    val sizeLeft: Double? = null,
    val size: Double? = null,
    val timeLeft: JsonElement? = null,
    val status: String? = null,
    val quality: JsonElement? = null,
    val requestedBy: String? = null,
) {
    val idText: String? get() = id.text()
}

/** Time parsing shared by calendar and arr screens (ISO 8601 date-time or plain date). */
object ArrTime {
    fun parseMillis(value: String?): Long? {
        if (value.isNullOrBlank()) return null
        return runCatching { java.time.Instant.parse(value).toEpochMilli() }.getOrNull()
            ?: runCatching { java.time.OffsetDateTime.parse(value).toInstant().toEpochMilli() }.getOrNull()
            ?: runCatching {
                java.time.LocalDateTime.parse(value).atZone(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli()
            }.getOrNull()
            ?: runCatching {
                java.time.LocalDate.parse(value.take(10)).atStartOfDay(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli()
            }.getOrNull()
    }

    /** True when the string carries a clock time (not just a date). */
    fun hasTime(value: String?): Boolean = value != null && value.length > 10 && value.contains('T')
}
