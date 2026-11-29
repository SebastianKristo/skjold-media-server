package no.skjold.core.net

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import no.skjold.core.model.UserPreferences

/** Wraps [ConnectivityManager]: online state and metered/cellular detection. */
class Connectivity(context: Context) {
    private val cm = context.getSystemService(ConnectivityManager::class.java)

    private val _online = MutableStateFlow(computeOnline())
    val online: StateFlow<Boolean> = _online.asStateFlow()

    private val onlineListeners = mutableListOf<() -> Unit>()

    init {
        runCatching {
            cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    val was = _online.value
                    _online.value = true
                    if (!was) synchronized(onlineListeners) { onlineListeners.toList() }.forEach { it() }
                }

                override fun onLost(network: Network) {
                    _online.value = computeOnline()
                }

                override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                    _online.value = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                }
            })
        }
    }

    fun addOnlineListener(listener: () -> Unit) {
        synchronized(onlineListeners) { onlineListeners += listener }
    }

    private fun computeOnline(): Boolean {
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    val isOnline: Boolean get() = computeOnline()

    /** Cellular or otherwise metered connection → use the "mobile data" quality preference. */
    fun isMetered(): Boolean {
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return cm.isActiveNetworkMetered
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) return true
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) return false
        return !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    /** @param viaInternet server reached via Cloudflare/internet (`isRemote`) → mobile data preference too. */
    fun preferredQuality(prefs: UserPreferences?, viaInternet: Boolean = false): String {
        val p = prefs ?: UserPreferences()
        return if (viaInternet || isMetered()) p.qualityCellular else p.qualityWifi
    }
}
