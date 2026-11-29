package no.skjold.player

import android.content.Context
import android.hardware.display.DisplayManager
import android.media.MediaCodecList
import android.view.Display
import no.skjold.core.model.DeviceProfile

/** Builds the [DeviceProfile] sent to `POST /api/items/:id/playback` from the device's decoders. */
object DeviceProfiles {
    @Volatile
    private var cached: DeviceProfile? = null

    fun get(context: Context, isTv: Boolean): DeviceProfile = cached ?: create(context, isTv).also { cached = it }

    private fun create(context: Context, isTv: Boolean): DeviceProfile {
        val decoderMimes: Set<String> = runCatching {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                .filter { !it.isEncoder }
                .flatMap { info -> info.supportedTypes.map { it.lowercase() } }
                .toSet()
        }.getOrDefault(setOf("video/avc", "audio/mp4a-latm"))

        val video = buildList {
            if ("video/avc" in decoderMimes) add("h264")
            if ("video/hevc" in decoderMimes) add("hevc")
            if ("video/x-vnd.on2.vp9" in decoderMimes) add("vp9")
            if ("video/av01" in decoderMimes) add("av1")
            if (isEmpty()) add("h264")
        }
        // ExoPlayer ships software decoders/extractors for these; ac3/eac3 only if a decoder exists
        // (or passthrough on TV – most Android TV devices expose a decoder for them).
        val audio = buildList {
            addAll(listOf("aac", "mp3", "opus", "flac", "vorbis"))
            if ("audio/ac3" in decoderMimes) add("ac3")
            if ("audio/eac3" in decoderMimes) add("eac3")
        }
        val hdr = runCatching {
            val dm = context.getSystemService(DisplayManager::class.java)
            val display = dm.getDisplay(Display.DEFAULT_DISPLAY)
            display?.hdrCapabilities?.supportedHdrTypes?.isNotEmpty() == true
        }.getOrDefault(false)

        return DeviceProfile(
            name = if (isTv) "androidtv" else "android",
            containers = listOf("mp4", "mkv", "webm", "mov", "ts"),
            videoCodecs = video,
            audioCodecs = audio,
            maxHeight = null,
            supportsHdr = hdr && "video/hevc" in decoderMimes,
        )
    }
}
