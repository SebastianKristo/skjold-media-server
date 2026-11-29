package no.skjold.core.model

import kotlinx.serialization.Serializable

// GET /api/calendar?from&to&scope=mine|all (docs/API.md + docs/ARR.md §2). Library episodes look like ItemSummary
// (+ premiere); Sonarr/Radarr entries add source, airDateUtc, downloadState … – all optional here.

object CalendarScope {
    const val MINE = "mine"
    const val ALL = "all"
}

@Serializable
data class CalendarItem(
    val id: String = "",
    /** null / "library" = Skjold's own library; "sonarr" | "radarr" = upcoming release from the downloader. */
    val source: String? = null,
    val type: String = ItemType.EPISODE,
    val title: String = "",
    val showTitle: String? = null,
    val showId: String? = null,
    val seasonId: String? = null,
    val seasonNumber: Int? = null,
    val episodeNumber: Int? = null,
    val year: Int? = null,
    val overview: String? = null,
    val runtime: Double? = null,
    val network: String? = null,
    val airDateUtc: String? = null,
    val premiereDate: String? = null,
    val posterUrl: String? = null,
    val thumbUrl: String? = null,
    val backdropUrl: String? = null,
    val hasFile: Boolean? = null,
    val monitored: Boolean? = null,
    val libraryItemId: String? = null,
    val premiere: Boolean = false,
    /** queued | downloading | missing | available | upcoming */
    val downloadState: String? = null,
    val progress: Double? = null,
    /** Movies: cinema | digital | physical. */
    val releaseKind: String? = null,
    val userData: UserData = UserData(),
) {
    val isLibraryItem: Boolean get() = source == null || source == "library" || source == "skjold"

    /** Skjold item to open (library entry, or a downloader entry already matched to the library). */
    val openItemId: String? get() = libraryItemId ?: id.takeIf { isLibraryItem && it.isNotBlank() }

    /** Air time in epoch millis (local midnight for date-only values). */
    val airMillis: Long? get() = ArrTime.parseMillis(airDateUtc ?: premiereDate)

    val hasAirTime: Boolean get() = ArrTime.hasTime(airDateUtc ?: premiereDate)

    /** Effective state – derived when the server didn't send `downloadState`. */
    fun state(nowMillis: Long = System.currentTimeMillis()): String = downloadState?.takeIf { it.isNotBlank() } ?: when {
        hasFile == true || (isLibraryItem && id.isNotBlank()) || libraryItemId != null -> ArrStatus.AVAILABLE
        (airMillis ?: 0L) > nowMillis -> ArrStatus.UPCOMING
        monitored == false -> ArrStatus.UNMONITORED
        else -> ArrStatus.MISSING
    }

    /** "S2 · E3" for episodes. */
    val episodeLabel: String? get() = seasonNumber?.let { s -> episodeNumber?.let { e -> "S$s · E$e" } ?: "S$s" }
}

@Serializable
data class CalendarDay(
    /** YYYY-MM-DD */
    val date: String = "",
    val items: List<CalendarItem> = emptyList(),
)

@Serializable
data class CalendarResponse(val days: List<CalendarDay> = emptyList())
