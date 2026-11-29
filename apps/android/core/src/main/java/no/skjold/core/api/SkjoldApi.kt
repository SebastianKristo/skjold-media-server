package no.skjold.core.api

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import no.skjold.core.model.ArrQueueItem
import no.skjold.core.model.ArrSearchResults
import no.skjold.core.model.ArrShowDetail
import no.skjold.core.model.AuthResponse
import no.skjold.core.model.CalendarResponse
import no.skjold.core.model.CreateProfileRequest
import no.skjold.core.model.HouseholdDeviceRequest
import no.skjold.core.model.Profile
import no.skjold.core.model.ProfileSwitchRequest
import no.skjold.core.model.ChangePasswordRequest
import no.skjold.core.model.Device
import no.skjold.core.model.DeviceLinkInfo
import no.skjold.core.model.DevicePollResponse
import no.skjold.core.model.DeviceStartRequest
import no.skjold.core.model.DeviceStartResponse
import no.skjold.core.model.ExchangeRequest
import no.skjold.core.model.DownloadJob
import no.skjold.core.model.DownloadRequest
import no.skjold.core.model.Genre
import no.skjold.core.model.HomeResponse
import no.skjold.core.model.IdentifyRequest
import no.skjold.core.model.IdentifyResult
import no.skjold.core.model.ItemDetail
import no.skjold.core.model.ItemSummary
import no.skjold.core.model.ItemsPage
import no.skjold.core.model.Library
import no.skjold.core.model.LoginRequest
import no.skjold.core.model.MediaSegment
import no.skjold.core.model.PersonDetail
import no.skjold.core.model.PlaybackInfo
import no.skjold.core.model.ProgressReport
import no.skjold.core.model.Quality
import no.skjold.core.model.SearchResults
import no.skjold.core.model.SegmentsUpdate
import no.skjold.core.model.SetupRequest
import no.skjold.core.model.SubtitleDownloadRequest
import no.skjold.core.model.SubtitleSearchResult
import no.skjold.core.model.SubtitleTrack
import no.skjold.core.model.SystemInfo
import no.skjold.core.model.TaskRef
import no.skjold.core.model.User
import no.skjold.core.model.UserData
import retrofit2.Response
import retrofit2.http.Body
import retrofit2.http.DELETE
import retrofit2.http.GET
import retrofit2.http.Header
import retrofit2.http.PATCH
import retrofit2.http.POST
import retrofit2.http.PUT
import retrofit2.http.Path
import retrofit2.http.Query
import retrofit2.http.QueryMap

/**
 * Retrofit definition of docs/API.md. Paths are relative; [ApiClient] rewrites the placeholder
 * host to the currently selected server and adds `Authorization: Bearer`.
 */
interface SkjoldApi {
    // --- system / auth
    @GET("api/system/info")
    suspend fun systemInfo(): SystemInfo

    @POST("api/setup")
    suspend fun setup(@Body body: SetupRequest): AuthResponse

    @POST("api/auth/login")
    suspend fun login(@Body body: LoginRequest): AuthResponse

    @POST("api/auth/logout")
    suspend fun logout()

    // --- passwordless sign-in (v2)
    @POST("api/auth/device/start")
    suspend fun deviceStart(@Body body: DeviceStartRequest): DeviceStartResponse

    @GET("api/auth/device/poll")
    suspend fun devicePoll(@Query("pollToken") pollToken: String): DevicePollResponse

    @GET("api/auth/device/{code}")
    suspend fun deviceInfo(@Path("code") code: String): DeviceLinkInfo

    @POST("api/auth/device/{code}/approve")
    suspend fun deviceApprove(@Path("code") code: String): Response<Unit>

    @POST("api/auth/device/{code}/deny")
    suspend fun deviceDeny(@Path("code") code: String): Response<Unit>

    @POST("api/auth/exchange")
    suspend fun exchange(@Body body: ExchangeRequest): AuthResponse

    /** `/api/me` with an explicit token (used right after a code sign-in, before the session stores it). */
    @GET("api/me")
    suspend fun meWithToken(@Header("Authorization") authorization: String): User

    @GET("api/me")
    suspend fun me(): User

    /** Partial `Preferences` object. */
    @PATCH("api/me/preferences")
    suspend fun updatePreferences(@Body body: JsonObject): User

    @POST("api/me/password")
    suspend fun changePassword(@Body body: ChangePasswordRequest)

    @GET("api/devices")
    suspend fun devices(): List<Device>

    @GET("api/qualities")
    suspend fun qualities(): List<Quality>

    // --- browsing
    @GET("api/home")
    suspend fun home(): HomeResponse

    @GET("api/libraries")
    suspend fun libraries(): List<Library>

    @GET("api/items")
    suspend fun items(@QueryMap query: Map<String, String>): ItemsPage

    @GET("api/items/{id}")
    suspend fun item(@Path("id") id: String): ItemDetail

    @GET("api/items/{id}/children")
    suspend fun children(@Path("id") id: String): List<ItemSummary>

    @GET("api/items/{id}/similar")
    suspend fun similar(@Path("id") id: String): List<ItemSummary>

    @GET("api/genres")
    suspend fun genres(@Query("type") type: String): List<Genre>

    @GET("api/search")
    suspend fun search(@Query("q") query: String): SearchResults

    @GET("api/people/{id}")
    suspend fun person(@Path("id") id: String): PersonDetail

    @POST("api/items/{id}/played")
    suspend fun markPlayed(@Path("id") id: String): UserData

    @DELETE("api/items/{id}/played")
    suspend fun markUnplayed(@Path("id") id: String): UserData

    @POST("api/items/{id}/favorite")
    suspend fun addFavorite(@Path("id") id: String): UserData

    @DELETE("api/items/{id}/favorite")
    suspend fun removeFavorite(@Path("id") id: String): UserData

    // --- admin: metadata
    @GET("api/items/{id}/identify")
    suspend fun identifySearch(
        @Path("id") id: String,
        @Query("q") query: String?,
        @Query("year") year: Int?,
    ): List<IdentifyResult>

    @POST("api/items/{id}/identify")
    suspend fun identify(@Path("id") id: String, @Body body: IdentifyRequest): ItemDetail

    @POST("api/items/{id}/refresh")
    suspend fun refresh(@Path("id") id: String): ItemDetail

    // --- playback
    @POST("api/items/{id}/playback")
    suspend fun playback(@Path("id") id: String, @Body body: JsonObject): PlaybackInfo

    @POST("api/playback/progress")
    suspend fun progress(@Body body: ProgressReport)

    @DELETE("api/hls/{sessionId}")
    suspend fun stopHls(@Path("sessionId") sessionId: String)

    // --- segments
    @GET("api/items/{id}/segments")
    suspend fun segments(@Path("id") id: String): List<MediaSegment>

    @PUT("api/items/{id}/segments")
    suspend fun putSegments(@Path("id") id: String, @Body body: SegmentsUpdate)

    @POST("api/items/{id}/detect-segments")
    suspend fun detectSegments(@Path("id") id: String): TaskRef

    // --- subtitles
    @GET("api/items/{id}/subtitles/search")
    suspend fun searchSubtitles(@Path("id") id: String, @Query("language") languages: String?): List<SubtitleSearchResult>

    @POST("api/items/{id}/subtitles/download")
    suspend fun downloadSubtitle(@Path("id") id: String, @Body body: SubtitleDownloadRequest): SubtitleTrack

    // --- downloads
    /** Returns a single `DownloadJob` or an array (season/show). */
    @POST("api/downloads")
    suspend fun createDownload(@Body body: DownloadRequest): JsonElement

    @GET("api/downloads")
    suspend fun downloads(): List<DownloadJob>

    @GET("api/downloads/{id}")
    suspend fun download(@Path("id") id: String): DownloadJob

    @DELETE("api/downloads/{id}")
    suspend fun deleteDownload(@Path("id") id: String)

    // --- calendar (docs/API.md + docs/ARR.md §2)
    @GET("api/calendar")
    suspend fun calendar(
        @Query("from") from: String,
        @Query("to") to: String,
        @Query("scope") scope: String,
    ): CalendarResponse

    // --- Sonarr / Radarr through Skjold (docs/ARR.md)
    @GET("api/arr/search")
    suspend fun arrSearch(@Query("q") query: String, @Query("type") type: String): ArrSearchResults

    @GET("api/arr/show/{tvdbId}")
    suspend fun arrShow(@Path("tvdbId") tvdbId: Long): ArrShowDetail

    /** `{kind:'movie', tmdbId}` · `{kind:'show', tvdbId, seasons}` · `{kind:'episodes', tvdbId, episodes}`. */
    @POST("api/arr/requests")
    suspend fun createArrRequest(@Body body: JsonObject): JsonElement

    /** `mine=1` → own requests; admins without it get everyone's. */
    @GET("api/arr/requests")
    suspend fun arrRequests(@Query("mine") mine: Int?): JsonElement

    @POST("api/arr/requests/{id}/approve")
    suspend fun approveArrRequest(@Path("id") id: String): Response<Unit>

    @POST("api/arr/requests/{id}/decline")
    suspend fun declineArrRequest(@Path("id") id: String): Response<Unit>

    @DELETE("api/arr/requests/{id}")
    suspend fun deleteArrRequest(@Path("id") id: String): Response<Unit>

    @GET("api/arr/queue")
    suspend fun arrQueue(): List<ArrQueueItem>

    @DELETE("api/arr/queue/{kind}/{id}")
    suspend fun deleteArrQueueItem(@Path("kind") kind: String, @Path("id") id: String): Response<Unit>

    // --- household profiles (docs/PROFILES.md)
    @GET("api/profiles")
    suspend fun profiles(): List<Profile>

    /** New token for this device; the old one becomes invalid. Wrong PIN → `401 { error: "pin" }`. */
    @POST("api/profiles/{id}/switch")
    suspend fun switchProfile(@Path("id") id: String, @Body body: ProfileSwitchRequest): AuthResponse

    @POST("api/profiles")
    suspend fun createProfile(@Body body: CreateProfileRequest): Profile

    @PATCH("api/profiles/{id}")
    suspend fun updateProfile(@Path("id") id: String, @Body body: JsonObject): Profile

    @DELETE("api/profiles/{id}")
    suspend fun deleteProfile(@Path("id") id: String): Response<Unit>

    @PATCH("api/me/device")
    suspend fun setHouseholdDevice(@Body body: HouseholdDeviceRequest): Response<Unit>
}
