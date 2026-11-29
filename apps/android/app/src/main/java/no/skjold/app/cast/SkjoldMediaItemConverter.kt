package no.skjold.app.cast

import android.net.Uri
import android.os.Bundle
import androidx.annotation.OptIn
import androidx.media3.cast.MediaItemConverter
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import com.google.android.gms.cast.HlsSegmentFormat
import com.google.android.gms.cast.HlsVideoSegmentFormat
import com.google.android.gms.cast.MediaInfo
import com.google.android.gms.cast.MediaMetadata
import com.google.android.gms.cast.MediaQueueItem
import com.google.android.gms.cast.MediaTrack
import com.google.android.gms.common.images.WebImage
import org.json.JSONObject
import androidx.media3.common.MediaMetadata as Media3Metadata

/**
 * Media3 [MediaItem] ↔ Cast [MediaQueueItem] for Skjold: HLS (`application/x-mpegURL`) with the segment format the
 * server reports, TV show / movie metadata (series, season, episode, poster + still), and the item's
 * [MediaItem.SubtitleConfiguration]s as WebVTT [MediaTrack]s (id = index + 1; DEFAULT flag → active track).
 * The Default Media Receiver plays it all – no custom receiver.
 */
@OptIn(UnstableApi::class)
class SkjoldMediaItemConverter : MediaItemConverter {

    override fun toMediaQueueItem(mediaItem: MediaItem): MediaQueueItem {
        val local = requireNotNull(mediaItem.localConfiguration) { "MediaItem uten URI" }
        val md = mediaItem.mediaMetadata
        val extras = md.extras
        val episode = md.mediaType == Media3Metadata.MEDIA_TYPE_TV_SHOW
        val castMd = MediaMetadata(if (episode) MediaMetadata.MEDIA_TYPE_TV_SHOW else MediaMetadata.MEDIA_TYPE_MOVIE)
        md.title?.let { castMd.putString(MediaMetadata.KEY_TITLE, it.toString()) }
        md.subtitle?.let { castMd.putString(MediaMetadata.KEY_SUBTITLE, it.toString()) }
        if (episode && extras != null) {
            extras.getString(EXTRA_SERIES)?.let { castMd.putString(MediaMetadata.KEY_SERIES_TITLE, it) }
            if (extras.containsKey(EXTRA_SEASON)) castMd.putInt(MediaMetadata.KEY_SEASON_NUMBER, extras.getInt(EXTRA_SEASON))
            if (extras.containsKey(EXTRA_EPISODE)) castMd.putInt(MediaMetadata.KEY_EPISODE_NUMBER, extras.getInt(EXTRA_EPISODE))
        }
        extras?.getString(EXTRA_POSTER)?.let { castMd.addImage(WebImage(Uri.parse(it), 600, 900)) }
        (extras?.getString(EXTRA_WIDE) ?: md.artworkUri?.toString())?.let { castMd.addImage(WebImage(Uri.parse(it), 1280, 720)) }

        val subtitles = local.subtitleConfigurations
        val tracks = subtitles.mapIndexed { index, s ->
            val builder = MediaTrack.Builder((index + 1).toLong(), MediaTrack.TYPE_TEXT)
                .setSubtype(MediaTrack.SUBTYPE_SUBTITLES)
                .setContentId(s.uri.toString())
                .setContentType(MimeTypes.TEXT_VTT)
            s.label?.let { builder.setName(it) }
            s.language?.let { builder.setLanguage(it) }
            builder.build()
        }
        val active = subtitles.withIndex()
            .filter { (it.value.selectionFlags and C.SELECTION_FLAG_DEFAULT) != 0 }
            .map { (it.index + 1).toLong() }
            .toLongArray()

        val url = local.uri.toString()
        val fmp4 = extras?.getString(EXTRA_SEGMENT_FORMAT) == "fmp4"
        val infoBuilder = MediaInfo.Builder(url) // contentId = the HLS URL (unique per server session)
            .setStreamType(MediaInfo.STREAM_TYPE_BUFFERED)
            .setContentType(local.mimeType ?: MimeTypes.APPLICATION_M3U8)
            .setContentUrl(url)
            .setMetadata(castMd)
            .setMediaTracks(tracks)
            .setHlsSegmentFormat(if (fmp4) HlsSegmentFormat.FMP4 else HlsSegmentFormat.TS)
            .setHlsVideoSegmentFormat(if (fmp4) HlsVideoSegmentFormat.FMP4 else HlsVideoSegmentFormat.MPEG2_TS)
            .setCustomData(customData(mediaItem))
        val durationMs = extras?.getLong(EXTRA_DURATION_MS) ?: 0L
        if (durationMs > 0) infoBuilder.setStreamDuration(durationMs)

        val queueItem = MediaQueueItem.Builder(infoBuilder.build())
            .setAutoplay(true)
            .setPreloadTime(20.0)
        if (active.isNotEmpty()) queueItem.setActiveTrackIds(active)
        return queueItem.build()
    }

    override fun toMediaItem(mediaQueueItem: MediaQueueItem): MediaItem {
        val info = requireNotNull(mediaQueueItem.media)
        val json = info.customData?.optJSONObject(KEY_ITEM) ?: JSONObject()
        val uri = json.optString("uri").ifBlank { info.contentUrl ?: info.contentId }
        val extras = Bundle()
        json.optJSONObject("extras")?.let { e ->
            for (key in listOf(EXTRA_SERIES, EXTRA_POSTER, EXTRA_WIDE, EXTRA_SEGMENT_FORMAT, EXTRA_SESSION)) {
                if (e.has(key)) extras.putString(key, e.optString(key))
            }
            for (key in listOf(EXTRA_SEASON, EXTRA_EPISODE)) if (e.has(key)) extras.putInt(key, e.optInt(key))
            if (e.has(EXTRA_DURATION_MS)) extras.putLong(EXTRA_DURATION_MS, e.optLong(EXTRA_DURATION_MS))
        }
        val castMd = info.metadata
        val metadata = Media3Metadata.Builder()
            .setTitle(castMd?.getString(MediaMetadata.KEY_TITLE) ?: json.optString("title"))
            .setSubtitle(castMd?.getString(MediaMetadata.KEY_SUBTITLE))
            .setMediaType(if (json.optBoolean("episode")) Media3Metadata.MEDIA_TYPE_TV_SHOW else Media3Metadata.MEDIA_TYPE_MOVIE)
            .setExtras(extras)
            .build()
        return MediaItem.Builder()
            .setUri(uri)
            .setMediaId(json.optString("mediaId").ifBlank { uri })
            .setMimeType(json.optString("mimeType").ifBlank { MimeTypes.APPLICATION_M3U8 })
            .setMediaMetadata(metadata)
            .build()
    }

    private fun customData(item: MediaItem): JSONObject {
        val md = item.mediaMetadata
        val extras = md.extras
        val e = JSONObject()
        if (extras != null) {
            for (key in listOf(EXTRA_SERIES, EXTRA_POSTER, EXTRA_WIDE, EXTRA_SEGMENT_FORMAT, EXTRA_SESSION)) {
                extras.getString(key)?.let { e.put(key, it) }
            }
            for (key in listOf(EXTRA_SEASON, EXTRA_EPISODE)) if (extras.containsKey(key)) e.put(key, extras.getInt(key))
            if (extras.containsKey(EXTRA_DURATION_MS)) e.put(EXTRA_DURATION_MS, extras.getLong(EXTRA_DURATION_MS))
        }
        val json = JSONObject()
            .put("mediaId", item.mediaId)
            .put("uri", item.localConfiguration?.uri?.toString() ?: "")
            .put("mimeType", item.localConfiguration?.mimeType ?: MimeTypes.APPLICATION_M3U8)
            .put("title", md.title?.toString() ?: "")
            .put("episode", md.mediaType == Media3Metadata.MEDIA_TYPE_TV_SHOW)
            .put("extras", e)
        // skjoldItemId / sessionId at the top level too – same keys as the iOS sender.
        return JSONObject().put(KEY_ITEM, json).put("skjoldItemId", item.mediaId).put("sessionId", extras?.getString(EXTRA_SESSION) ?: "")
    }

    companion object {
        private const val KEY_ITEM = "mediaItem"
        const val EXTRA_SERIES = "skjold.series"
        const val EXTRA_SEASON = "skjold.season"
        const val EXTRA_EPISODE = "skjold.episode"
        const val EXTRA_POSTER = "skjold.poster"
        const val EXTRA_WIDE = "skjold.wide"
        const val EXTRA_SEGMENT_FORMAT = "skjold.segmentFormat"
        const val EXTRA_SESSION = "skjold.sessionId"
        const val EXTRA_DURATION_MS = "skjold.durationMs"
    }
}
