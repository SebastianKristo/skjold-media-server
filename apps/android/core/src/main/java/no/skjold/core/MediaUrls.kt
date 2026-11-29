package no.skjold.core

import no.skjold.core.session.SessionStore
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * Turns the relative `/api/...` paths returned by the server into absolute URLs with
 * `token=` appended, as required for players and image loaders (API.md → Auth).
 */
class MediaUrls(private val session: SessionStore) {

    fun resolve(path: String?, params: Map<String, String> = emptyMap()): String? {
        if (path.isNullOrBlank()) return null
        val current = session.current
        val base = current.serverUrl?.trimEnd('/') ?: return null
        val isAbsolute = path.startsWith("http://") || path.startsWith("https://")
        val full = if (isAbsolute) path else base + (if (path.startsWith("/")) path else "/$path")
        val url = full.toHttpUrlOrNull() ?: return full
        // Never leak our token to third party hosts (e.g. TMDB urls in identify results).
        val sameServer = !isAbsolute || url.host == base.toHttpUrlOrNull()?.host
        // Images and HLS are public (the HLS session id is the capability) – keeps image cache keys stable.
        // Sonarr/Radarr artwork is proxied publicly too (`/api/arr/image/:kind/:id/:type.jpg`, docs/ARR.md).
        val isPublic = url.encodedPath.contains("/api/images/") || url.encodedPath.contains("/api/hls/") ||
            url.encodedPath.contains("/api/arr/image/")
        val builder = url.newBuilder() // HttpUrl adds '?' or '&' as needed.
        params.forEach { (k, v) -> builder.setQueryParameter(k, v) }
        if (sameServer && !isPublic && current.token != null) builder.setQueryParameter("token", current.token)
        return builder.build().toString()
    }

    /** Image URL with a width hint (`?w=`). */
    fun image(path: String?, width: Int? = null): String? =
        resolve(path, if (width != null) mapOf("w" to width.toString()) else emptyMap())

    fun itemImage(itemId: String, kind: String, width: Int? = null): String? =
        image("/api/images/items/$itemId/$kind", width)

    fun personImage(personId: String, width: Int? = null): String? =
        image("/api/images/people/$personId", width)

    fun subtitleVtt(subtitleId: String, offsetMs: Int? = null): String? =
        resolve("/api/subtitles/$subtitleId.vtt", if (offsetMs != null) mapOf("offsetMs" to offsetMs.toString()) else emptyMap())

    fun subtitleSrt(subtitleId: String): String? = resolve("/api/subtitles/$subtitleId.srt")
}
