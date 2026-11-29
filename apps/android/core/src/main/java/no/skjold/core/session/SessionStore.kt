package no.skjold.core.session

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import no.skjold.core.api.SkjoldJson
import no.skjold.core.model.AuthResponse
import no.skjold.core.model.SystemInfo
import no.skjold.core.model.User
import java.util.UUID

private val Context.sessionDataStore: DataStore<Preferences> by preferencesDataStore(name = "skjold_session")

data class Session(
    val serverUrl: String? = null,
    val serverName: String? = null,
    val remoteUrl: String? = null,
    /** Last `/api/system/info` said we reach the server via internet/Cloudflare (in memory only). */
    val isRemote: Boolean = false,
    val token: String? = null,
    val user: User? = null,
    val deviceId: String = "",
) {
    val hasServer: Boolean get() = serverUrl != null
    val isLoggedIn: Boolean get() = serverUrl != null && token != null
    val isAdmin: Boolean get() = user?.isAdmin == true
}

/**
 * Server URL + auth token persisted in DataStore, mirrored in memory so that OkHttp
 * interceptors and URL helpers can read it synchronously.
 */
class SessionStore(private val context: Context) {
    private val _state = MutableStateFlow(Session())
    val state: StateFlow<Session> = _state.asStateFlow()
    val current: Session get() = _state.value

    private val _unauthorized = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    /** Emits when the server rejected our token (401). */
    val unauthorized: SharedFlow<Unit> = _unauthorized.asSharedFlow()

    suspend fun load() {
        val prefs = context.sessionDataStore.data.first()
        val deviceId: String = prefs[KEY_DEVICE_ID] ?: UUID.randomUUID().toString().also { id ->
            context.sessionDataStore.edit { it[KEY_DEVICE_ID] = id }
        }
        val user = prefs[KEY_USER]?.let { raw ->
            runCatching { SkjoldJson.decodeFromString(User.serializer(), raw) }.getOrNull()
        }
        _state.value = Session(
            serverUrl = prefs[KEY_SERVER_URL],
            serverName = prefs[KEY_SERVER_NAME],
            remoteUrl = prefs[KEY_REMOTE_URL],
            token = prefs[KEY_TOKEN],
            user = user,
            deviceId = deviceId,
        )
    }

    suspend fun setServer(url: String, info: SystemInfo) {
        val changed = url != current.serverUrl
        context.sessionDataStore.edit {
            it[KEY_SERVER_URL] = url
            it[KEY_SERVER_NAME] = info.name
            if (info.remoteUrl != null) it[KEY_REMOTE_URL] = info.remoteUrl else it.remove(KEY_REMOTE_URL)
            if (changed) {
                it.remove(KEY_TOKEN)
                it.remove(KEY_USER)
            }
        }
        _state.update {
            it.copy(
                serverUrl = url,
                serverName = info.name,
                remoteUrl = info.remoteUrl,
                isRemote = info.isRemote,
                token = if (changed) null else it.token,
                user = if (changed) null else it.user,
            )
        }
    }

    fun setRemote(isRemote: Boolean) {
        _state.update { it.copy(isRemote = isRemote) }
    }

    /** Switches between LAN and remote address without logging out (same server). */
    suspend fun switchAddress(url: String) {
        context.sessionDataStore.edit { it[KEY_SERVER_URL] = url }
        _state.update { it.copy(serverUrl = url) }
    }

    suspend fun setAuth(auth: AuthResponse) {
        context.sessionDataStore.edit {
            it[KEY_TOKEN] = auth.token
            it[KEY_USER] = SkjoldJson.encodeToString(User.serializer(), auth.user)
        }
        _state.update { it.copy(token = auth.token, user = auth.user) }
    }

    suspend fun setUser(user: User) {
        context.sessionDataStore.edit { it[KEY_USER] = SkjoldJson.encodeToString(User.serializer(), user) }
        _state.update { it.copy(user = user) }
    }

    suspend fun clearAuth() {
        context.sessionDataStore.edit {
            it.remove(KEY_TOKEN)
            it.remove(KEY_USER)
        }
        _state.update { it.copy(token = null, user = null) }
    }

    suspend fun forgetServer() {
        context.sessionDataStore.edit {
            it.remove(KEY_TOKEN)
            it.remove(KEY_USER)
            it.remove(KEY_SERVER_URL)
            it.remove(KEY_SERVER_NAME)
            it.remove(KEY_REMOTE_URL)
        }
        _state.update { Session(deviceId = it.deviceId) }
    }

    fun notifyUnauthorized() {
        _unauthorized.tryEmit(Unit)
    }

    private companion object {
        val KEY_SERVER_URL = stringPreferencesKey("server_url")
        val KEY_SERVER_NAME = stringPreferencesKey("server_name")
        val KEY_REMOTE_URL = stringPreferencesKey("remote_url")
        val KEY_TOKEN = stringPreferencesKey("token")
        val KEY_USER = stringPreferencesKey("user")
        val KEY_DEVICE_ID = stringPreferencesKey("device_id")
    }
}
