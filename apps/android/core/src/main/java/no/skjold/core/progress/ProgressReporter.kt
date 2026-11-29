package no.skjold.core.progress

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.builtins.ListSerializer
import no.skjold.core.Skjold
import no.skjold.core.api.SkjoldApi
import no.skjold.core.api.SkjoldJson
import no.skjold.core.model.ProgressReport
import retrofit2.HttpException
import java.io.File
import java.io.IOException

/**
 * Sends `/api/playback/progress`. When offline (or the server is unreachable) the event is
 * stored in a small JSON queue and flushed later by [ProgressSyncWorker] once a network is
 * available (WorkManager network constraint) or when connectivity returns.
 */
class ProgressReporter(
    private val context: Context,
    private val api: SkjoldApi,
) {
    private val file = File(context.filesDir, "pending_progress.json")
    private val mutex = Mutex()
    private val serializer = ListSerializer(ProgressReport.serializer())

    suspend fun report(report: ProgressReport) {
        try {
            api.progress(report)
        } catch (e: IOException) {
            enqueue(report)
        } catch (e: HttpException) {
            if (e.code() >= 500) enqueue(report)
        }
    }

    suspend fun enqueue(report: ProgressReport) {
        // Offline events can't reference a server session.
        val r = report.copy(sessionId = null)
        mutex.withLock {
            val list = read().toMutableList()
            // Keep only the latest event per item, but never lose a "stop" (it can mark played).
            val previous = list.lastOrNull { it.itemId == r.itemId }
            list.removeAll { it.itemId == r.itemId }
            val keepPrevious = previous != null && previous.event == "stop" && r.event != "stop" && previous.position > r.position
            val merged = if (keepPrevious && previous != null) previous else r
            list += merged
            write(list)
        }
        scheduleSync()
    }

    /** @return true if the queue is empty afterwards. */
    suspend fun flush(): Boolean = mutex.withLock {
        val pending = read()
        if (pending.isEmpty()) return@withLock true
        val failed = mutableListOf<ProgressReport>()
        for (report in pending) {
            try {
                api.progress(report)
            } catch (e: IOException) {
                failed += report
            } catch (e: HttpException) {
                if (e.code() >= 500) failed += report // 4xx → drop (item deleted etc.)
            }
        }
        write(failed)
        failed.isEmpty()
    }

    fun pendingCount(): Int = runCatching { read().size }.getOrDefault(0)

    fun scheduleSync() {
        val request = OneTimeWorkRequestBuilder<ProgressSyncWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        WorkManager.getInstance(context)
            .enqueueUniqueWork(WORK_NAME, ExistingWorkPolicy.KEEP, request)
    }

    private fun read(): List<ProgressReport> = runCatching {
        if (!file.exists()) emptyList() else SkjoldJson.decodeFromString(serializer, file.readText())
    }.getOrDefault(emptyList())

    private suspend fun write(list: List<ProgressReport>) = withContext(Dispatchers.IO) {
        if (list.isEmpty()) file.delete() else file.writeText(SkjoldJson.encodeToString(serializer, list))
    }

    companion object {
        const val WORK_NAME = "skjold-progress-sync"
    }
}

class ProgressSyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        if (!Skjold.isInitialized || !Skjold.graph.session.current.isLoggedIn) return Result.success()
        return if (Skjold.graph.progress.flush()) Result.success() else Result.retry()
    }
}
