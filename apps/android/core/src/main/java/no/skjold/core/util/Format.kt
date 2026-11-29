package no.skjold.core.util

import no.skjold.core.model.BaseItem
import no.skjold.core.model.Credit
import no.skjold.core.model.ItemDetail
import no.skjold.core.model.ItemType
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt
import kotlin.math.roundToLong

private val nb: Locale = Locale.forLanguageTag("nb-NO")

/** "1 t 52 min" / "45 min" */
fun formatRuntime(seconds: Double?): String? {
    if (seconds == null || seconds <= 0) return null
    val totalMin = (seconds / 60).roundToInt().coerceAtLeast(1)
    val h = totalMin / 60
    val m = totalMin % 60
    return when {
        h == 0 -> "$m min"
        m == 0 -> "$h t"
        else -> "$h t $m min"
    }
}

/** "1:02:03" / "12:03" */
fun formatClock(seconds: Double): String {
    val total = seconds.coerceAtLeast(0.0).roundToLong()
    val h = total / 3600
    val m = (total % 3600) / 60
    val s = total % 60
    return if (h > 0) String.format(nb, "%d:%02d:%02d", h, m, s) else String.format(nb, "%d:%02d", m, s)
}

/** Parses "mm:ss", "h:mm:ss" or plain seconds ("83.5"). */
fun parseClock(text: String): Double? {
    val t = text.trim().replace(',', '.')
    if (t.isEmpty()) return null
    val parts = t.split(":")
    return runCatching {
        parts.fold(0.0) { acc, part -> acc * 60 + part.toDouble() }
    }.getOrNull()
}

fun formatBytes(bytes: Long?): String {
    if (bytes == null || bytes <= 0) return "0 MB"
    val mb = bytes / 1_000_000.0
    return if (mb >= 1000) String.format(nb, "%.1f GB", mb / 1000) else String.format(nb, "%.0f MB", mb)
}

fun formatRating(rating: Double?): String? =
    rating?.takeIf { it > 0 }?.let { String.format(nb, "%.1f", it) }

/** "★ 7,3" – rating mark used on every client (movies, shows, seasons and episodes). */
fun formatStars(rating: Double?): String? = formatRating(rating)?.let { "★ $it" }

private val longDate: DateTimeFormatter = DateTimeFormatter.ofPattern("d. MMMM yyyy", nb)

/** "2026-11-20" / ISO timestamp → "20. november 2026" */
fun formatDate(iso: String?): String? {
    val day = iso?.take(10)?.takeIf { it.length == 10 } ?: return null
    return runCatching { LocalDate.parse(day).format(longDate) }.getOrNull()
}

/** Episode lists / «Neste episode»: "52 min · ★ 7,3" */
fun BaseItem.episodeFacts(): String? =
    listOfNotNull(formatRuntime(runtime), formatStars(rating)).joinToString(" · ").ifBlank { null }

/** "Sesong 1 · Episode 3" */
fun BaseItem.seasonEpisodeText(): String? =
    listOfNotNull(seasonNumber?.let { "Sesong $it" }, episodeNumber?.let { "Episode $it" }).joinToString(" · ").ifBlank { null }

/** Role under a portrait: «Tuco (gjest)» for an episode's guest stars, «Skapt av» for creators. */
fun Credit.displayRole(): String {
    val base = when (role.lowercase()) {
        "director" -> "Regi"
        "writer", "screenplay" -> "Manus"
        "creator", "skaper" -> "Skapt av"
        "producer" -> "Produsent"
        else -> role
    }
    if (!guest) return base
    return if (base.isBlank()) "Gjesterolle" else "$base (gjest)"
}

/** «Regi» / «Manus» / «Skapt av» → names (both engines send Norwegian crew roles; English kept for older servers). */
fun ItemDetail.crewLines(): List<Pair<String, String>> {
    fun names(vararg roles: String) = crew.filter { it.role.lowercase() in roles }.map { it.name }.distinct().take(3)
    return listOf(
        "Regi" to names("regi", "director", "regissør"),
        "Manus" to names("manus", "writer", "screenplay", "roman", "novel", "historie", "story"),
        "Skapt av" to names("skaper", "creator"),
    ).filter { it.second.isNotEmpty() }.map { it.first to it.second.joinToString(", ") }
}

/** "S1 E3" */
fun BaseItem.episodeCode(): String? {
    val s = seasonNumber ?: return null
    val e = episodeNumber ?: return "S$s"
    return "S$s E$e"
}

/** Secondary line used under cards; movies, shows and episodes end with a subtle "★ 7,3". */
fun BaseItem.subtitleLine(): String? = when (type) {
    ItemType.EPISODE -> listOfNotNull(showTitle, episodeCode(), formatStars(rating)).joinToString(" · ").ifBlank { null }
    ItemType.SHOW -> listOfNotNull(childCount?.let { if (it == 1) "1 sesong" else "$it sesonger" } ?: year?.toString(), formatStars(rating))
        .joinToString(" · ").ifBlank { null }
    ItemType.SEASON -> childCount?.let { "$it episoder" }
    else -> listOfNotNull(year?.toString(), formatStars(rating)).joinToString(" · ").ifBlank { null }
}

/** Display name for ISO 639-2/B ("nor", "eng") or 639-1 codes, in Norwegian. */
fun languageName(code: String?): String {
    if (code.isNullOrBlank() || code == "und") return "Ukjent"
    val special = mapOf(
        "nor" to "Norsk", "nob" to "Norsk bokmål", "nno" to "Norsk nynorsk", "nb" to "Norsk bokmål",
        "eng" to "Engelsk", "swe" to "Svensk", "dan" to "Dansk", "fin" to "Finsk", "ger" to "Tysk",
        "deu" to "Tysk", "fre" to "Fransk", "fra" to "Fransk", "spa" to "Spansk", "ita" to "Italiensk",
        "jpn" to "Japansk", "kor" to "Koreansk", "chi" to "Kinesisk", "zho" to "Kinesisk", "dut" to "Nederlandsk",
        "nld" to "Nederlandsk", "pol" to "Polsk", "por" to "Portugisisk", "rus" to "Russisk", "ice" to "Islandsk",
        "isl" to "Islandsk", "ara" to "Arabisk", "tur" to "Tyrkisk", "hin" to "Hindi",
    )
    special[code.lowercase()]?.let { return it }
    val name = runCatching { Locale(code).getDisplayLanguage(nb) }.getOrNull()
    return if (name.isNullOrBlank() || name.equals(code, ignoreCase = true)) code.uppercase()
    else name.replaceFirstChar { it.titlecase(nb) }
}

fun channelLabel(channels: Int): String = when (channels) {
    1 -> "Mono"
    2 -> "Stereo"
    6 -> "5.1"
    8 -> "7.1"
    else -> "$channels kanaler"
}
