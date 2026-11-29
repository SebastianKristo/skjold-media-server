package no.skjold.core

import android.app.Application
import android.content.Context
import android.os.Build
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.crossfade
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import no.skjold.core.api.ApiClient
import no.skjold.core.api.SkjoldApi
import no.skjold.core.auth.DeepLinks
import no.skjold.core.download.DownloadManager
import no.skjold.core.download.DownloadStore
import no.skjold.core.net.Connectivity
import no.skjold.core.progress.ProgressReporter
import no.skjold.core.repo.SkjoldRepository
import no.skjold.core.session.SessionStore

/** Tiny manual dependency graph shared by the phone and TV apps. */
class SkjoldGraph(val context: Context, val isTv: Boolean) {
    /** Process-wide scope for work that must outlive a screen (stop events, HLS cleanup). */
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    val deviceType: String = if (isTv) "androidtv" else "android"
    val deviceName: String = listOfNotNull(Build.MANUFACTURER?.replaceFirstChar { it.uppercase() }, Build.MODEL)
        .joinToString(" ").ifBlank { if (isTv) "Android TV" else "Android" }

    val session = SessionStore(context)
    val apiClient = ApiClient(session, userAgent = "Skjold-${if (isTv) "AndroidTV" else "Android"}/1.0 (Android ${Build.VERSION.RELEASE})")
    val api: SkjoldApi get() = apiClient.api
    val urls = MediaUrls(session)
    val connectivity = Connectivity(context)
    val progress = ProgressReporter(context, apiClient.api)
    val downloads = DownloadStore(context)
    val downloadManager = DownloadManager(context, this)
    val repo = SkjoldRepository(this)
    /** `skjold://auth` / `skjold://link` intents waiting for a screen to handle them. */
    val deepLinks = DeepLinks()
}

object Skjold {
    lateinit var graph: SkjoldGraph
        private set

    val isInitialized: Boolean get() = this::graph.isInitialized

    fun init(context: Context, isTv: Boolean) {
        if (isInitialized) return
        graph = SkjoldGraph(context.applicationContext, isTv)
        runBlocking { graph.session.load() }
        graph.connectivity.addOnlineListener {
            graph.appScope.launch { if (graph.session.current.isLoggedIn) graph.progress.flush() }
        }
    }
}

/** Base application for both apps: initialises the graph and Coil's singleton loader. */
abstract class SkjoldApplication : Application(), SingletonImageLoader.Factory {
    abstract val isTv: Boolean

    override fun onCreate() {
        super.onCreate()
        Skjold.init(this, isTv)
        Skjold.graph.appScope.launch {
            if (Skjold.graph.session.current.isLoggedIn) {
                Skjold.graph.progress.flush()
                Skjold.graph.repo.refreshUser()
                runCatching { Skjold.graph.repo.systemInfo() } // updates isRemote
            }
        }
    }

    override fun newImageLoader(context: PlatformContext): ImageLoader =
        ImageLoader.Builder(context)
            .components { add(OkHttpNetworkFetcherFactory(callFactory = { Skjold.graph.apiClient.okHttp })) }
            .crossfade(true)
            .build()
}
