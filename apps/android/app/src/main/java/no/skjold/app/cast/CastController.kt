package no.skjold.app.cast

import android.content.Context
import android.net.Uri
import android.os.Bundle
import androidx.annotation.OptIn
import androidx.media3.cast.CastPlayer
import androidx.media3.cast.SessionAvailabilityListener
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import com.google.android.gms.cast.framework.CastContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import no.skjold.core.Skjold
import no.skjold.core.api.SkjoldJson
import no.skjold.core.api.userMessage
import no.skjold.core.model.AudioTrack
import no.skjold.core.model.DeviceProfile
import no.skjold.core.model.ItemDetail
import no.skjold.core.model.ItemSummary
import no.skjold.core.model.ItemType
import no.skjold.core.model.PlaybackInfo
import no.skjold.core.model.ProgressReport
import no.skjold.core.model.SubtitleTrack
import no.skjold.core.util.languageName

/** One movie / episode on the TV (our side of a Cast queue item). */
data class CastEntry(
    val itemId: String,
    val sessionId: String,
    val title: String,
    val showTitle: String?,
    val seasonNumber: Int?,
    val episodeNumber: Int?,
    val durationSec: Double,
    val imagePath: String?,
    val subtitleTracks: List<SubtitleTrack>,
    /** Sidecar WebVTT tracks in Cast track order (track id = index + 1). */
    val castSubtitleIds: List<String>,
    val audioTracks: List<AudioTrack>,
    val audioIndex: Int?,
    /** "" = off, otherwise a subtitle track id. */
    val subtitleChoice: String,
) {
    /** «S2 · E3» */
    val code: String?
        get() = when {
            seasonNumber != null && episodeNumber != null -> "S$seasonNumber · E$episodeNumber"
            episodeNumber != null -> "E$episodeNumber"
            else -> null
        }
}

data class CastResumeOffer(val itemId: String, val title: String, val positionSec: Double)

data class CastUiState(
    val available: Boolean = false,
    val connected: Boolean = false,
    val deviceName: String? = null,
    val current: CastEntry? = null,
    val queue: List<CastEntry> = emptyList(),
    val isPlaying: Boolean = false,
    val isBuffering: Boolean = false,
    val positionSec: Double = 0.0,
    val durationSec: Double = 0.0,
    val activeSubtitleId: String? = null,
    val volume: Float = 0.5f,
    val buildingQueue: Boolean = false,
    val resumeOffer: CastResumeOffer? = null,
    val error: String? = null,
    val expanded: Boolean = false,
) {
    val upNext: List<CastEntry>
        get() {
            val c = current ?: return emptyList()
            val i = queue.indexOfFirst { it.itemId == c.itemId }
            return if (i < 0) emptyList() else queue.drop(i + 1)
        }
    val showsMiniPlayer: Boolean get() = (connected && current != null) || resumeOffer != null
}

/** What a phone player hands over when a Cast session starts while it plays. */
data class CastHandoff(val itemId: String, val positionSec: Double, val subtitleChoice: String, val audioIndex: Int?)

/**
 * Chromecast sender: a Media3 [CastPlayer] (Default Media Receiver) takes over from ExoPlayer. Every queue item is an
 * HLS MediaItem (`application/x-mpegURL`, absolute `castUrl`) with MediaMetadata (title, series, season, episode,
 * artwork) and WebVTT [MediaItem.SubtitleConfiguration]s; a series is queued (rest of the season + next season) so
 * the TV continues by itself. The phone reports progress for the receiver every 10 s. Main thread only.
 */
@OptIn(UnstableApi::class)
class CastController private constructor(private val castContext: CastContext) {
    private val graph = Skjold.graph
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val player = CastPlayer(castContext, SkjoldMediaItemConverter(), 10_000, 10_000)

    private val _state = MutableStateFlow(CastUiState(available = true))
    val state: StateFlow<CastUiState> = _state.asStateFlow()

    /** Set by the phone player while it plays: called when a Cast session starts (hand-over at the same position). */
    var localHandoff: (() -> CastHandoff?)? = null

    private val entries = mutableMapOf<String, CastEntry>()
    private var loadJob: Job? = null
    private var lastReport = 0L
    private var lastPositionSec = 0.0
    private var sawEnded = false

    private val listener = object : Player.Listener {
        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
            val entry = mediaItem?.mediaId?.let { entries[it] } ?: return
            setCurrent(entry)
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            _state.update { it.copy(isPlaying = isPlaying) }
            if (!isPlaying) _state.value.current?.let { report(it, lastPositionSec, paused = true, event = "progress") }
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            _state.update { it.copy(isBuffering = playbackState == Player.STATE_BUFFERING) }
            if (playbackState == Player.STATE_ENDED) {
                // Watched to the end – the server marks it played.
                sawEnded = true
                _state.value.current?.let { report(it, it.durationSec, paused = true, event = "stop") }
            }
        }
    }

    init {
        player.addListener(listener)
        player.setSessionAvailabilityListener(object : SessionAvailabilityListener {
            override fun onCastSessionAvailable() = onConnected()
            override fun onCastSessionUnavailable() = onDisconnected()
        })
        if (player.isCastSessionAvailable) onConnected()
        scope.launch {
            while (isActive) {
                delay(1_000)
                tick()
            }
        }
    }

    // ------------------------------------------------------------------ public actions

    val isConnected: Boolean get() = _state.value.connected

    /**
     * Plays an item on the TV; an episode also queues the rest of the season and the next season.
     * @param startPosition seconds, null = resume from the saved position.
     * @param subtitleChoice null = from the preferences, "" = off, otherwise a subtitle track id.
     */
    fun cast(itemId: String, startPosition: Double?, subtitleChoice: String? = null, audioIndex: Int? = null) {
        loadJob?.cancel()
        _state.update { it.copy(resumeOffer = null, error = null) }
        loadJob = scope.launch {
            try {
                load(itemId, startPosition, subtitleChoice, audioIndex)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                _state.update { it.copy(error = e.userMessage(), isBuffering = false) }
            }
        }
    }

    fun togglePlayPause() {
        player.playWhenReady = !player.playWhenReady
    }

    fun seekTo(seconds: Double) {
        player.seekTo((seconds.coerceAtLeast(0.0) * 1000).toLong())
        lastPositionSec = seconds
        _state.update { it.copy(positionSec = seconds) }
    }

    fun seekBy(seconds: Double) = seekTo(player.currentPosition / 1000.0 + seconds)

    fun next() {
        if (player.hasNextMediaItem()) player.seekToNextMediaItem()
    }

    fun jumpTo(entry: CastEntry) {
        for (i in 0 until player.mediaItemCount) {
            if (player.getMediaItemAt(i).mediaId == entry.itemId) {
                player.seekTo(i, 0)
                return
            }
        }
        cast(entry.itemId, 0.0, _state.value.current?.subtitleChoice)
    }

    /** Text subtitle → switch the receiver's active track; image subtitle → new stream with burn-in; null = off. */
    fun selectSubtitle(track: SubtitleTrack?) {
        val current = _state.value.current ?: return
        val burned = current.subtitleTracks.any { !it.textBased && it.id == current.subtitleChoice }
        val client = castContext.sessionManager.currentCastSession?.remoteMediaClient
        if (track == null) {
            if (burned) return cast(current.itemId, player.currentPosition / 1000.0, "", current.audioIndex)
            client?.setActiveMediaTracks(LongArray(0))
            updateEntry(current.itemId) { it.copy(subtitleChoice = "") }
            _state.update { it.copy(activeSubtitleId = null) }
            return
        }
        val index = current.castSubtitleIds.indexOf(track.id)
        if (track.textBased && index >= 0 && !burned && client != null) {
            client.setActiveMediaTracks(longArrayOf((index + 1).toLong()))
            updateEntry(current.itemId) { it.copy(subtitleChoice = track.id) }
            _state.update { it.copy(activeSubtitleId = track.id) }
        } else {
            cast(current.itemId, player.currentPosition / 1000.0, track.id, current.audioIndex)
        }
    }

    fun selectAudio(index: Int) {
        val current = _state.value.current ?: return
        if (index == current.audioIndex) return
        cast(current.itemId, player.currentPosition / 1000.0, current.subtitleChoice, index)
    }

    fun setVolume(volume: Float) {
        _state.update { it.copy(volume = volume) }
        runCatching { castContext.sessionManager.currentCastSession?.volume = volume.toDouble() }
    }

    fun stopCasting() {
        _state.update { it.copy(expanded = false) }
        castContext.sessionManager.endCurrentSession(true)
    }

    fun setExpanded(expanded: Boolean) = _state.update { it.copy(expanded = expanded) }

    fun dismissResumeOffer() = _state.update { it.copy(resumeOffer = null) }

    /** «Fortsett på telefonen»: returns what to play locally and clears the offer. */
    fun takeResumeOffer(): CastResumeOffer? = _state.value.resumeOffer.also { dismissResumeOffer() }

    // ------------------------------------------------------------------ loading

    private suspend fun load(itemId: String, startPosition: Double?, subtitleChoice: String?, audioIndex: Int?) {
        if (!player.isCastSessionAvailable) {
            _state.update { it.copy(error = "Ingen Chromecast er tilkoblet.") }
            return
        }
        _state.update { it.copy(isBuffering = true) }
        val detail = graph.api.item(itemId)
        val start = startPosition ?: detail.userData.position.takeIf { !detail.userData.played && it > 5 } ?: 0.0
        val source = detail.mediaSources.firstOrNull()
        val pb = requestPlayback(itemId, start, audioIndex, subtitleChoice, queued = false)
        val choice = when {
            subtitleChoice != null -> subtitleChoice
            pb.subtitleBurnedIn -> pb.selectedSubtitleId.orEmpty()
            else -> pb.selectedSubtitleId?.takeIf { id -> pb.subtitleTracks.any { it.id == id && it.textBased } }.orEmpty()
        }
        val (item, entry) = buildItem(detail, pb, choice, audioIndex ?: pb.selectedAudioIndex ?: source?.audioTracks?.firstOrNull { it.default }?.index)

        releaseSessions(_state.value.queue)
        entries.clear()
        entries[entry.itemId] = entry
        sawEnded = false
        player.setMediaItems(listOf(item), 0, (start * 1000).toLong())
        player.prepare()
        player.playWhenReady = true
        lastPositionSec = start
        _state.update {
            it.copy(queue = listOf(entry), current = entry, positionSec = start, durationSec = entry.durationSec,
                activeSubtitleId = entry.subtitleChoice.takeIf { id -> id in entry.castSubtitleIds })
        }
        report(entry, 0.0, paused = false, event = "start")

        if (detail.type == ItemType.EPISODE) appendFollowing(detail, entry)
    }

    /** Rest of the season, then the next season – each with its own server session (castQueued). */
    private suspend fun appendFollowing(episode: ItemDetail, first: CastEntry) {
        val following = mutableListOf<ItemSummary>()
        val seasonId = episode.seasonId ?: return
        val episodes = runCatching { graph.api.children(seasonId) }.getOrDefault(emptyList())
        val index = episodes.indexOfFirst { it.id == episode.id }
        following += if (index >= 0) episodes.drop(index + 1) else episodes.filter { (it.episodeNumber ?: 0) > (episode.episodeNumber ?: 0) }
        episode.showId?.let { showId ->
            val seasons = runCatching { graph.api.children(showId) }.getOrDefault(emptyList()).sortedBy { it.seasonNumber ?: 0 }
            val si = seasons.indexOfFirst { it.id == seasonId }
            if (si >= 0 && si + 1 < seasons.size) following += runCatching { graph.api.children(seasons[si + 1].id) }.getOrDefault(emptyList())
        }
        val list = following.filter { it.type == ItemType.EPISODE }.take(MAX_QUEUED)
        if (list.isEmpty()) return
        _state.update { it.copy(buildingQueue = true) }
        try {
            // CastPlayer can only append once the receiver reported the first item.
            var waited = 0
            while (player.currentTimeline.isEmpty && waited < 15_000) {
                delay(250)
                waited += 250
            }
            val chosen = first.subtitleTracks.firstOrNull { it.id == first.subtitleChoice }
            for (next in list) {
                if (!player.isCastSessionAvailable) return
                val detail = runCatching { graph.api.item(next.id) }.getOrNull() ?: continue
                val tracks = detail.mediaSources.firstOrNull()?.subtitleTracks.orEmpty()
                // Same subtitle language as the chosen track (or off) for the episodes that follow.
                val pick: String? = when {
                    first.subtitleChoice.isEmpty() -> ""
                    chosen != null -> (tracks.firstOrNull { it.textBased && it.forced == chosen.forced && it.language == chosen.language }
                        ?: tracks.firstOrNull { it.textBased && it.language == chosen.language })?.id.orEmpty()
                    else -> null
                }
                val pb = runCatching { requestPlayback(next.id, 0.0, null, pick, queued = true) }.getOrNull() ?: continue
                val choice = pick ?: pb.selectedSubtitleId?.takeIf { id -> pb.subtitleTracks.any { it.id == id && it.textBased } }.orEmpty()
                val (item, entry) = buildItem(detail, pb, choice, pb.selectedAudioIndex)
                entries[entry.itemId] = entry
                player.addMediaItems(listOf(item))
                _state.update { it.copy(queue = it.queue + entry) }
            }
        } finally {
            _state.update { it.copy(buildingQueue = false) }
        }
    }

    private suspend fun requestPlayback(itemId: String, start: Double, audioIndex: Int?, subtitleChoice: String?, queued: Boolean): PlaybackInfo {
        val remote = graph.session.current.isRemote
        val body = buildJsonObject {
            val prefs = graph.session.current.user?.preferences
            // The TV is on Wi-Fi at home; through the public address use the remote/cellular quality.
            put("quality", (if (remote) prefs?.qualityCellular else prefs?.qualityWifi) ?: if (remote) "720p-3" else "original")
            put("startPosition", start)
            if (audioIndex != null) put("audioIndex", audioIndex)
            // null choice = server picks from the preferences; "" = off; otherwise that track (image → burned in)
            if (subtitleChoice != null) put("subtitleId", if (subtitleChoice.isNotEmpty()) JsonPrimitive(subtitleChoice) else JsonNull)
            put("device", SkjoldJson.encodeToJsonElement(DeviceProfile.serializer(), CHROMECAST))
            put("castTarget", "chromecast")
            put("subtitleDelivery", "sidecar")
            if (!remote) put("sameNetwork", true)
            if (queued) put("castQueued", true)
        }
        return graph.api.playback(itemId, body)
    }

    private fun buildItem(detail: ItemDetail, pb: PlaybackInfo, choice: String, audioIndex: Int?): Pair<MediaItem, CastEntry> {
        val base = (pb.castBaseUrl ?: graph.session.current.serverUrl ?: "").trimEnd('/')
        fun absolute(path: String?, width: Int? = null): String? {
            if (path.isNullOrBlank()) return null
            val full = if (path.startsWith("http://") || path.startsWith("https://")) path else base + (if (path.startsWith("/")) path else "/$path")
            return if (width == null) full else full + (if ('?' in full) "&" else "?") + "w=$width"
        }
        val url = absolute(pb.castUrl ?: pb.url) ?: error("Ingen strøm-URL")
        val episode = detail.type == ItemType.EPISODE
        val wide = if (episode) detail.thumbUrl ?: detail.backdropUrl else detail.backdropUrl
        val extras = Bundle().apply {
            putString(SkjoldMediaItemConverter.EXTRA_SESSION, pb.sessionId)
            putLong(SkjoldMediaItemConverter.EXTRA_DURATION_MS, (pb.duration * 1000).toLong())
            putString(SkjoldMediaItemConverter.EXTRA_SEGMENT_FORMAT, pb.hlsSegmentFormat ?: "ts")
            absolute(detail.posterUrl, 600)?.let { putString(SkjoldMediaItemConverter.EXTRA_POSTER, it) }
            absolute(wide, 1280)?.let { putString(SkjoldMediaItemConverter.EXTRA_WIDE, it) }
            if (episode) {
                detail.showTitle?.let { putString(SkjoldMediaItemConverter.EXTRA_SERIES, it) }
                detail.seasonNumber?.let { putInt(SkjoldMediaItemConverter.EXTRA_SEASON, it) }
                detail.episodeNumber?.let { putInt(SkjoldMediaItemConverter.EXTRA_EPISODE, it) }
            }
        }
        val code = if (episode) listOfNotNull(detail.seasonNumber?.let { "S$it" }, detail.episodeNumber?.let { "E$it" }).joinToString(" · ") else null
        val metadata = androidx.media3.common.MediaMetadata.Builder()
            .setTitle(detail.title)
            .setSubtitle(if (episode) listOfNotNull(detail.showTitle, code?.ifBlank { null }).joinToString(" – ") else detail.year?.toString())
            .setArtist(if (episode) detail.showTitle else null)
            .setArtworkUri(absolute(wide ?: detail.posterUrl, 1280)?.let(Uri::parse))
            .setMediaType(if (episode) androidx.media3.common.MediaMetadata.MEDIA_TYPE_TV_SHOW else androidx.media3.common.MediaMetadata.MEDIA_TYPE_MOVIE)
            .setExtras(extras)
            .build()
        val subtitleConfigs = pb.castSubtitles.map { s ->
            val name = buildString {
                append(languageName(s.language))
                s.title?.takeIf { it.isNotBlank() && !it.equals(languageName(s.language), ignoreCase = true) }?.let { append(" – ").append(it) }
                if (s.forced) append(" (tvungen)")
            }
            MediaItem.SubtitleConfiguration.Builder(Uri.parse(absolute(s.url) ?: s.url))
                .setId(s.id)
                .setMimeType(MimeTypes.TEXT_VTT)
                .setLanguage(bcp47(s.language))
                .setLabel(name)
                .setSelectionFlags(if (s.id == choice && !pb.subtitleBurnedIn) C.SELECTION_FLAG_DEFAULT else 0)
                .build()
        }
        val item = MediaItem.Builder()
            .setUri(url)
            .setMediaId(detail.id)
            .setMimeType(MimeTypes.APPLICATION_M3U8)
            .setMediaMetadata(metadata)
            .setSubtitleConfigurations(subtitleConfigs)
            .build()
        val entry = CastEntry(
            itemId = detail.id,
            sessionId = pb.sessionId,
            title = detail.title,
            showTitle = if (episode) detail.showTitle else null,
            seasonNumber = if (episode) detail.seasonNumber else null,
            episodeNumber = if (episode) detail.episodeNumber else null,
            durationSec = pb.duration,
            imagePath = wide ?: detail.posterUrl,
            subtitleTracks = pb.subtitleTracks,
            castSubtitleIds = pb.castSubtitles.map { it.id },
            audioTracks = pb.audioTracks,
            audioIndex = pb.selectedAudioIndex ?: audioIndex,
            subtitleChoice = if (pb.subtitleBurnedIn) pb.selectedSubtitleId ?: choice else choice,
        )
        return item to entry
    }

    // ------------------------------------------------------------------ session

    private fun onConnected() {
        val session = castContext.sessionManager.currentCastSession
        _state.update {
            it.copy(connected = true, deviceName = session?.castDevice?.friendlyName, resumeOffer = null,
                volume = (session?.volume ?: 0.5).toFloat())
        }
        // Playing on the phone → continue on the TV at the same position.
        localHandoff?.invoke()?.let { cast(it.itemId, it.positionSec, it.subtitleChoice, it.audioIndex) }
    }

    private fun onDisconnected() {
        val s = _state.value
        s.current?.let { current ->
            report(current, lastPositionSec, paused = true, event = "stop")
            val unfinished = current.durationSec <= 0 || lastPositionSec < current.durationSec * 0.9
            _state.update { it.copy(resumeOffer = if (unfinished) CastResumeOffer(current.itemId, current.showTitle ?: current.title, lastPositionSec) else null) }
        }
        loadJob?.cancel()
        releaseSessions(s.queue)
        entries.clear()
        _state.update {
            it.copy(connected = false, deviceName = null, current = null, queue = emptyList(), isPlaying = false,
                isBuffering = false, expanded = false, buildingQueue = false)
        }
    }

    private fun setCurrent(entry: CastEntry) {
        val previous = _state.value.current
        if (previous != null && previous.itemId != entry.itemId) {
            // The TV moved on: done if it got near the end (or the receiver ended the item).
            val done = sawEnded || (previous.durationSec > 0 && lastPositionSec >= previous.durationSec * 0.85)
            report(previous, if (done) previous.durationSec else lastPositionSec, paused = true, event = "stop")
            report(entry, 0.0, paused = false, event = "start")
        }
        sawEnded = false
        _state.update {
            it.copy(current = entry, durationSec = entry.durationSec, positionSec = 0.0,
                activeSubtitleId = entry.subtitleChoice.takeIf { id -> id in entry.castSubtitleIds })
        }
    }

    private fun updateEntry(itemId: String, change: (CastEntry) -> CastEntry) {
        entries[itemId]?.let { entries[itemId] = change(it) }
        _state.update { s ->
            s.copy(
                queue = s.queue.map { if (it.itemId == itemId) change(it) else it },
                current = s.current?.let { if (it.itemId == itemId) change(it) else it },
            )
        }
    }

    // ------------------------------------------------------------------ progress (every 10 s)

    private fun tick() {
        val current = _state.value.current ?: return
        if (!player.isCastSessionAvailable) return
        val pos = player.currentPosition / 1000.0
        if (pos >= 0) lastPositionSec = pos
        val dur = player.duration.takeIf { it != C.TIME_UNSET && it > 0 }?.div(1000.0) ?: current.durationSec
        _state.update { it.copy(positionSec = lastPositionSec, durationSec = dur, isPlaying = player.isPlaying) }
        if (player.isPlaying && System.currentTimeMillis() - lastReport >= PROGRESS_INTERVAL_MS) {
            report(current, lastPositionSec, paused = false, event = "progress")
        }
    }

    private fun report(entry: CastEntry, positionSec: Double, paused: Boolean, event: String) {
        if (event != "start") lastReport = System.currentTimeMillis()
        if (positionSec <= 0 && event != "start") return
        val report = ProgressReport(itemId = entry.itemId, sessionId = entry.sessionId.ifBlank { null }, position = positionSec, paused = paused, event = event)
        graph.appScope.launch { graph.progress.report(report) }
    }

    private fun releaseSessions(list: List<CastEntry>) {
        for (e in list) if (e.sessionId.isNotBlank()) graph.appScope.launch { runCatching { graph.api.stopHls(e.sessionId) } }
    }

    companion object {
        private const val PROGRESS_INTERVAL_MS = 10_000L
        private const val MAX_QUEUED = 24

        /** Chromecast / Google TV: H.264 ≤ 4.1 / 1080p, AAC + AC-3/E-AC-3 passthrough (the server's `cast` profile). */
        val CHROMECAST = DeviceProfile(
            name = "cast",
            containers = emptyList(),
            videoCodecs = listOf("h264"),
            audioCodecs = listOf("aac", "mp3", "ac3", "eac3"),
            maxHeight = 1080,
            supportsHdr = false,
        )

        @Volatile
        private var instance: CastController? = null

        /** The shared controller, or null without Google Play Services / Cast (call on the main thread). */
        fun get(context: Context): CastController? {
            instance?.let { return it }
            @Suppress("DEPRECATION")
            val castContext = runCatching { CastContext.getSharedInstance(context.applicationContext) }.getOrNull() ?: return null
            return CastController(castContext).also { instance = it }
        }

        /** Already created (app started it); null on devices without Cast. */
        val current: CastController? get() = instance

        fun bcp47(code: String?): String? = when (code?.lowercase()) {
            null, "", "und" -> null
            "nor", "nob", "nno" -> "no"
            "eng" -> "en"
            "swe" -> "sv"
            "dan" -> "da"
            "fin" -> "fi"
            "ger", "deu" -> "de"
            "fre", "fra" -> "fr"
            "spa" -> "es"
            "ita" -> "it"
            "dut", "nld" -> "nl"
            "por" -> "pt"
            "pol" -> "pl"
            "rus" -> "ru"
            "jpn" -> "ja"
            "kor" -> "ko"
            "chi", "zho" -> "zh"
            else -> code
        }
    }
}
