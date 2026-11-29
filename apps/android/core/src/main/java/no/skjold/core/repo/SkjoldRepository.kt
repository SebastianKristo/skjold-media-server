package no.skjold.core.repo

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import no.skjold.core.api.SkjoldJson
import no.skjold.core.SkjoldGraph
import no.skjold.core.api.userMessage
import no.skjold.core.auth.DeviceCode
import no.skjold.core.auth.DeviceLoginState
import no.skjold.core.model.DeviceLinkInfo
import no.skjold.core.model.DeviceStartRequest
import no.skjold.core.model.ExchangeRequest
import no.skjold.core.model.ArrQueueItem
import no.skjold.core.model.ArrRequest
import no.skjold.core.model.ArrSearchResults
import no.skjold.core.model.ArrShowDetail
import no.skjold.core.model.AuthResponse
import no.skjold.core.model.CalendarResponse
import no.skjold.core.model.CreateProfileRequest
import no.skjold.core.model.EpisodeRef
import no.skjold.core.model.HouseholdDeviceRequest
import no.skjold.core.model.Profile
import no.skjold.core.model.ProfileAvatar
import no.skjold.core.model.ProfilePinException
import no.skjold.core.model.ProfileSwitchRequest
import no.skjold.core.model.SeasonSelection
import no.skjold.core.model.ChangePasswordRequest
import no.skjold.core.model.Device
import no.skjold.core.model.Genre
import no.skjold.core.model.HomeResponse
import no.skjold.core.model.IdentifyRequest
import no.skjold.core.model.IdentifyResult
import no.skjold.core.model.ItemDetail
import no.skjold.core.model.ItemSummary
import no.skjold.core.model.ItemsPage
import no.skjold.core.model.LoginRequest
import no.skjold.core.model.MediaSegment
import no.skjold.core.model.PersonDetail
import no.skjold.core.model.Qualities
import no.skjold.core.model.Quality
import no.skjold.core.model.SearchResults
import no.skjold.core.model.SegmentInput
import no.skjold.core.model.SegmentsUpdate
import no.skjold.core.model.SetupRequest
import no.skjold.core.model.SubtitleDownloadRequest
import no.skjold.core.model.SubtitleSearchResult
import no.skjold.core.model.SubtitleTrack
import no.skjold.core.model.SystemInfo
import no.skjold.core.model.User
import no.skjold.core.model.UserData
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import retrofit2.HttpException
import java.io.IOException

data class ItemsQuery(
    val libraryId: String? = null,
    val types: List<String> = emptyList(),
    val genre: String? = null,
    val search: String? = null,
    val sort: String = "title", // title | year | added | rating | played | random
    val order: String = "asc",
    val unplayed: Boolean = false,
    val favorite: Boolean = false,
    val limit: Int = 100,
    val offset: Int = 0,
) {
    fun toMap(): Map<String, String> = buildMap {
        libraryId?.let { put("libraryId", it) }
        if (types.isNotEmpty()) put("type", types.joinToString(","))
        genre?.let { put("genre", it) }
        search?.takeIf { it.isNotBlank() }?.let { put("search", it) }
        put("sort", sort)
        put("order", order)
        if (unplayed) put("unplayed", "1")
        if (favorite) put("favorite", "1")
        put("limit", limit.toString())
        put("offset", offset.toString())
    }
}

/** Thin layer above [no.skjold.core.api.SkjoldApi] that keeps the session in sync. */
class SkjoldRepository(private val graph: SkjoldGraph) {
    private val api get() = graph.api
    private val session get() = graph.session
    private var cachedQualities: List<Quality>? = null

    // ---- server / auth

    /** Accepts "192.168.1.10", "nas.local:7979", "https://skjold.example.com" ... */
    fun candidateUrls(input: String): List<String> {
        val raw = input.trim().trimEnd('/')
        if (raw.isEmpty()) return emptyList()
        if (raw.startsWith("http://") || raw.startsWith("https://")) return listOf(raw)
        val hostPart = raw.substringBefore('/')
        val hasPort = hostPart.contains(':')
        return buildList {
            if (!hasPort) add("http://$hostPart:7979" + raw.removePrefix(hostPart))
            add("https://$raw")
            add("http://$raw")
        }.distinct()
    }

    /** Probes the candidates and stores the first that answers. */
    suspend fun connect(input: String): Pair<String, SystemInfo> {
        var lastError: Throwable = IOException("Ugyldig adresse")
        for (url in candidateUrls(input)) {
            try {
                val info = graph.apiClient.probe(url)
                session.setServer(url, info)
                return url to info
            } catch (t: Throwable) {
                lastError = t
            }
        }
        throw lastError
    }

    suspend fun systemInfo(): SystemInfo = api.systemInfo().also { session.setInfo(it) }

    /** Wi-Fi vs. mobile data (or remote access) default quality. */
    fun preferredQuality(): String =
        graph.connectivity.preferredQuality(session.current.user?.preferences, session.current.isRemote)

    suspend fun changePassword(current: String, new: String) = api.changePassword(ChangePasswordRequest(current, new))

    suspend fun devices(): List<Device> = api.devices()

    suspend fun login(username: String, password: String): User {
        val auth = api.login(LoginRequest(username.trim(), password, graph.deviceName, graph.deviceType))
        session.setAuth(auth)
        return auth.user
    }

    suspend fun setup(username: String, password: String, serverName: String?, tmdbKey: String?): User {
        val auth: AuthResponse = api.setup(
            SetupRequest(username.trim(), password, serverName?.takeIf { it.isNotBlank() }, tmdbKey?.takeIf { it.isNotBlank() }),
        )
        session.setAuth(auth)
        return auth.user
    }

    // ---- passwordless sign-in (v2)

    /**
     * «Logg inn med kode» on this (new) device: starts a request, then polls every `interval` seconds until another
     * device approves (→ the session is stored and [DeviceLoginState.SignedIn] emitted), denies or the code expires.
     * Cancel the collector to stop polling.
     */
    fun deviceLogin(): Flow<DeviceLoginState> = flow {
        emit(DeviceLoginState.Starting)
        val start = try {
            api.deviceStart(DeviceStartRequest(graph.deviceName, graph.deviceType))
        } catch (e: CancellationException) {
            throw e
        } catch (e: HttpException) {
            emit(
                DeviceLoginState.Failed(
                    if (e.code() == 404) "Serveren støtter ikke innlogging med kode ennå. Logg inn med passord." else e.userMessage(),
                ),
            )
            return@flow
        } catch (e: Throwable) {
            emit(DeviceLoginState.Failed(e.userMessage()))
            return@flow
        }
        val expiresAt = DeviceCode.parseExpiry(start.expiresAt) ?: (System.currentTimeMillis() + 10 * 60_000L)
        emit(
            DeviceLoginState.Waiting(
                code = start.code,
                displayCode = start.displayCode.ifBlank { DeviceCode.display(start.code) },
                qrUrl = start.qrUrl.ifBlank { start.code },
                linkAddress = DeviceCode.linkAddress(start.qrUrl, session.current.serverUrl),
                expiresAtMillis = expiresAt,
            ),
        )
        val intervalMs = (start.interval.coerceAtLeast(1.0) * 1000).toLong()
        var failures = 0
        while (true) {
            delay(intervalMs)
            if (System.currentTimeMillis() >= expiresAt) {
                emit(DeviceLoginState.Expired)
                return@flow
            }
            val poll = try {
                api.devicePoll(start.pollToken).also { failures = 0 }
            } catch (e: CancellationException) {
                throw e
            } catch (e: HttpException) {
                if (e.code() == 404 || e.code() == 410) {
                    emit(DeviceLoginState.Expired)
                    return@flow
                }
                failures++
                if (failures >= 15) {
                    emit(DeviceLoginState.Failed(e.userMessage()))
                    return@flow
                }
                continue
            } catch (e: Throwable) {
                failures++
                if (failures >= 15) {
                    emit(DeviceLoginState.Failed(e.userMessage()))
                    return@flow
                }
                continue
            }
            when (poll.status.lowercase()) {
                "approved" -> {
                    val token = poll.token
                    if (token.isNullOrBlank()) {
                        emit(DeviceLoginState.Failed("Serveren godkjente innloggingen, men sendte ingen nøkkel. Lag en ny kode."))
                        return@flow
                    }
                    emit(DeviceLoginState.Approving)
                    try {
                        val user = poll.user ?: api.meWithToken("Bearer $token")
                        session.setAuth(AuthResponse(token, user))
                        emit(DeviceLoginState.SignedIn(user))
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Throwable) {
                        emit(DeviceLoginState.Failed(e.userMessage()))
                    }
                    return@flow
                }
                "denied" -> {
                    emit(DeviceLoginState.Denied)
                    return@flow
                }
                "expired" -> {
                    emit(DeviceLoginState.Expired)
                    return@flow
                }
                else -> Unit // pending
            }
        }
    }

    /** Approving device: what is asking to sign in. */
    suspend fun deviceLinkInfo(code: String): DeviceLinkInfo = api.deviceInfo(DeviceCode.normalize(code))

    suspend fun approveDevice(code: String) {
        val response = api.deviceApprove(DeviceCode.normalize(code))
        if (!response.isSuccessful) throw HttpException(response)
    }

    suspend fun denyDevice(code: String) {
        val response = api.deviceDeny(DeviceCode.normalize(code))
        if (!response.isSuccessful) throw HttpException(response)
    }

    /** One-time code from the browser flow (`skjold://auth?code=…`) → session. */
    suspend fun exchange(code: String): User {
        val auth = api.exchange(ExchangeRequest(code, graph.deviceName, graph.deviceType))
        session.setAuth(auth)
        return auth.user
    }

    /** `<server>/auth/app?redirect=skjold://auth&deviceName=…&method=passkey|skjold` for a Custom Tab. */
    fun webSignInUrl(method: String): String? {
        val base = session.current.serverUrl?.toHttpUrlOrNull() ?: return null
        return base.newBuilder()
            .addPathSegments("auth/app")
            .addQueryParameter("redirect", "skjold://auth")
            .addQueryParameter("deviceName", graph.deviceName)
            .addQueryParameter("deviceType", graph.deviceType)
            .addQueryParameter("method", method)
            .build()
            .toString()
    }

    suspend fun logout() {
        runCatching { api.logout() }
        session.clearAuth()
    }

    suspend fun refreshUser(): User? = runCatching { api.me().also { session.setUser(it) } }.getOrNull()

    /** PATCH a subset of preferences. Values: String, Boolean, Number or null. */
    suspend fun updatePreferences(changes: Map<String, Any?>): User {
        val body = buildJsonObject {
            changes.forEach { (key, value) ->
                put(
                    key,
                    when (value) {
                        null -> JsonNull
                        is String -> JsonPrimitive(value)
                        is Boolean -> JsonPrimitive(value)
                        is Number -> JsonPrimitive(value)
                        else -> JsonPrimitive(value.toString())
                    },
                )
            }
        }
        val user = api.updatePreferences(body)
        session.setUser(user)
        return user
    }

    suspend fun qualities(): List<Quality> {
        cachedQualities?.let { return it }
        return runCatching { api.qualities() }.getOrNull()?.takeIf { it.isNotEmpty() }
            ?.also { cachedQualities = it } ?: Qualities.defaults
    }

    // ---- browsing

    suspend fun home(): HomeResponse = api.home()
    suspend fun items(query: ItemsQuery): ItemsPage = api.items(query.toMap())
    suspend fun item(id: String): ItemDetail = api.item(id)
    suspend fun children(id: String): List<ItemSummary> = api.children(id)
    suspend fun similar(id: String): List<ItemSummary> = runCatching { api.similar(id) }.getOrDefault(emptyList())
    suspend fun genres(type: String): List<Genre> = runCatching { api.genres(type) }.getOrDefault(emptyList())
    suspend fun search(query: String): SearchResults = api.search(query)
    suspend fun person(id: String): PersonDetail = api.person(id)

    suspend fun setPlayed(id: String, played: Boolean): UserData =
        if (played) api.markPlayed(id) else api.markUnplayed(id)

    suspend fun setFavorite(id: String, favorite: Boolean): UserData =
        if (favorite) api.addFavorite(id) else api.removeFavorite(id)

    // ---- admin

    suspend fun identifySearch(id: String, query: String?, year: Int?): List<IdentifyResult> =
        api.identifySearch(id, query?.takeIf { it.isNotBlank() }, year)

    suspend fun identify(id: String, tmdbId: Long): ItemDetail = api.identify(id, IdentifyRequest(tmdbId))
    suspend fun refreshMetadata(id: String): ItemDetail = api.refresh(id)
    suspend fun segments(id: String): List<MediaSegment> = api.segments(id)

    suspend fun saveSegments(id: String, segments: List<SegmentInput>) =
        api.putSegments(id, SegmentsUpdate(segments))

    suspend fun detectSegments(id: String): String = api.detectSegments(id).taskId

    suspend fun searchSubtitles(id: String, languages: List<String>): List<SubtitleSearchResult> =
        api.searchSubtitles(id, languages.joinToString(",").ifBlank { null })

    suspend fun downloadSubtitle(id: String, result: SubtitleSearchResult): SubtitleTrack =
        api.downloadSubtitle(id, SubtitleDownloadRequest(result.provider, result.id))

    // ---- calendar (docs/ARR.md §2)

    /** @param from/to `YYYY-MM-DD`, @param scope [no.skjold.core.model.CalendarScope]. */
    suspend fun calendar(from: String, to: String, scope: String): CalendarResponse = api.calendar(from, to, scope)

    // ---- Sonarr / Radarr (docs/ARR.md)

    /** @param type movie | show | all */
    suspend fun arrSearch(query: String, type: String = "all"): ArrSearchResults = api.arrSearch(query.trim(), type)

    suspend fun arrShow(tvdbId: Long): ArrShowDetail = api.arrShow(tvdbId)

    suspend fun requestMovie(tmdbId: Long): ArrRequest = createRequest(
        buildJsonObject {
            put("kind", "movie")
            put("tmdbId", tmdbId)
        },
    )

    suspend fun requestShow(tvdbId: Long, seasons: SeasonSelection): ArrRequest = createRequest(
        buildJsonObject {
            put("kind", "show")
            put("tvdbId", tvdbId)
            when (seasons) {
                SeasonSelection.All -> put("seasons", "all")
                SeasonSelection.Future -> put("seasons", "future")
                is SeasonSelection.Seasons -> putJsonArray("seasons") { seasons.numbers.distinct().sorted().forEach { add(it) } }
            }
        },
    )

    suspend fun requestEpisodes(tvdbId: Long, episodes: List<EpisodeRef>): ArrRequest = createRequest(
        buildJsonObject {
            put("kind", "episodes")
            put("tvdbId", tvdbId)
            putJsonArray("episodes") {
                episodes.distinct().forEach { ep ->
                    addJsonObject {
                        put("season", ep.season)
                        put("episode", ep.episode)
                    }
                }
            }
        },
    )

    /** The server may answer with the request itself or `{ request: … }`; anything else → a request without status. */
    private suspend fun createRequest(body: JsonObject): ArrRequest {
        val element = api.createArrRequest(body)
        val obj = (element as? JsonObject)?.let { (it["request"] as? JsonObject) ?: it } ?: return ArrRequest()
        return runCatching { SkjoldJson.decodeFromJsonElement(ArrRequest.serializer(), obj) }.getOrDefault(ArrRequest())
    }

    /** @param mine true → `?mine=1` (own requests); false → everyone's (admin). */
    suspend fun arrRequests(mine: Boolean): List<ArrRequest> {
        val element = api.arrRequests(if (mine) 1 else null)
        val array: JsonArray = when (element) {
            is JsonArray -> element
            is JsonObject -> (element["requests"] ?: element["items"]) as? JsonArray ?: JsonArray(emptyList())
            else -> JsonArray(emptyList())
        }
        return array.mapNotNull { runCatching { SkjoldJson.decodeFromJsonElement(ArrRequest.serializer(), it) }.getOrNull() }
    }

    suspend fun approveRequest(id: String) = api.approveArrRequest(id).ensureSuccess()
    suspend fun declineRequest(id: String) = api.declineArrRequest(id).ensureSuccess()
    suspend fun cancelRequest(id: String) = api.deleteArrRequest(id).ensureSuccess()

    suspend fun arrQueue(): List<ArrQueueItem> = api.arrQueue()
    suspend fun removeFromQueue(kind: String, id: String) = api.deleteArrQueueItem(kind, id).ensureSuccess()

    // ---- household profiles (docs/PROFILES.md)

    /**
     * Profiles of the household. Also records whether this is a household device: the server only answers on one
     * (403/401 otherwise → [no.skjold.core.session.Session.householdDevice] = false and the error is rethrown).
     */
    suspend fun profiles(): List<Profile> {
        try {
            return api.profiles().also { session.setHouseholdDevice(true) }
        } catch (e: HttpException) {
            if (e.code() == 401 || e.code() == 403 || e.code() == 404) session.setHouseholdDevice(false)
            throw e
        }
    }

    /**
     * Switches this device to [profileId]. The server issues a new token for the same device (the old one becomes
     * invalid), which replaces the stored token. Throws [ProfilePinException] for a wrong PIN or while locked.
     */
    suspend fun switchProfile(profileId: String, pin: String?): User {
        runCatching { graph.progress.flush() } // progress of the previous profile goes out with its own token
        val auth = try {
            api.switchProfile(profileId, ProfileSwitchRequest(pin?.takeIf { it.isNotBlank() }))
        } catch (e: HttpException) {
            when (e.code()) {
                401 -> throw ProfilePinException(false, if (pin.isNullOrBlank()) "Profilen krever PIN-kode." else "Feil PIN-kode. Prøv igjen.")
                423, 429 -> throw ProfilePinException(true, "For mange feil forsøk. Vent ett minutt og prøv igjen.")
                else -> throw e
            }
        }
        session.setAuth(auth)
        cachedQualities = null
        return auth.user
    }

    suspend fun createProfile(name: String, avatar: ProfileAvatar?, isKid: Boolean, maxRating: String?, pin: String?): Profile =
        api.createProfile(
            CreateProfileRequest(
                name = name.trim(),
                avatar = avatar,
                isKid = isKid,
                maxRating = maxRating?.takeIf { isKid && it.isNotBlank() },
                pin = pin?.takeIf { it.length == 4 },
            ),
        )

    /** PATCH a subset (`name`, `avatar`, `isKid`, `maxRating`, `pin` – null removes the PIN). */
    suspend fun updateProfile(id: String, changes: JsonObject): Profile = api.updateProfile(id, changes)

    suspend fun deleteProfile(id: String) = api.deleteProfile(id).ensureSuccess()

    /** «Del enheten med husstanden» (admin token). */
    suspend fun setHouseholdDevice(enabled: Boolean) {
        api.setHouseholdDevice(HouseholdDeviceRequest(enabled)).ensureSuccess()
        session.setHouseholdDevice(enabled)
    }

    private fun retrofit2.Response<Unit>.ensureSuccess() {
        if (!isSuccessful) throw HttpException(this)
    }

    suspend fun <T> io(block: suspend () -> T): T = withContext(Dispatchers.IO) { block() }
}
