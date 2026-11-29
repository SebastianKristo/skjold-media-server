package no.skjold.app.screens.settings

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import no.skjold.app.AppSettings
import no.skjold.app.BuildConfigInfo
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.screens.detail.ConfirmDialog
import no.skjold.app.screens.detail.SkjoldAlertDialog
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.GlassSurface
import no.skjold.app.ui.components.LargeTitle
import no.skjold.app.ui.components.SkjoldTextField
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.Qualities
import no.skjold.core.model.Device
import no.skjold.core.model.SystemInfo
import no.skjold.core.util.formatBytes
import no.skjold.core.util.languageName

/** Languages offered for subtitles / audio (ISO 639-2/B as used by the server). */
val preferenceLanguages = listOf("nor", "eng", "swe", "dan", "fin", "ger", "fre", "spa", "ita", "jpn", "kor")

private data class Choice(val value: String?, val label: String)

private data class ChoiceRequest(val title: String, val options: List<Choice>, val current: String?, val onPick: (String?) -> Unit)

@Composable
fun SettingsScreen(navigator: Navigator) {
    val graph = Skjold.graph
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val session by graph.session.state.collectAsStateWithLifecycle()
    val theme by AppSettings.theme.collectAsStateWithLifecycle()
    val downloads by graph.downloads.items.collectAsStateWithLifecycle()
    val prefs = session.user?.preferences ?: no.skjold.core.model.UserPreferences()
    val snackbar = remember { SnackbarHostState() }
    var qualities by remember { mutableStateOf(Qualities.defaults) }
    var info by remember { mutableStateOf<SystemInfo?>(null) }
    var choice by remember { mutableStateOf<ChoiceRequest?>(null) }
    var confirmLogout by remember { mutableStateOf(false) }
    var confirmDeleteAll by remember { mutableStateOf(false) }
    var showPassword by remember { mutableStateOf(false) }
    var showDevices by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        qualities = graph.repo.qualities()
        info = runCatching { graph.repo.systemInfo() }.getOrNull()
        graph.repo.refreshUser()
    }

    fun update(key: String, value: Any?) {
        scope.launch {
            try {
                graph.repo.updatePreferences(mapOf(key to value))
            } catch (e: Throwable) {
                snackbar.showSnackbar(e.userMessage())
            }
        }
    }

    val qualityChoices = qualities.map { Choice(it.id, it.label) }
    val none = stringResource(R.string.none)
    val original = stringResource(R.string.original_language)
    val subtitleLangChoices = listOf(Choice(null, none)) + preferenceLanguages.map { Choice(it, languageName(it)) }
    val audioLangChoices = listOf(Choice(null, original)) + preferenceLanguages.map { Choice(it, languageName(it)) }
    val modeChoices = listOf(
        Choice("off", stringResource(R.string.sub_mode_off)),
        Choice("auto", stringResource(R.string.sub_mode_auto)),
        Choice("always", stringResource(R.string.sub_mode_always)),
        Choice("forcedOnly", stringResource(R.string.sub_mode_forced)),
    )
    val themeChoices = listOf(
        Choice("dark", stringResource(R.string.theme_dark)),
        Choice("light", stringResource(R.string.theme_light)),
        Choice("system", stringResource(R.string.theme_system)),
    )
    fun labelOf(list: List<Choice>, value: String?) = list.firstOrNull { it.value == value }?.label ?: value ?: none

    Box(Modifier.fillMaxSize()) {
        Column(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
        ) {
            LargeTitle(stringResource(R.string.settings)) {
                GlassIconButton(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back), onClick = { navigator.back() })
            }
            Column(
                Modifier
                    .padding(horizontal = Skj.gutter)
                    .widthIn(max = 720.dp),
            ) {
                // ---- playback
                Group(stringResource(R.string.settings_playback)) {
                    ValueRow(stringResource(R.string.quality_wifi), labelOf(qualityChoices, prefs.qualityWifi)) {
                        choice = ChoiceRequest(context.getString(R.string.quality_wifi), qualityChoices, prefs.qualityWifi) { update("qualityWifi", it) }
                    }
                    Divider()
                    ValueRow(stringResource(R.string.quality_cellular), labelOf(qualityChoices, prefs.qualityCellular)) {
                        choice = ChoiceRequest(context.getString(R.string.quality_cellular), qualityChoices, prefs.qualityCellular) { update("qualityCellular", it) }
                    }
                    Divider()
                    ValueRow(stringResource(R.string.subtitle_language), labelOf(subtitleLangChoices, prefs.subtitleLanguage)) {
                        choice = ChoiceRequest(context.getString(R.string.subtitle_language), subtitleLangChoices, prefs.subtitleLanguage) { update("subtitleLanguage", it) }
                    }
                    Divider()
                    ValueRow(stringResource(R.string.subtitle_mode), labelOf(modeChoices, prefs.subtitleMode)) {
                        choice = ChoiceRequest(context.getString(R.string.subtitle_mode), modeChoices, prefs.subtitleMode) { update("subtitleMode", it) }
                    }
                    Divider()
                    ValueRow(stringResource(R.string.audio_language), labelOf(audioLangChoices, prefs.audioLanguage)) {
                        choice = ChoiceRequest(context.getString(R.string.audio_language), audioLangChoices, prefs.audioLanguage) { update("audioLanguage", it) }
                    }
                    Divider()
                    SwitchRow(stringResource(R.string.auto_skip_intro), prefs.autoSkipIntro) { update("autoSkipIntro", it) }
                    Divider()
                    SwitchRow(stringResource(R.string.autoplay_next), prefs.autoPlayNext) { update("autoPlayNext", it) }
                }

                // ---- appearance
                Group(stringResource(R.string.settings_appearance)) {
                    ValueRow(stringResource(R.string.theme), labelOf(themeChoices, theme)) {
                        choice = ChoiceRequest(context.getString(R.string.theme), themeChoices, theme) { v -> AppSettings.setTheme(context, v ?: "dark") }
                    }
                }

                // ---- downloads
                Group(stringResource(R.string.tab_downloads)) {
                    InfoRow(stringResource(R.string.storage), stringResource(R.string.storage_used, formatBytes(remember(downloads) { graph.downloads.usedBytes() }), downloads.size))
                    if (downloads.isNotEmpty()) {
                        Divider()
                        ActionRow(stringResource(R.string.delete_all_downloads), destructive = true) { confirmDeleteAll = true }
                    }
                }

                // ---- account
                Group(stringResource(R.string.settings_account)) {
                    InfoRow(stringResource(R.string.username), session.user?.username ?: "–")
                    if (session.isAdmin) {
                        Divider()
                        InfoRow(stringResource(R.string.role), stringResource(R.string.administrator))
                    }
                    if (session.profilesEnabled && session.householdDevice != false) {
                        Divider()
                        ActionRow(stringResource(R.string.switch_profile)) { navigator.switchProfile() }
                    }
                    if (session.profilesEnabled && session.isAdmin) {
                        Divider()
                        SwitchRow(stringResource(R.string.household_device), session.householdDevice == true) { enabled ->
                            scope.launch {
                                try {
                                    graph.repo.setHouseholdDevice(enabled)
                                } catch (e: Throwable) {
                                    snackbar.showSnackbar(e.userMessage())
                                }
                            }
                        }
                    }
                    Divider()
                    ActionRow(stringResource(R.string.change_password)) { showPassword = true }
                    Divider()
                    ActionRow(stringResource(R.string.link_device)) { navigator.linkDevice() }
                    Divider()
                    ActionRow(stringResource(R.string.devices)) { showDevices = true }
                    Divider()
                    ActionRow(stringResource(R.string.log_out), destructive = true) { confirmLogout = true }
                }

                // ---- server
                Group(stringResource(R.string.settings_server)) {
                    InfoRow(stringResource(R.string.server_name), info?.name ?: session.serverName ?: "–")
                    Divider()
                    InfoRow(stringResource(R.string.server_address), session.serverUrl ?: "–")
                    info?.version?.takeIf { it.isNotBlank() }?.let {
                        Divider()
                        InfoRow(stringResource(R.string.server_version), it)
                    }
                    val remote = session.remoteUrl
                    if (remote != null && remote.trimEnd('/') != session.serverUrl?.trimEnd('/')) {
                        Divider()
                        ActionRow(stringResource(R.string.use_remote_address, remote)) {
                            scope.launch { graph.session.switchAddress(remote.trimEnd('/')) }
                        }
                    }
                    Divider()
                    ActionRow(stringResource(R.string.change_server)) {
                        scope.launch {
                            graph.session.forgetServer()
                            navigator.toConnect()
                        }
                    }
                }

                // ---- admin
                if (session.isAdmin) {
                    Group(stringResource(R.string.settings_admin)) {
                        Text(
                            stringResource(R.string.admin_web_hint),
                            style = MaterialTheme.typography.bodySmall,
                            color = Skj.colors.secondaryLabel,
                            modifier = Modifier.padding(16.dp),
                        )
                        if (session.arr != null) {
                            Divider()
                            ActionRow(stringResource(R.string.requests)) { navigator.requests() }
                        }
                        Divider()
                        ActionRow(stringResource(R.string.open_web_admin)) {
                            session.serverUrl?.let { url ->
                                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
                            }
                        }
                    }
                }

                Text(
                    stringResource(R.string.app_version, BuildConfigInfo.versionName(context)),
                    style = MaterialTheme.typography.bodySmall,
                    color = Skj.colors.secondaryLabel,
                    modifier = Modifier.padding(vertical = 24.dp).align(Alignment.CenterHorizontally),
                )
            }
        }
        SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).padding(16.dp))
    }

    choice?.let { req ->
        SkjoldAlertDialog(title = req.title, onDismiss = { choice = null }, confirmText = null, onConfirm = {}) {
            LazyColumn(Modifier.heightIn(max = 420.dp)) {
                items(req.options) { opt ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .clickable {
                                req.onPick(opt.value)
                                choice = null
                            }
                            .padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        RadioButton(
                            selected = opt.value == req.current,
                            onClick = {
                                req.onPick(opt.value)
                                choice = null
                            },
                            colors = RadioButtonDefaults.colors(selectedColor = Skj.colors.accent),
                        )
                        Text(opt.label, style = MaterialTheme.typography.bodyLarge)
                    }
                }
            }
        }
    }
    if (confirmLogout) {
        ConfirmDialog(
            title = stringResource(R.string.log_out),
            message = stringResource(R.string.log_out_message),
            confirmText = stringResource(R.string.log_out),
            onConfirm = {
                scope.launch {
                    graph.repo.logout()
                    navigator.toLogin()
                }
            },
            onDismiss = { confirmLogout = false },
        )
    }
    if (showPassword) {
        val done = stringResource(R.string.password_changed)
        PasswordDialog(onDismiss = { showPassword = false }) { scope.launch { snackbar.showSnackbar(done) } }
    }
    if (showDevices) DevicesDialog(onDismiss = { showDevices = false })
    if (confirmDeleteAll) {
        ConfirmDialog(
            title = stringResource(R.string.delete_all_downloads),
            message = stringResource(R.string.delete_all_downloads_message),
            confirmText = stringResource(R.string.delete),
            onConfirm = { scope.launch { downloads.forEach { graph.downloadManager.delete(it.itemId) } } },
            onDismiss = { confirmDeleteAll = false },
        )
    }
}

@Composable
private fun Group(title: String, content: @Composable ColumnScope.() -> Unit) {
    Text(
        title.uppercase(),
        style = MaterialTheme.typography.labelSmall,
        color = Skj.colors.secondaryLabel,
        modifier = Modifier.padding(start = 16.dp, top = 24.dp, bottom = 8.dp),
    )
    GlassSurface(Modifier.fillMaxWidth()) {
        Column(content = content)
    }
}

@Composable
private fun Divider() = HorizontalDivider(color = Skj.colors.separator, modifier = Modifier.padding(start = 16.dp))

@Composable
private fun ValueRow(title: String, value: String, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = MaterialTheme.typography.bodyLarge, color = Skj.colors.label, modifier = Modifier.weight(1f))
        Text(value, style = MaterialTheme.typography.bodyMedium, color = Skj.colors.secondaryLabel, maxLines = 1)
        Spacer(Modifier.width(4.dp))
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Skj.colors.secondaryLabel)
    }
}

@Composable
private fun InfoRow(title: String, value: String) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(title, style = MaterialTheme.typography.bodyLarge, color = Skj.colors.label)
        Spacer(Modifier.width(16.dp))
        Text(value, style = MaterialTheme.typography.bodyMedium, color = Skj.colors.secondaryLabel, maxLines = 2)
    }
}

@Composable
private fun SwitchRow(title: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable { onChange(!checked) }
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, style = MaterialTheme.typography.bodyLarge, color = Skj.colors.label, modifier = Modifier.weight(1f))
        Switch(
            checked = checked,
            onCheckedChange = onChange,
            colors = SwitchDefaults.colors(checkedTrackColor = Skj.colors.success, checkedThumbColor = androidx.compose.ui.graphics.Color.White),
        )
    }
}

@Composable
private fun ActionRow(title: String, destructive: Boolean = false, onClick: () -> Unit) {
    Text(
        title,
        style = MaterialTheme.typography.bodyLarge,
        color = if (destructive) MaterialTheme.colorScheme.error else Skj.colors.accent,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 14.dp),
    )
}

@Composable
private fun PasswordDialog(onDismiss: () -> Unit, onChanged: () -> Unit) {
    val scope = rememberCoroutineScope()
    var current by remember { mutableStateOf("") }
    var new by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val mismatch = stringResource(R.string.password_mismatch)
    SkjoldAlertDialog(
        title = stringResource(R.string.change_password),
        onDismiss = onDismiss,
        confirmText = stringResource(R.string.save),
        confirmEnabled = !busy && current.isNotEmpty() && new.length >= 4,
        onConfirm = {
            if (new != confirm) {
                error = mismatch
                return@SkjoldAlertDialog
            }
            busy = true
            scope.launch {
                try {
                    Skjold.graph.repo.changePassword(current, new)
                    onChanged()
                    onDismiss()
                } catch (e: Throwable) {
                    error = e.userMessage()
                } finally {
                    busy = false
                }
            }
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            SkjoldTextField(current, { current = it }, stringResource(R.string.current_password), password = true)
            SkjoldTextField(new, { new = it }, stringResource(R.string.new_password), password = true)
            SkjoldTextField(confirm, { confirm = it }, stringResource(R.string.confirm_password), password = true)
            error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
        }
    }
}

@Composable
private fun DevicesDialog(onDismiss: () -> Unit) {
    var devices by remember { mutableStateOf<List<Device>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) {
        try {
            devices = Skjold.graph.repo.devices()
        } catch (e: Throwable) {
            error = e.userMessage()
        }
    }
    SkjoldAlertDialog(
        title = stringResource(R.string.devices),
        onDismiss = onDismiss,
        confirmText = null,
        onConfirm = {},
        dismissText = stringResource(R.string.close),
    ) {
        val list = devices
        when {
            error != null -> Text(error ?: "", color = MaterialTheme.colorScheme.error)
            list == null -> Text(stringResource(R.string.loading), color = Skj.colors.secondaryLabel)
            list.isEmpty() -> Text(stringResource(R.string.no_devices), color = Skj.colors.secondaryLabel)
            else -> LazyColumn(Modifier.heightIn(max = 400.dp)) {
                items(list) { d ->
                    Column(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                        Text(
                            d.name.ifBlank { d.type } + if (d.current) " · " + stringResource(R.string.this_device) else "",
                            style = MaterialTheme.typography.bodyLarge,
                            color = if (d.current) Skj.colors.accent else Skj.colors.label,
                        )
                        Text(
                            listOfNotNull(d.type.takeIf { it.isNotBlank() }, d.lastSeenAt?.take(16)?.replace('T', ' ')).joinToString(" · "),
                            style = MaterialTheme.typography.bodySmall,
                            color = Skj.colors.secondaryLabel,
                        )
                    }
                }
            }
        }
    }
}
