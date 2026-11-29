package no.skjold.app.screens.auth

import android.content.Intent
import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Key
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.QrCode
import androidx.compose.material.icons.rounded.Shield
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.auth.DeviceCode
import no.skjold.core.auth.DeviceLoginState
import no.skjold.core.model.SystemInfo

private const val MODE_PASSWORD = "password"
private const val MODE_CODE = "code"

/**
 * Sign-in (CLAUDE.md rule 3 template): password form with «Logg inn med kode» and – when the server offers them –
 * «Logg inn med passkey» / «Logg inn med Skjold» (Chrome Custom Tab → `skjold://auth?code=…` → /api/auth/exchange).
 */
@Composable
fun LoginScreen(navigator: Navigator) {
    val graph = Skjold.graph
    val context = LocalContext.current
    val session = graph.session.current
    val scope = rememberCoroutineScope()
    var info by remember { mutableStateOf<SystemInfo?>(null) }
    var mode by rememberSaveable { mutableStateOf(MODE_PASSWORD) }
    var username by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var showPassword by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var altError by remember { mutableStateOf<String?>(null) }

    val enterUsername = stringResource(R.string.enter_username)
    val enterPassword = stringResource(R.string.enter_password)
    val browserFailed = stringResource(R.string.browser_open_failed)
    val browserNoCode = stringResource(R.string.browser_no_code)

    LaunchedEffect(Unit) { info = runCatching { graph.repo.systemInfo() }.getOrNull() }

    // Passkey / Skjold-ID sign-in came back through the skjold://auth intent filter.
    LaunchedEffect(Unit) {
        graph.deepLinks.authResult.filterNotNull().collect { callback ->
            graph.deepLinks.consumeAuthResult()
            val code = callback.code
            if (code == null) {
                altError = callback.error?.let { if (it.contains(' ')) it else context.getString(R.string.browser_error, it) }
                    ?: browserNoCode
                return@collect
            }
            busy = true
            try {
                graph.repo.exchange(code)
                navigator.toHome()
            } catch (e: Throwable) {
                altError = e.userMessage()
            } finally {
                busy = false
            }
        }
    }

    fun login() {
        if (busy) return
        if (username.isBlank() || password.isEmpty()) {
            error = if (username.isBlank()) enterUsername else enterPassword
            return
        }
        busy = true
        error = null
        scope.launch {
            try {
                graph.repo.login(username, password)
                navigator.toHome()
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                busy = false
            }
        }
    }

    fun openBrowser(method: String) {
        altError = null
        val url = graph.repo.webSignInUrl(method) ?: return
        val uri = Uri.parse(url)
        val opened = runCatching {
            CustomTabsIntent.Builder().setShowTitle(true).build().launchUrl(context, uri)
        }.isSuccess || runCatching {
            context.startActivity(Intent(Intent.ACTION_VIEW, uri))
        }.isSuccess
        if (!opened) altError = browserFailed
    }

    val serverName = info?.name ?: session.serverName ?: stringResource(R.string.app_name)
    val auth = info?.auth
    val showCode = auth?.deviceLogin == true
    val showPasskey = auth?.passkeys == true
    val showSkjold = auth?.skjoldId?.enabled == true

    OnboardingScaffold(
        warm = true,
        top = {
            Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                OnboardingBackButton(stringResource(R.string.back)) {
                    if (mode == MODE_CODE) mode = MODE_PASSWORD else navigator.toConnect()
                }
                Spacer(Modifier.weight(1f))
                OnboardingServerChip(serverName, session.serverUrl, stringResource(R.string.change_server)) { navigator.toConnect() }
            }
        },
    ) {
        if (mode == MODE_CODE && showCode) {
            CodeLoginPanel(
                onUsePassword = { mode = MODE_PASSWORD },
                onSignedIn = { navigator.toHome() },
            )
        } else {
            OnboardingTitle(stringResource(R.string.login_title), stringResource(R.string.login_subtitle))
            OnboardingFieldBox(isError = error != null) {
                OnboardingFieldRow(
                    icon = Icons.Rounded.Person,
                    value = username,
                    onValueChange = {
                        username = it
                        error = null
                    },
                    placeholder = stringResource(R.string.username),
                )
                OnboardingFieldDivider()
                OnboardingFieldRow(
                    icon = Icons.Rounded.Lock,
                    value = password,
                    onValueChange = {
                        password = it
                        error = null
                    },
                    placeholder = stringResource(R.string.password),
                    password = !showPassword,
                    imeAction = ImeAction.Go,
                    onDone = { login() },
                    trailing = {
                        Box(
                            Modifier
                                .size(44.dp)
                                .clip(CircleShape)
                                .clickable { showPassword = !showPassword },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                if (showPassword) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility,
                                contentDescription = stringResource(if (showPassword) R.string.hide_password else R.string.show_password),
                                tint = OnboardingPalette.secondary,
                            )
                        }
                    },
                )
            }
            error?.let { OnboardingErrorRow(it) }
            OnboardingPrimaryButton(stringResource(R.string.log_in), onClick = { login() }, loading = busy)

            if (showCode || showPasskey || showSkjold) {
                OnboardingOrDivider(stringResource(R.string.or))
                if (showCode) {
                    OnboardingSecondaryButton(stringResource(R.string.login_with_code), Icons.Rounded.QrCode, onClick = {
                        altError = null
                        mode = MODE_CODE
                    })
                }
                if (showPasskey) {
                    OnboardingSecondaryButton(stringResource(R.string.login_with_passkey), Icons.Rounded.Key, onClick = { openBrowser("passkey") })
                }
                if (showSkjold) {
                    OnboardingSecondaryButton(stringResource(R.string.login_with_skjold), Icons.Rounded.Shield, onClick = { openBrowser("skjold") })
                }
                altError?.let { OnboardingErrorRow(it) }
            }

            Text(
                stringResource(R.string.forgot_password),
                color = OnboardingPalette.tertiary,
                fontSize = 15.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
            )
        }
    }
}

/** «Logg inn med kode»: QR + large code, countdown and polling until another device approves. */
@Composable
fun CodeLoginPanel(onUsePassword: () -> Unit, onSignedIn: () -> Unit) {
    val graph = Skjold.graph
    val signedIn by rememberUpdatedState(onSignedIn)
    var attempt by remember { mutableIntStateOf(0) }
    var state by remember { mutableStateOf<DeviceLoginState>(DeviceLoginState.Starting) }
    var waiting by remember { mutableStateOf<DeviceLoginState.Waiting?>(null) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }

    LaunchedEffect(attempt) {
        waiting = null
        graph.repo.deviceLogin().collect {
            state = it
            if (it is DeviceLoginState.Waiting) waiting = it
            if (it is DeviceLoginState.SignedIn) signedIn()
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

    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        OnboardingTitle(stringResource(R.string.code_login_title), stringResource(R.string.code_login_subtitle, address))
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 4.dp)) {
            QrCard(qr, 132.dp, stringResource(R.string.qr_code_description))
            Spacer(Modifier.width(20.dp))
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(stringResource(R.string.your_code), color = OnboardingPalette.tertiary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                val dimmed = current is DeviceLoginState.Expired || current is DeviceLoginState.Denied
                Text(
                    waiting?.displayCode ?: "–––-–––",
                    color = if (dimmed) OnboardingPalette.tertiary else Color.White,
                    fontSize = 30.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.ExtraBold,
                    letterSpacing = 2.sp,
                    maxLines = 1,
                )
                val w = waiting
                if (current is DeviceLoginState.Waiting && w != null) {
                    Text(
                        stringResource(R.string.code_expires_in, formatCountdown(w.expiresAtMillis - now)),
                        color = OnboardingPalette.secondary,
                        fontSize = 15.sp,
                    )
                }
            }
        }

        when (current) {
            DeviceLoginState.Starting -> StatusRow(stringResource(R.string.code_fetching))
            is DeviceLoginState.Waiting -> StatusRow(stringResource(R.string.code_waiting))
            DeviceLoginState.Approving, is DeviceLoginState.SignedIn -> StatusRow(stringResource(R.string.code_approved))
            DeviceLoginState.Expired -> OnboardingErrorRow(stringResource(R.string.code_expired))
            DeviceLoginState.Denied -> OnboardingErrorRow(stringResource(R.string.code_denied))
            is DeviceLoginState.Failed -> OnboardingErrorRow(current.message)
        }

        if (current is DeviceLoginState.Expired || current is DeviceLoginState.Denied || current is DeviceLoginState.Failed) {
            OnboardingPrimaryButton(stringResource(R.string.new_code), onClick = { attempt++ })
        }
        OnboardingSecondaryButton(stringResource(R.string.login_with_password), Icons.Rounded.Key, onClick = onUsePassword)
    }
}

@Composable
private fun StatusRow(text: String) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(horizontal = 6.dp)) {
        CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(10.dp))
        Text(text, color = OnboardingPalette.secondary, fontSize = 16.sp, fontWeight = FontWeight.Medium)
    }
}
