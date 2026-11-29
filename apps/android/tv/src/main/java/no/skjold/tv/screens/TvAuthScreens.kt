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
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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
import kotlinx.coroutines.launch
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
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
            .background(Brush.horizontalGradient(listOf(TvColors.accent.copy(alpha = 0.16f), TvColors.background, TvColors.background)))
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

@Composable
fun TvLoginScreen(navigator: TvNavigator) {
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
                navigator.toMain()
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
            TvButton(stringResource(R.string.change_server), onClick = { navigator.toConnect() })
        }
    }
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
                navigator.toMain()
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
