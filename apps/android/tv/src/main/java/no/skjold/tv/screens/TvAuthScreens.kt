package no.skjold.tv.screens

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.QrCode
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.auth.DeviceCode
import no.skjold.core.auth.DeviceLoginState
import no.skjold.core.model.SystemInfo
import no.skjold.tv.R
import no.skjold.tv.TvNavigator
import no.skjold.tv.ui.TvButton
import no.skjold.tv.ui.TvColors
import no.skjold.tv.ui.TvTextField

@Composable
private fun TvAuthLayout(title: String, subtitle: String?, error: String?, content: @Composable ColumnScope.() -> Unit) {
    Row(
        Modifier
            .fillMaxSize()
            .tvOnboardingGlow(warm = true)
            .padding(horizontal = 80.dp, vertical = 48.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Image(painterResource(R.drawable.ic_skjold_logo), null, modifier = Modifier.size(96.dp))
            Text(title, style = MaterialTheme.typography.displaySmall, color = TvColors.label)
            if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodyLarge, color = TvColors.secondaryLabel)
            if (error != null) Text(error, style = MaterialTheme.typography.bodyLarge, color = androidx.compose.ui.graphics.Color(0xFFFF6961))
        }
        Spacer(Modifier.width(48.dp))
        Column(
            Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            content = content,
        )
    }
}

@Composable
fun TvConnectScreen(navigator: TvNavigator) {
    val graph = Skjold.graph
    val scope = rememberCoroutineScope()
    var address by remember { mutableStateOf(graph.session.current.serverUrl.orEmpty()) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }

    fun connect() {
        if (address.isBlank() || busy) return
        busy = true
        error = null
        scope.launch {
            try {
                val (_, info) = graph.repo.connect(address)
                if (info.setupRequired) navigator.toSetup() else navigator.toLoginFromConnect()
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                busy = false
            }
        }
    }

    TvAuthLayout(stringResource(R.string.app_name), stringResource(R.string.connect_subtitle), error) {
        TvTextField(
            address, { address = it }, stringResource(R.string.server_address),
            keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go, onDone = { connect() },
            modifier = Modifier.focusRequester(focus),
        )
        Text(stringResource(R.string.connect_help), style = MaterialTheme.typography.bodySmall, color = TvColors.secondaryLabel)
        TvButton(if (busy) stringResource(R.string.connecting) else stringResource(R.string.connect), onClick = { connect() }, accent = true)
    }
}

/**
 * Sign-in on TV: «Logg inn med kode» is the primary path (typing a password with a remote is painful) when the server
 * supports it; the password form is the secondary option.
 */
@Composable
fun TvLoginScreen(navigator: TvNavigator) {
    val graph = Skjold.graph
    var info by remember { mutableStateOf<SystemInfo?>(null) }
    var loaded by remember { mutableStateOf(false) }
    var usePassword by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        info = runCatching { graph.repo.systemInfo() }.getOrNull()
        loaded = true
    }
    val supportsCode = info?.auth?.deviceLogin == true
    when {
        !loaded -> TvAuthLayout(graph.session.current.serverName ?: stringResource(R.string.app_name), graph.session.current.serverUrl, null) {}
        supportsCode && !usePassword -> TvCodeLogin(navigator, onUsePassword = { usePassword = true })
        else -> TvPasswordLogin(navigator, onUseCode = if (supportsCode) ({ usePassword = false }) else null)
    }
}

@Composable
private fun TvPasswordLogin(navigator: TvNavigator, onUseCode: (() -> Unit)?) {
    val graph = Skjold.graph
    val session = graph.session.current
    val scope = rememberCoroutineScope()
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }

    fun login() {
        if (username.isBlank() || password.isEmpty() || busy) return
        busy = true
        error = null
        scope.launch {
            try {
                graph.repo.login(username, password)
                navigator.afterSignIn()
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                busy = false
            }
        }
    }

    TvAuthLayout(session.serverName ?: stringResource(R.string.app_name), session.serverUrl, error) {
        TvTextField(username, { username = it }, stringResource(R.string.username), modifier = Modifier.focusRequester(focus))
        TvTextField(password, { password = it }, stringResource(R.string.password), password = true, imeAction = ImeAction.Done, onDone = { login() })
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            TvButton(if (busy) stringResource(R.string.logging_in) else stringResource(R.string.log_in), onClick = { login() }, accent = true)
            if (onUseCode != null) {
                TvButton(stringResource(R.string.login_with_code), onClick = onUseCode, icon = Icons.Rounded.QrCode)
            }
            TvButton(stringResource(R.string.change_server), onClick = { navigator.toConnect() })
        }
        Text(stringResource(R.string.forgot_password), style = MaterialTheme.typography.bodySmall, color = TvColors.secondaryLabel)
    }
}

/** QR + large code on the right, title / status on the left; polls until a signed-in device approves. */
@Composable
private fun TvCodeLogin(navigator: TvNavigator, onUsePassword: () -> Unit) {
    val graph = Skjold.graph
    var attempt by remember { mutableIntStateOf(0) }
    var state by remember { mutableStateOf<DeviceLoginState>(DeviceLoginState.Starting) }
    var waiting by remember { mutableStateOf<DeviceLoginState.Waiting?>(null) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    val focus = remember { FocusRequester() }

    LaunchedEffect(attempt) {
        waiting = null
        graph.repo.deviceLogin().collect {
            state = it
            if (it is DeviceLoginState.Waiting) waiting = it
            if (it is DeviceLoginState.SignedIn) navigator.afterSignIn()
        }
    }
    LaunchedEffect(state) {
        while (state is DeviceLoginState.Waiting) {
            now = System.currentTimeMillis()
            delay(1000)
        }
    }
    val qr = remember(waiting?.qrUrl) { waiting?.qrUrl?.let { DeviceCode.qrBitmap(it) } }
    val address = waiting?.linkAddress ?: DeviceCode.linkAddress("", graph.session.current.serverUrl)
    val current = state
    val error = when (current) {
        DeviceLoginState.Expired -> stringResource(R.string.code_expired)
        DeviceLoginState.Denied -> stringResource(R.string.code_denied)
        is DeviceLoginState.Failed -> current.message
        else -> null
    }
    val status = when (current) {
        DeviceLoginState.Starting -> stringResource(R.string.code_fetching)
        is DeviceLoginState.Waiting -> stringResource(R.string.code_waiting)
        DeviceLoginState.Approving, is DeviceLoginState.SignedIn -> stringResource(R.string.code_approved)
        else -> null
    }
    val needsNewCode = current is DeviceLoginState.Expired || current is DeviceLoginState.Denied || current is DeviceLoginState.Failed
    LaunchedEffect(needsNewCode) { runCatching { focus.requestFocus() } }

    TvAuthLayout(stringResource(R.string.code_login_title), stringResource(R.string.code_login_subtitle, address), error) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier
                    .size(260.dp)
                    .clip(RoundedCornerShape(30.dp))
                    .background(Color.White)
                    .padding(16.dp),
                contentAlignment = Alignment.Center,
            ) {
                if (qr != null) {
                    Image(
                        bitmap = qr.asImageBitmap(),
                        contentDescription = stringResource(R.string.qr_code_description),
                        filterQuality = FilterQuality.None,
                        contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
            }
            Spacer(Modifier.width(32.dp))
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.your_code), style = MaterialTheme.typography.titleSmall, color = TvColors.secondaryLabel)
                Text(
                    waiting?.displayCode ?: "–––-–––",
                    color = if (needsNewCode) TvColors.secondaryLabel else TvColors.label,
                    fontSize = 56.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.ExtraBold,
                    letterSpacing = 3.sp,
                    maxLines = 1,
                )
                val w = waiting
                if (current is DeviceLoginState.Waiting && w != null) {
                    Text(
                        stringResource(R.string.code_expires_in, formatTvCountdown(w.expiresAtMillis - now)),
                        style = MaterialTheme.typography.bodyLarge,
                        color = TvColors.secondaryLabel,
                    )
                }
                if (status != null) {
                    Text(status, style = MaterialTheme.typography.bodyLarge, color = TvColors.label)
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            if (needsNewCode) {
                TvButton(stringResource(R.string.new_code), onClick = { attempt++ }, accent = true, modifier = Modifier.focusRequester(focus))
                TvButton(stringResource(R.string.login_with_password), onClick = onUsePassword)
            } else {
                TvButton(stringResource(R.string.login_with_password), onClick = onUsePassword, modifier = Modifier.focusRequester(focus))
            }
            TvButton(stringResource(R.string.change_server), onClick = { navigator.toConnect() })
        }
    }
}

private fun formatTvCountdown(millis: Long): String {
    val total = (millis.coerceAtLeast(0) / 1000).toInt()
    return "%d:%02d".format(total / 60, total % 60)
}

/** Shared onboarding glow (CLAUDE.md rule 3): black, indigo from the left, Skjold amber from the right. */
internal fun Modifier.tvOnboardingGlow(warm: Boolean): Modifier = this
    .background(Color.Black)
    .drawBehind {
        val m = maxOf(size.width, size.height)
        drawRect(
            Brush.radialGradient(
                listOf(Color(0xFF1C339E).copy(alpha = 0.9f), Color.Transparent),
                center = Offset(-0.05f * size.width, 0.08f * size.height),
                radius = m * 0.55f,
            ),
        )
        drawRect(
            Brush.radialGradient(
                listOf(Color(0xFFDB7A0D).copy(alpha = if (warm) 0.5f else 0.4f), Color.Transparent),
                center = Offset(1.05f * size.width, 0f),
                radius = m * 0.5f,
            ),
        )
        drawRect(Brush.verticalGradient(0f to Color.Transparent, 0.3f to Color.Transparent, 0.85f to Color.Black.copy(alpha = 0.85f)))
    }

@Composable
fun TvSetupScreen(navigator: TvNavigator) {
    val graph = Skjold.graph
    val scope = rememberCoroutineScope()
    var serverName by remember { mutableStateOf("Skjold") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var tmdb by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun submit() {
        if (busy || username.isBlank() || password.length < 4) return
        busy = true
        scope.launch {
            try {
                graph.repo.setup(username, password, serverName, tmdb)
                navigator.afterSignIn()
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                busy = false
            }
        }
    }

    TvAuthLayout(stringResource(R.string.setup_title), stringResource(R.string.setup_subtitle), error) {
        TvTextField(serverName, { serverName = it }, stringResource(R.string.server_name))
        TvTextField(username, { username = it }, stringResource(R.string.username))
        TvTextField(password, { password = it }, stringResource(R.string.password), password = true)
        TvTextField(tmdb, { tmdb = it }, stringResource(R.string.tmdb_key_optional), imeAction = ImeAction.Done, onDone = { submit() })
        Spacer(Modifier.height(4.dp))
        Box(Modifier.fillMaxWidth()) {
            TvButton(stringResource(R.string.create_account), onClick = { submit() }, accent = true)
        }
    }
}
