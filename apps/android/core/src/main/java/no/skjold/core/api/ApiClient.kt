package no.skjold.core.api

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import no.skjold.core.model.SystemInfo
import no.skjold.core.session.SessionStore
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import retrofit2.HttpException
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory
import java.io.IOException
import java.util.concurrent.TimeUnit

val SkjoldJson: Json = Json {
    ignoreUnknownKeys = true
    coerceInputValues = true
    explicitNulls = false
    encodeDefaults = true
    isLenient = true
}

class ApiClient(private val session: SessionStore, userAgent: String) {

    /** Shared by Retrofit, Coil, Media3 (OkHttpDataSource) and the download worker. */
    val okHttp: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .addInterceptor(ServerInterceptor(session, userAgent))
        .build()

    val api: SkjoldApi = Retrofit.Builder()
        .baseUrl("http://$PLACEHOLDER_HOST/")
        .client(okHttp)
        .addConverterFactory(SkjoldJson.asConverterFactory("application/json".toMediaType()))
        .build()
        .create(SkjoldApi::class.java)

    /** Checks a candidate server address before it is stored. */
    suspend fun probe(baseUrl: String): SystemInfo = withContext(Dispatchers.IO) {
        val url = baseUrl.trimEnd('/') + "/api/system/info"
        val client = okHttp.newBuilder()
            .connectTimeout(5, TimeUnit.SECONDS)
            .callTimeout(8, TimeUnit.SECONDS)
            .build()
        client.newCall(Request.Builder().url(url).build()).execute().use { resp ->
            if (!resp.isSuccessful) throw IOException("HTTP ${resp.code}")
            val body = resp.body?.string() ?: throw IOException("Tomt svar")
            SkjoldJson.decodeFromString(SystemInfo.serializer(), body)
        }
    }

    companion object {
        const val PLACEHOLDER_HOST = "skjold.invalid"
    }
}

private class ServerInterceptor(
    private val session: SessionStore,
    private val userAgent: String,
) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        var request = chain.request()
        val current = session.current
        val base: HttpUrl? = current.serverUrl?.toHttpUrlOrNull()

        if (request.url.host == ApiClient.PLACEHOLDER_HOST) {
            if (base == null) throw IOException("Ingen server er valgt")
            val prefix = base.encodedPath.trimEnd('/')
            val newUrl = base.newBuilder()
                .encodedPath(prefix + request.url.encodedPath)
                .encodedQuery(request.url.encodedQuery)
                .build()
            request = request.newBuilder().url(newUrl).build()
        }

        val builder = request.newBuilder()
        if (request.header("User-Agent") == null) builder.header("User-Agent", userAgent)
        val token = current.token
        if (token != null && base != null && request.header("Authorization") == null &&
            request.url.host == base.host && request.url.port == base.port
        ) {
            builder.header("Authorization", "Bearer $token")
        }
        val response = chain.proceed(builder.build())
        // A wrong profile PIN (`POST /api/profiles/:id/switch` → 401 { error: "pin" }) or a non-household device asking
        // for `/api/profiles` must not sign the device out – nor may a request that still carried the token of the
        // profile we just switched away from (the server invalidates it on switch).
        val path = request.url.encodedPath
        if (response.code == 401 && token != null && token == session.current.token && base != null && request.url.host == base.host &&
            !path.endsWith("/auth/login") && !path.contains("/api/profiles")
        ) {
            session.notifyUnauthorized()
        }
        return response
    }
}

/** Human readable (Norwegian) error message for UI. */
fun Throwable.userMessage(): String = when (this) {
    is HttpException -> {
        val body = runCatching { response()?.errorBody()?.string() }.getOrNull()
        val serverMessage = body?.let {
            runCatching {
                val obj = SkjoldJson.parseToJsonElement(it).jsonObject
                (obj["error"] ?: obj["message"])?.jsonPrimitive?.content
            }.getOrNull()
        }
        when {
            serverMessage != null -> serverMessage
            code() == 401 -> "Feil brukernavn eller passord"
            code() == 403 -> "Du har ikke tilgang til dette"
            code() == 404 -> "Fant ikke innholdet"
            else -> "Serverfeil (${code()})"
        }
    }
    is IOException -> "Kunne ikke nå serveren. Sjekk nettverket."
    else -> message ?: "Noe gikk galt"
}

fun Throwable.isNetworkError(): Boolean = this is IOException
