package no.skjold.app.screens.auth

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.ui.components.AccentButton
import no.skjold.app.ui.components.GlassSurface
import no.skjold.app.ui.components.SkjoldTextField
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage

/** Common centred card layout used by connect / login / setup. */
@Composable
private fun AuthScaffold(title: String, subtitle: String?, content: @Composable ColumnScope.() -> Unit) {
    val c = Skj.colors
    Box(
        Modifier
            .fillMaxSize()
            .background(
                Brush.radialGradient(
                    listOf(c.accent.copy(alpha = 0.18f), c.background),
                    radius = 1400f,
                ),
            )
            .systemBarsPadding()
            .imePadding(),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier
                .widthIn(max = 460.dp)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Image(painterResource(R.drawable.ic_skjold_logo), contentDescription = null, modifier = Modifier.size(84.dp))
            Spacer(Modifier.height(16.dp))
            Text(title, style = MaterialTheme.typography.headlineLarge, color = c.label, textAlign = TextAlign.Center)
            if (subtitle != null) {
                Spacer(Modifier.height(6.dp))
                Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = c.secondaryLabel, textAlign = TextAlign.Center)
            }
            Spacer(Modifier.height(28.dp))
            GlassSurface(Modifier.fillMaxWidth(), shape = MaterialTheme.shapes.large) {
                Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) { content() }
            }
        }
    }
}

@Composable
private fun ErrorText(error: String?) {
    if (error != null) Text(error, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
}

@Composable
private fun BusyButton(text: String, busy: Boolean, enabled: Boolean, onClick: () -> Unit) {
    if (busy) {
        Box(Modifier.fillMaxWidth().height(50.dp), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = Skj.colors.accent, modifier = Modifier.size(28.dp), strokeWidth = 3.dp)
        }
    } else {
        AccentButton(text, onClick = onClick, enabled = enabled, modifier = Modifier.fillMaxWidth())
    }
}

@Composable
fun ConnectScreen(navigator: Navigator) {
    val graph = Skjold.graph
    val scope = rememberCoroutineScope()
    var address by rememberSaveable { mutableStateOf(graph.session.current.serverUrl.orEmpty()) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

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

    AuthScaffold(stringResource(R.string.app_name), stringResource(R.string.connect_subtitle)) {
        SkjoldTextField(
            value = address,
            onValueChange = { address = it },
            label = stringResource(R.string.server_address),
            placeholder = stringResource(R.string.server_address_hint),
            keyboardType = KeyboardType.Uri,
            imeAction = ImeAction.Go,
            onDone = { connect() },
        )
        Text(stringResource(R.string.connect_help), style = MaterialTheme.typography.bodySmall, color = Skj.colors.secondaryLabel)
        ErrorText(error)
        BusyButton(stringResource(R.string.connect), busy, address.isNotBlank()) { connect() }
    }
}

@Composable
fun LoginScreen(navigator: Navigator) {
    val graph = Skjold.graph
    val session = graph.session.current
    val scope = rememberCoroutineScope()
    var username by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun login() {
        if (username.isBlank() || password.isEmpty() || busy) return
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

    AuthScaffold(
        title = session.serverName ?: stringResource(R.string.app_name),
        subtitle = session.serverUrl,
    ) {
        SkjoldTextField(username, { username = it }, stringResource(R.string.username))
        SkjoldTextField(
            password, { password = it }, stringResource(R.string.password),
            password = true, imeAction = ImeAction.Done, onDone = { login() },
        )
        ErrorText(error)
        BusyButton(stringResource(R.string.log_in), busy, username.isNotBlank() && password.isNotEmpty()) { login() }
        TextButton(onClick = { navigator.toConnect() }, modifier = Modifier.align(Alignment.CenterHorizontally)) {
            Text(stringResource(R.string.change_server), color = Skj.colors.accent)
        }
    }
}

@Composable
fun SetupScreen(navigator: Navigator) {
    val graph = Skjold.graph
    val scope = rememberCoroutineScope()
    var username by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    var serverName by rememberSaveable { mutableStateOf("Skjold") }
    var tmdbKey by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val mismatch = stringResource(R.string.password_mismatch)

    fun submit() {
        if (busy) return
        if (password != confirm) {
            error = mismatch
            return
        }
        busy = true
        error = null
        scope.launch {
            try {
                graph.repo.setup(username, password, serverName, tmdbKey)
                navigator.toHome()
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                busy = false
            }
        }
    }

    AuthScaffold(stringResource(R.string.setup_title), stringResource(R.string.setup_subtitle)) {
        SkjoldTextField(serverName, { serverName = it }, stringResource(R.string.server_name))
        SkjoldTextField(username, { username = it }, stringResource(R.string.admin_username))
        SkjoldTextField(password, { password = it }, stringResource(R.string.password), password = true)
        SkjoldTextField(confirm, { confirm = it }, stringResource(R.string.confirm_password), password = true)
        SkjoldTextField(
            tmdbKey, { tmdbKey = it }, stringResource(R.string.tmdb_key_optional),
            imeAction = ImeAction.Done, onDone = { submit() },
        )
        Text(stringResource(R.string.tmdb_key_help), style = MaterialTheme.typography.bodySmall, color = Skj.colors.secondaryLabel)
        ErrorText(error)
        BusyButton(
            stringResource(R.string.create_account),
            busy,
            username.isNotBlank() && password.length >= 4 && confirm.isNotEmpty(),
        ) { submit() }
    }
}
