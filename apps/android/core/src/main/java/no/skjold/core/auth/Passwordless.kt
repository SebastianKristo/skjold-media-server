package no.skjold.core.auth

import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import no.skjold.core.model.User
import java.time.Instant
import java.time.OffsetDateTime

// «Innlogging uten passord (v2)» in docs/API.md – shared by the phone and TV apps.

/** State of «Logg inn med kode» on the new device (see [no.skjold.core.repo.SkjoldRepository.deviceLogin]). */
sealed interface DeviceLoginState {
    data object Starting : DeviceLoginState

    data class Waiting(
        val code: String,
        val displayCode: String,
        val qrUrl: String,
        /** "media.eksempel.no/link" – what to open on the approving device. */
        val linkAddress: String,
        val expiresAtMillis: Long,
    ) : DeviceLoginState

    data object Approving : DeviceLoginState
    data class SignedIn(val user: User) : DeviceLoginState
    data object Expired : DeviceLoginState
    data object Denied : DeviceLoginState
    data class Failed(val message: String) : DeviceLoginState
}

object DeviceCode {
    private const val ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"

    /** "k7q-4mx" → "K7Q4MX". */
    fun normalize(input: String): String = input.uppercase().filter { it.isLetterOrDigit() }

    /** "K7Q4MX" → "K7Q-4MX". */
    fun display(code: String): String {
        val clean = normalize(code)
        return if (clean.length == 6) clean.substring(0, 3) + "-" + clean.substring(3) else clean
    }

    fun isValid(code: String): Boolean {
        val clean = normalize(code)
        return clean.length == 6 && clean.all { it in ALPHABET }
    }

    /** A scanned / pasted payload: `…/link?code=…`, `skjold://link?code=…` or the bare code. */
    fun extract(payload: String): String? {
        val text = payload.trim()
        if (text.contains("://") || text.contains("?")) {
            val value = runCatching { Uri.parse(text).getQueryParameter("code") }.getOrNull()
            if (!value.isNullOrBlank()) return normalize(value)
        }
        val code = normalize(text)
        return code.takeIf { isValid(it) }
    }

    /** "https://media.eksempel.no/link?code=…" → "media.eksempel.no/link". */
    fun linkAddress(qrUrl: String, fallbackServer: String?): String {
        val uri = runCatching { Uri.parse(qrUrl) }.getOrNull()
        val host = uri?.host
        if (uri != null && !host.isNullOrBlank()) {
            val port = uri.port.takeIf { it > 0 }?.let { ":$it" }.orEmpty()
            val path = uri.path?.takeIf { it.isNotBlank() } ?: "/link"
            return host + port + path
        }
        val server = fallbackServer?.substringAfter("://")?.trimEnd('/') ?: "skjold-adressen"
        return "$server/link"
    }

    /** ISO 8601 string or epoch seconds / milliseconds → epoch millis. */
    fun parseExpiry(value: JsonElement?): Long? {
        val primitive = value as? JsonPrimitive ?: return null
        if (!primitive.isString) {
            val number = primitive.doubleOrNull ?: return null
            return if (number > 1e11) number.toLong() else (number * 1000).toLong()
        }
        val text = primitive.content
        return runCatching { Instant.parse(text).toEpochMilli() }.getOrNull()
            ?: runCatching { OffsetDateTime.parse(text).toInstant().toEpochMilli() }.getOrNull()
            ?: text.toDoubleOrNull()?.let { if (it > 1e11) it.toLong() else (it * 1000).toLong() }
    }

    /**
     * QR code as a bitmap with one pixel per module (black on white). Draw it scaled up with
     * `FilterQuality.None` so the edges stay crisp.
     */
    fun qrBitmap(text: String, foreground: Int = Color.BLACK, background: Int = Color.WHITE): Bitmap? = runCatching {
        val hints = mapOf<EncodeHintType, Any>(
            EncodeHintType.MARGIN to 1,
            EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M,
            EncodeHintType.CHARACTER_SET to "UTF-8",
        )
        val matrix = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, hints)
        val w = matrix.width
        val h = matrix.height
        val pixels = IntArray(w * h) { i -> if (matrix.get(i % w, i / w)) foreground else background }
        Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888)
    }.getOrNull()
}

/**
 * `skjold://auth?code=…` (Custom Tab sign-in came back) and `skjold://link?code=…` («Koble til en enhet»).
 * The activity feeds intents in; screens observe and consume.
 */
class DeepLinks {
    private val _linkCode = MutableStateFlow<String?>(null)
    /** Non-null when a link request is pending; "" means «open without a code». */
    val linkCode: StateFlow<String?> = _linkCode.asStateFlow()

    private val _authResult = MutableStateFlow<AuthCallback?>(null)
    val authResult: StateFlow<AuthCallback?> = _authResult.asStateFlow()

    data class AuthCallback(val code: String?, val error: String?)

    /** Returns true when the URI was one of ours. */
    fun handle(uri: Uri?): Boolean {
        if (uri == null) return false
        val code = uri.getQueryParameter("code")
        val target = if (uri.scheme.equals("skjold", ignoreCase = true)) uri.host else uri.lastPathSegment
        return when (target?.lowercase()) {
            "link" -> {
                _linkCode.value = code?.let { DeviceCode.normalize(it) } ?: ""
                true
            }
            "auth" -> {
                _authResult.value = AuthCallback(code?.takeIf { it.isNotBlank() }, uri.getQueryParameter("error"))
                true
            }
            else -> false
        }
    }

    fun requestLink(code: String? = null) {
        _linkCode.value = code?.let { DeviceCode.normalize(it) } ?: ""
    }

    fun consumeLinkCode(): String? = _linkCode.value.also { _linkCode.value = null }
    fun consumeAuthResult(): AuthCallback? = _authResult.value.also { _authResult.value = null }
}
