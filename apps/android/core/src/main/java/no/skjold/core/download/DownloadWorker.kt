package no.skjold.core.download

import android.app.Notification
import android.content.Context
import android.content.pm.ServiceInfo
import android.os.Build
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.CoroutineWorker
import androidx.work.ForegroundInfo
import androidx.work.WorkerParameters
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import no.skjold.core.R
import no.skjold.core.Skjold
import no.skjold.core.api.SkjoldJson
import no.skjold.core.api.userMessage
import no.skjold.core.model.DownloadJob
import no.skjold.core.model.DownloadStatus
import no.skjold.core.model.ItemDetail
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

class DownloadWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    private val graph get() = Skjold.graph
    private val store get() = graph.downloads
    private val notificationId = (inputData.getString(KEY_ITEM_ID) ?: "").hashCode()
    private var title: String = ""

    override suspend fun doWork(): Result {
        val jobId = inputData.getString(KEY_JOB_ID) ?: return Result.failure()
        val itemId = inputData.getString(KEY_ITEM_ID) ?: return Result.failure()
        if (store.get(itemId) == null) return Result.success() // deleted meanwhile
        title = store.get(itemId)?.item?.let { displayTitle(it.title, it.showTitle, it.seasonNumber, it.episodeNumber) } ?: ""
        ensureChannel(applicationContext)
        runCatching { setForeground(foregroundInfo(applicationContext.getString(R.string.skjold_download_preparing, title), 0, true)) }

        return try {
            val job = waitUntilReady(jobId, itemId)
            if (job.status == DownloadStatus.FAILED) {
                fail(itemId, "Serveren kunne ikke klargjøre filen")
                return Result.failure()
            }
            val dir = store.dirFor(itemId)
            saveMetadata(itemId, job, dir)
            val subs = saveSubtitles(job, dir)
            store.update(itemId) { it.copy(subtitles = subs, status = OfflineStatus.DOWNLOADING, progress = 0.0) }

            val fileUrl = graph.urls.resolve(job.fileUrl ?: "/api/downloads/${job.id}/file")
                ?: throw IOException("Ingen server")
            val video = File(dir, "video.mp4")
            downloadWithProgress(itemId, fileUrl, video, job.size)
            if (isStopped) return Result.retry()

            store.update(itemId) {
                it.copy(status = OfflineStatus.COMPLETED, progress = 1.0, videoFile = video.absolutePath, error = null)
            }
            notifyFinished(applicationContext.getString(R.string.skjold_download_done, title))
            Result.success()
        } catch (e: CancellationException) {
            throw e
        } catch (e: IOException) {
            if (store.get(itemId) == null) return Result.success()
            store.update(itemId) { it.copy(status = OfflineStatus.QUEUED, error = e.userMessage()) }
            if (runAttemptCount < 8) Result.retry() else {
                fail(itemId, e.userMessage()); Result.failure()
            }
        } catch (e: Throwable) {
            fail(itemId, e.userMessage())
            Result.failure()
        }
    }

    private suspend fun waitUntilReady(jobId: String, itemId: String): DownloadJob {
        var job = graph.api.download(jobId)
        while (job.status == DownloadStatus.QUEUED || job.status == DownloadStatus.PROCESSING) {
            if (isStopped) throw CancellationException()
            store.update(itemId, persist = false) { it.copy(status = OfflineStatus.PREPARING, progress = job.progress) }
            updateNotification(applicationContext.getString(R.string.skjold_download_preparing, title), (job.progress * 100).toInt(), job.progress <= 0.0)
            delay(POLL_MS)
            job = graph.api.download(jobId)
        }
        return job
    }

    private suspend fun saveMetadata(itemId: String, job: DownloadJob, dir: File) {
        // Full item JSON (overview, cast, segments …) for offline detail/playback.
        val detail: ItemDetail? = runCatching { graph.api.item(itemId) }.getOrNull()
        var jsonPath: String? = null
        if (detail != null) {
            val f = File(dir, "item.json")
            withContext(Dispatchers.IO) { f.writeText(SkjoldJson.encodeToString(ItemDetail.serializer(), detail)) }
            jsonPath = f.absolutePath
        }
        val item = job.item
        val poster = fetchTo(graph.urls.image(item.posterUrl ?: item.showId?.let { "/api/images/items/$it/poster" }, 400), File(dir, "poster.jpg"))
        val thumb = fetchTo(graph.urls.image(item.thumbUrl ?: item.backdropUrl, 780), File(dir, "thumb.jpg"))
        store.update(itemId) {
            it.copy(itemJsonFile = jsonPath, posterFile = poster?.absolutePath, thumbFile = thumb?.absolutePath, item = item)
        }
    }

    private suspend fun saveSubtitles(job: DownloadJob, dir: File): List<OfflineSubtitle> =
        job.subtitles.filter { it.textBased }.mapNotNull { sub ->
            val safe = sub.id.replace(Regex("[^A-Za-z0-9_.-]"), "_")
            val vtt = fetchTo(graph.urls.resolve(sub.url) ?: graph.urls.subtitleVtt(sub.id), File(dir, "sub-$safe.vtt"))
            val srt = fetchTo(graph.urls.subtitleSrt(sub.id), File(dir, "sub-$safe.srt"))
            if (vtt == null && srt == null) null
            else OfflineSubtitle(sub.id, sub.language, sub.title, sub.forced, vtt?.absolutePath, srt?.absolutePath)
        }

    /** Small files (images, subtitles). Returns null on failure. */
    private suspend fun fetchTo(url: String?, target: File): File? {
        if (url == null) return null
        return withContext(Dispatchers.IO) {
            runCatching {
                graph.apiClient.okHttp.newCall(Request.Builder().url(url).build()).execute().use { resp ->
                    if (!resp.isSuccessful) return@use null
                    val body = resp.body ?: return@use null
                    target.outputStream().use { out -> body.byteStream().copyTo(out) }
                    target
                }
            }.getOrNull()
        }
    }

    /** Resumable (HTTP Range) download of the converted MP4. */
    private suspend fun downloadWithProgress(itemId: String, url: String, target: File, expectedSize: Long?) =
        withContext(Dispatchers.IO) {
            val part = File(target.parentFile, target.name + ".part")
            val existing = if (part.exists()) part.length() else 0L
            val request = Request.Builder().url(url).apply {
                if (existing > 0) header("Range", "bytes=$existing-")
            }.build()
            graph.apiClient.okHttp.newCall(request).execute().use { resp ->
                if (resp.code == 416 && existing > 0) { // already complete
                    part.renameTo(target)
                    return@use
                }
                if (!resp.isSuccessful) throw IOException("HTTP ${resp.code}")
                val body = resp.body ?: throw IOException("Tomt svar")
                val append = resp.code == 206 && existing > 0
                val startAt = if (append) existing else 0L
                val total = (if (body.contentLength() > 0) body.contentLength() + startAt else null) ?: expectedSize
                store.update(itemId) { it.copy(totalBytes = total, status = OfflineStatus.DOWNLOADING) }

                FileOutputStream(part, append).use { out ->
                    val input = body.byteStream()
                    val buffer = ByteArray(64 * 1024)
                    var written = startAt
                    var lastTick = 0L
                    while (true) {
                        if (isStopped) return@use
                        val read = input.read(buffer)
                        if (read < 0) break
                        out.write(buffer, 0, read)
                        written += read
                        val now = System.currentTimeMillis()
                        if (now - lastTick > 750) {
                            lastTick = now
                            val p = if (total != null && total > 0) written.toDouble() / total else 0.0
                            store.update(itemId, persist = false) { it.copy(bytesDownloaded = written, progress = p) }
                            updateNotification(
                                applicationContext.getString(R.string.skjold_download_downloading, title),
                                (p * 100).toInt(),
                                total == null,
                            )
                        }
                    }
                    store.update(itemId) { it.copy(bytesDownloaded = written) }
                }
                if (!isStopped) {
                    if (target.exists()) target.delete()
                    if (!part.renameTo(target)) throw IOException("Kunne ikke lagre filen")
                }
            }
        }

    private fun fail(itemId: String, message: String) {
        store.update(itemId) { it.copy(status = OfflineStatus.FAILED, error = message) }
        notifyFinished(applicationContext.getString(R.string.skjold_download_failed, title))
    }

    private fun buildNotification(text: String, progress: Int, indeterminate: Boolean): Notification =
        NotificationCompat.Builder(applicationContext, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_skjold_notification)
            .setContentTitle(text)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setSilent(true)
            .setProgress(100, progress.coerceIn(0, 100), indeterminate)
            .build()

    private fun foregroundInfo(text: String, progress: Int, indeterminate: Boolean): ForegroundInfo {
        val n = buildNotification(text, progress, indeterminate)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ForegroundInfo(notificationId, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            ForegroundInfo(notificationId, n)
        }
    }

    private suspend fun updateNotification(text: String, progress: Int, indeterminate: Boolean) {
        runCatching { setForeground(foregroundInfo(text, progress, indeterminate)) }
    }

    private fun notifyFinished(text: String) {
        val manager = NotificationManagerCompat.from(applicationContext)
        if (!manager.areNotificationsEnabled()) return
        val n = NotificationCompat.Builder(applicationContext, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_skjold_notification)
            .setContentTitle(text)
            .setAutoCancel(true)
            .build()
        runCatching { manager.notify(notificationId + 1, n) }
    }

    companion object {
        const val KEY_JOB_ID = "jobId"
        const val KEY_ITEM_ID = "itemId"
        const val CHANNEL_ID = "skjold-downloads"
        private const val POLL_MS = 4000L

        fun ensureChannel(context: Context) {
            val channel = NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_LOW)
                .setName(context.getString(R.string.skjold_download_channel))
                .setDescription(context.getString(R.string.skjold_download_channel_desc))
                .build()
            NotificationManagerCompat.from(context).createNotificationChannel(channel)
        }

        fun displayTitle(title: String, showTitle: String?, season: Int?, episode: Int?): String =
            if (showTitle != null && season != null && episode != null) "$showTitle S$season E$episode" else title
    }
}
