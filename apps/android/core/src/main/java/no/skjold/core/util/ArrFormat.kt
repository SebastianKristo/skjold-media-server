package no.skjold.core.util

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import no.skjold.core.api.SkjoldJson
import no.skjold.core.model.ArrRequest
import no.skjold.core.model.ArrRequestStatus
import no.skjold.core.model.ArrStatus
import no.skjold.core.model.text
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.time.temporal.TemporalAdjusters
import java.util.Locale

// Norwegian labels and date helpers shared by the phone and TV apps for calendar, «Søk og last ned» and the
// server queue (docs/ARR.md).

private val nb: Locale = Locale.forLanguageTag("nb-NO")

/** Kind of status dot/pill. */
enum class StatusTone { Positive, Active, Warning, Neutral }

object ArrLabels {
    fun status(status: String?, progress: Double? = null): String = when (status) {
        ArrStatus.AVAILABLE -> "Tilgjengelig"
        ArrStatus.REQUESTED -> "Forespurt"
        ArrStatus.DOWNLOADING -> progress?.takeIf { it > 0 }?.let { "Laster ned ${(it * 100).toInt()} %" } ?: "Laster ned"
        ArrStatus.QUEUED -> "I kø"
        ArrStatus.MISSING -> "Mangler"
        ArrStatus.UPCOMING -> "Kommer"
        ArrStatus.UNMONITORED -> "Ikke fulgt"
        ArrStatus.NOT_REQUESTED, null, "" -> "Ikke i biblioteket"
        else -> status
    }

    fun tone(status: String?): StatusTone = when (status) {
        ArrStatus.AVAILABLE -> StatusTone.Positive
        ArrStatus.DOWNLOADING, ArrStatus.QUEUED, ArrStatus.REQUESTED -> StatusTone.Active
        ArrStatus.MISSING -> StatusTone.Warning
        else -> StatusTone.Neutral
    }

    fun requestStatus(status: String?): String = when (status) {
        ArrRequestStatus.PENDING -> "Venter på godkjenning"
        ArrRequestStatus.APPROVED -> "Godkjent"
        ArrRequestStatus.DECLINED -> "Avvist"
        ArrRequestStatus.DONE -> "Ferdig"
        ArrRequestStatus.FAILED -> "Feilet"
        null, "" -> "Sendt"
        else -> status
    }

    fun requestTone(status: String?): StatusTone = when (status) {
        ArrRequestStatus.DONE, ArrRequestStatus.APPROVED -> StatusTone.Positive
        ArrRequestStatus.PENDING -> StatusTone.Active
        ArrRequestStatus.DECLINED, ArrRequestStatus.FAILED -> StatusTone.Warning
        else -> StatusTone.Neutral
    }

    /** Snackbar text after creating a request. */
    fun requestCreated(request: ArrRequest): String = when (request.status) {
        ArrRequestStatus.PENDING -> "Forespørselen er sendt til administratoren."
        ArrRequestStatus.DECLINED, ArrRequestStatus.FAILED -> request.message ?: "Forespørselen kunne ikke utføres."
        else -> "Lagt til – nedlastingen starter snart."
    }

    /** Title of a request: the server's enrichment, else what the payload says. */
    fun requestTitle(request: ArrRequest): String {
        request.title?.takeIf { it.isNotBlank() }?.let { t -> return request.year?.let { "$t ($it)" } ?: t }
        val p = payload(request)
        val id = when (request.kind) {
            "movie" -> p?.get("tmdbId").text()?.let { "TMDB $it" }
            else -> p?.get("tvdbId").text()?.let { "TVDB $it" }
        }
        return listOfNotNull(requestKind(request.kind), id).joinToString(" · ")
    }

    /** «Sesong 1, 2» / «Alle sesonger» / «Kun nye episoder» / «3 episoder». */
    fun requestDetail(request: ArrRequest): String? {
        request.subtitle?.takeIf { it.isNotBlank() }?.let { return it }
        val p = payload(request) ?: return null
        return when (request.kind) {
            "show" -> when (val seasons = p["seasons"]) {
                is JsonArray -> seasons.mapNotNull { it.text() }.let { list ->
                    if (list.size == 1) "Sesong ${list[0]}" else "Sesong ${list.joinToString(", ")}"
                }
                is JsonPrimitive -> when (seasons.content) {
                    "all" -> "Alle sesonger"
                    "future" -> "Kun nye episoder"
                    else -> null
                }
                else -> null
            }
            "episodes" -> (p["episodes"] as? JsonArray)?.let { eps ->
                if (eps.size == 1) {
                    val e = eps[0] as? JsonObject
                    "S${e?.get("season").text() ?: "?"} E${e?.get("episode").text() ?: "?"}"
                } else "${eps.size} episoder"
            }
            else -> null
        }
    }

    /** `payload` may be an object or the JSON text stored in SQLite. */
    private fun payload(request: ArrRequest): JsonObject? = when (val p = request.payload) {
        is JsonObject -> p
        is JsonPrimitive -> runCatching { SkjoldJson.parseToJsonElement(p.content) as? JsonObject }.getOrNull()
        else -> null
    }

    fun releaseKind(kind: String?): String? = when (kind) {
        "cinema" -> "Kino"
        "digital" -> "Digital"
        "physical" -> "Fysisk"
        else -> null
    }

    fun requestKind(kind: String): String = when (kind) {
        "movie" -> "Film"
        "show" -> "Serie"
        "episodes" -> "Episoder"
        else -> kind
    }

    fun queueKind(kind: String): String = when (kind) {
        "sonarr", "episode", "show" -> "Serie"
        "radarr", "movie" -> "Film"
        else -> kind
    }
}

object CalendarDates {
    private val iso = DateTimeFormatter.ISO_LOCAL_DATE
    private val clock = DateTimeFormatter.ofPattern("HH:mm", nb)
    private val dayMonth = DateTimeFormatter.ofPattern("d. MMMM", nb)

    fun today(): LocalDate = LocalDate.now()
    fun weekStart(date: LocalDate): LocalDate = date.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
    fun iso(date: LocalDate): String = date.format(iso)
    fun parse(date: String): LocalDate? = runCatching { LocalDate.parse(date.take(10)) }.getOrNull()

    /** "man" */
    fun shortWeekday(date: LocalDate): String = date.dayOfWeek.getDisplayName(TextStyle.SHORT, nb).trimEnd('.')

    /** "I dag" / "I morgen" / "I går" / "Mandag 1. desember" */
    fun dayTitle(date: LocalDate, today: LocalDate = today()): String = when (date) {
        today -> "I dag"
        today.plusDays(1) -> "I morgen"
        today.minusDays(1) -> "I går"
        else -> date.dayOfWeek.getDisplayName(TextStyle.FULL, nb).replaceFirstChar { it.uppercase(nb) } + " " + date.format(dayMonth)
    }

    /** "1.–7. desember" / "29. desember – 4. januar" */
    fun weekTitle(start: LocalDate): String {
        val end = start.plusDays(6)
        return if (start.month == end.month) "${start.dayOfMonth}.–${end.format(dayMonth)}"
        else "${start.format(dayMonth)} – ${end.format(dayMonth)}"
    }

    /** Local clock time "21:00" for epoch millis. */
    fun clock(millis: Long): String = Instant.ofEpochMilli(millis).atZone(ZoneId.systemDefault()).format(clock)

    /** Local date for epoch millis. */
    fun localDate(millis: Long): LocalDate = Instant.ofEpochMilli(millis).atZone(ZoneId.systemDefault()).toLocalDate()
}
