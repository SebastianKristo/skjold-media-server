package no.skjold.app.screens.link

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Laptop
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.PhoneIphone
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.ui.components.AccentButton
import no.skjold.app.ui.components.GlassButton
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.GlassSurface
import no.skjold.app.ui.components.LargeTitle
import no.skjold.app.ui.components.SkjoldTextField
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.auth.DeviceCode
import no.skjold.core.model.DeviceLinkInfo
import retrofit2.HttpException

/**
 * «Koble til en enhet»: type or scan (Google code scanner) the code another device shows under «Logg inn med kode»,
 * see what it is, then «Godkjenn» / «Avvis». Opened from Settings, the Home screen and `skjold://link?code=…`.
 */
@Composable
fun LinkDeviceScreen(initialCode: String?, navigator: Navigator) {
    val graph = Skjold.graph
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var code by rememberSaveable { mutableStateOf(initialCode?.let { DeviceCode.display(it) }.orEmpty()) }
    var lookedUp by rememberSaveable { mutableStateOf("") }
    var info by remember { mutableStateOf<DeviceLinkInfo?>(null) }
    var outcome by remember { mutableStateOf<Boolean?>(null) } // true = approved, false = denied
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    val codeLength = stringResource(R.string.link_code_length)
    val notFound = stringResource(R.string.link_not_found)
    val scanFailed = stringResource(R.string.link_scan_failed)
    val notSkjold = stringResource(R.string.link_not_skjold_code)

    fun lookup() {
        val clean = DeviceCode.normalize(code)
        if (busy) return
        if (clean.length != 6) {
            error = codeLength
            return
        }
        busy = true
        error = null
        scope.launch {
            try {
                info = graph.repo.deviceLinkInfo(clean)
                lookedUp = clean
            } catch (e: HttpException) {
                error = if (e.code() == 404 || e.code() == 410) notFound else e.userMessage()
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                busy = false
            }
        }
    }

    fun decide(approve: Boolean) {
        if (busy || lookedUp.isEmpty()) return
        busy = true
        error = null
        scope.launch {
            try {
                if (approve) graph.repo.approveDevice(lookedUp) else graph.repo.denyDevice(lookedUp)
                outcome = approve
            } catch (e: HttpException) {
                error = if (e.code() == 404 || e.code() == 410) notFound else e.userMessage()
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                busy = false
            }
        }
    }

    fun scan() {
        error = null
        val options = GmsBarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
            .build()
        runCatching {
            GmsBarcodeScanning.getClient(context, options)
                .startScan()
                .addOnSuccessListener { barcode ->
                    val scanned = barcode.rawValue?.let { DeviceCode.extract(it) }
                    if (scanned == null) {
                        error = notSkjold
                    } else {
                        code = DeviceCode.display(scanned)
                        lookup()
                    }
                }
                .addOnFailureListener { error = scanFailed }
        }.onFailure { error = scanFailed }
    }

    fun reset() {
        info = null
        outcome = null
        code = ""
        lookedUp = ""
        error = null
    }

    LaunchedEffect(Unit) {
        if (!initialCode.isNullOrBlank() && info == null) lookup()
    }

    val c = Skj.colors
    Box(Modifier.fillMaxSize()) {
        Column(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
        ) {
            LargeTitle(stringResource(R.string.link_device)) {
                GlassIconButton(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back), onClick = { navigator.back() })
            }
            Column(
                Modifier
                    .padding(horizontal = Skj.gutter)
                    .padding(top = 8.dp, bottom = 32.dp)
                    .widthIn(max = 560.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                val current = info
                val result = outcome
                when {
                    current != null && result != null -> {
                        GlassSurface(Modifier.fillMaxWidth()) {
                            Column(
                                Modifier
                                    .fillMaxWidth()
                                    .padding(24.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Icon(
                                    if (result) Icons.Rounded.CheckCircle else Icons.Rounded.Cancel,
                                    contentDescription = null,
                                    tint = if (result) c.success else MaterialTheme.colorScheme.error,
                                    modifier = Modifier.size(56.dp),
                                )
                                Text(
                                    if (result) stringResource(R.string.link_approved, current.deviceName) else stringResource(R.string.link_denied),
                                    style = MaterialTheme.typography.titleLarge,
                                    color = c.label,
                                    textAlign = TextAlign.Center,
                                )
                                Text(
                                    stringResource(if (result) R.string.link_approved_message else R.string.link_denied_message),
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = c.secondaryLabel,
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                        AccentButton(stringResource(R.string.done), onClick = { navigator.back() }, modifier = Modifier.fillMaxWidth())
                        GlassButton(stringResource(R.string.link_another), onClick = { reset() }, modifier = Modifier.fillMaxWidth())
                    }
                    current != null -> {
                        Text(stringResource(R.string.link_confirm_title), style = MaterialTheme.typography.titleMedium, color = c.label)
                        GlassSurface(Modifier.fillMaxWidth()) {
                            Column {
                                Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Box(
                                        Modifier
                                            .size(52.dp)
                                            .background(c.accent.copy(alpha = 0.16f), CircleShape),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Icon(deviceIcon(current.deviceType), contentDescription = null, tint = c.accent, modifier = Modifier.size(28.dp))
                                    }
                                    Spacer(Modifier.width(14.dp))
                                    Column {
                                        Text(current.deviceName.ifBlank { "–" }, style = MaterialTheme.typography.titleMedium, color = c.label)
                                        val type = deviceTypeLabel(current.deviceType)
                                        if (type.isNotBlank()) Text(type, style = MaterialTheme.typography.bodyMedium, color = c.secondaryLabel)
                                    }
                                }
                                InfoLine(stringResource(R.string.link_code), DeviceCode.display(lookedUp))
                                current.ip?.takeIf { it.isNotBlank() }?.let { InfoLine(stringResource(R.string.link_ip), it) }
                                current.createdAt?.takeIf { it.isNotBlank() }?.let {
                                    InfoLine(stringResource(R.string.link_requested), it.take(16).replace('T', ' '))
                                }
                            }
                        }
                        Text(
                            stringResource(R.string.link_confirm_footer, graph.session.current.user?.username ?: "–"),
                            style = MaterialTheme.typography.bodySmall,
                            color = c.secondaryLabel,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            GlassButton(stringResource(R.string.deny), onClick = { decide(false) }, modifier = Modifier.weight(1f))
                            AccentButton(stringResource(R.string.approve), onClick = { decide(true) }, modifier = Modifier.weight(1f), enabled = !busy)
                        }
                    }
                    else -> {
                        Text(stringResource(R.string.link_device_help), style = MaterialTheme.typography.bodyMedium, color = c.secondaryLabel)
                        SkjoldTextField(
                            value = code,
                            onValueChange = {
                                code = it.uppercase()
                                error = null
                            },
                            label = stringResource(R.string.link_code),
                            placeholder = stringResource(R.string.link_code_hint),
                            keyboardType = KeyboardType.Ascii,
                            imeAction = ImeAction.Go,
                            onDone = { lookup() },
                        )
                        AccentButton(
                            stringResource(R.string.link_continue),
                            onClick = { lookup() },
                            modifier = Modifier.fillMaxWidth(),
                            enabled = !busy && DeviceCode.normalize(code).length == 6,
                        )
                        GlassButton(
                            stringResource(R.string.link_scan),
                            onClick = { scan() },
                            modifier = Modifier.fillMaxWidth(),
                            icon = Icons.Rounded.QrCodeScanner,
                        )
                    }
                }
                error?.let {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.ErrorOutline, contentDescription = null, tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(20.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }
        }
    }
}

@Composable
private fun InfoLine(title: String, value: String) {
    HorizontalDivider(color = Skj.colors.separator, modifier = Modifier.padding(start = 16.dp))
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = MaterialTheme.typography.bodyLarge, color = Skj.colors.label, modifier = Modifier.weight(1f))
        Text(value, style = MaterialTheme.typography.bodyMedium, color = Skj.colors.secondaryLabel, fontFamily = FontFamily.Monospace)
    }
}

private fun deviceIcon(type: String): ImageVector = when (type.lowercase()) {
    "ios" -> Icons.Rounded.PhoneIphone
    "android" -> Icons.Rounded.PhoneAndroid
    "androidtv", "tvos" -> Icons.Rounded.Tv
    "macos" -> Icons.Rounded.Laptop
    "web", "browser" -> Icons.Rounded.Language
    else -> Icons.Rounded.Devices
}

private fun deviceTypeLabel(type: String): String = when (type.lowercase()) {
    "ios" -> "iPhone / iPad"
    "android" -> "Android"
    "androidtv" -> "Android TV"
    "tvos" -> "Apple TV"
    "macos" -> "Mac"
    "web", "browser" -> "Nettleser"
    else -> type
}
