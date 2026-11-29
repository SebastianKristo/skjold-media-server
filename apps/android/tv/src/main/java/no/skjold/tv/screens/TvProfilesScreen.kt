package no.skjold.tv.screens

import android.view.KeyEvent
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Backspace
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Lock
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
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import no.skjold.core.Skjold
import no.skjold.core.model.AvatarColors
import no.skjold.core.model.Profile
import no.skjold.core.model.ProfileAvatar
import no.skjold.core.ui.ProfilesViewModel
import no.skjold.tv.R
import no.skjold.tv.TvNavigator
import no.skjold.tv.ui.TvButton
import no.skjold.tv.ui.TvColors
import no.skjold.tv.ui.TvGutter
import no.skjold.tv.ui.TvIcon
import no.skjold.tv.ui.TvPlexMono
import no.skjold.tv.ui.TvTextField

/**
 * «Hvem ser på?» for Android TV (Silo-style, docs/PROFILES.md): large round avatars in a row, the focused one scaled
 * with a light ring, «BARN» badge, «Legg til profil» (+) for admins, «Bytt server» / «Logg ut» underneath and an
 * on-screen PIN pad (D-pad or the remote's number keys).
 */
@Composable
fun TvProfilesScreen(atStart: Boolean, navigator: TvNavigator) {
    val graph = Skjold.graph
    val vm: ProfilesViewModel = viewModel(key = "tv-profiles") { ProfilesViewModel() }
    val state by vm.state.collectAsStateWithLifecycle()
    val session by graph.session.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    val firstFocus = remember { FocusRequester() }
    var adding by remember { mutableStateOf(false) }

    LaunchedEffect(state.switchedTo) {
        if (state.switchedTo != null) {
            vm.consumeSwitched()
            navigator.toMain()
        }
    }
    LaunchedEffect(state.loading, state.profiles.size, session.householdDevice) {
        if (atStart && !state.loading && (session.householdDevice == false || (state.error == null && state.profiles.size <= 1))) {
            navigator.toMain()
        }
    }
    LaunchedEffect(state.profiles.isNotEmpty()) {
        if (state.profiles.isNotEmpty()) {
            delay(80)
            runCatching { firstFocus.requestFocus() }
        }
    }

    Column(
        Modifier
            .fillMaxSize()
            .tvOnboardingGlow(warm = false)
            .padding(vertical = 56.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            stringResource(R.string.who_is_watching),
            style = MaterialTheme.typography.displaySmall,
            color = TvColors.label,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(48.dp))
        when {
            state.loading -> CenterText(stringResource(R.string.loading))
            state.error != null && state.profiles.isEmpty() -> {
                TvError(state.error ?: "") { vm.load() }
                if (atStart) TvButton(stringResource(R.string.profiles_continue), onClick = { navigator.toMain() })
            }
            else -> {
                // Active profile first in focus order is not needed – keep server order, focus the active one.
                val activeIndex = state.profiles.indexOfFirst { it.active }.coerceAtLeast(0)
                LazyRow(
                    contentPadding = PaddingValues(horizontal = TvGutter, vertical = 24.dp),
                    horizontalArrangement = Arrangement.spacedBy(40.dp, Alignment.CenterHorizontally),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    items(state.profiles.size) { index ->
                        val p = state.profiles[index]
                        TvProfileTile(
                            profile = p,
                            busy = state.switching == p.id && state.pinFor == null,
                            onClick = { vm.select(p) },
                            modifier = if (index == activeIndex) Modifier.focusRequester(firstFocus) else Modifier,
                        )
                    }
                    if (session.isAdmin) {
                        item { TvAddProfileTile { adding = true } }
                    }
                }
                state.error?.let { Text(it, color = TvColors.red, style = MaterialTheme.typography.bodyLarge) }
            }
        }
        Spacer(Modifier.weight(1f))
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            if (!atStart) TvButton(stringResource(R.string.back_label), onClick = { navigator.back() })
            TvButton(stringResource(R.string.change_server), onClick = {
                scope.launch {
                    graph.session.forgetServer()
                    navigator.toConnect()
                }
            })
            TvButton(stringResource(R.string.log_out), onClick = {
                scope.launch {
                    graph.repo.logout()
                    navigator.toLogin()
                }
            })
        }
    }

    state.pinFor?.let { profile ->
        TvPinPad(
            profile = profile,
            error = state.pinError,
            busy = state.switching == profile.id,
            onSubmit = { vm.submitPin(it) },
            onDismiss = { vm.cancelPin() },
        )
    }
    if (adding) {
        TvCreateProfileDialog(
            onDismiss = { adding = false },
            onCreate = { name, kid, done ->
                val avatar = ProfileAvatar("emoji", AvatarColors.emojis.random(), AvatarColors.all.random())
                vm.create(name, avatar, kid, if (kid) "9" else null, null, done)
            },
        )
    }
}

/** Round avatar: picture, emoji on colour, or the initial on Skjold gold. */
@Composable
fun TvAvatar(name: String, avatarUrl: String?, avatar: ProfileAvatar?, size: Dp, modifier: Modifier = Modifier) {
    val bg = parseColor(avatar?.bg) ?: TvColors.accent
    Box(modifier.size(size).clip(CircleShape).background(bg), contentAlignment = Alignment.Center) {
        val emoji = avatar?.takeIf { it.kind == "emoji" }?.value?.takeIf { it.isNotBlank() }
        if (emoji != null) {
            Text(emoji, fontSize = (size.value * 0.42f).sp)
        } else {
            Text(name.trim().take(1).uppercase().ifBlank { "?" }, fontSize = (size.value * 0.4f).sp, fontWeight = FontWeight.SemiBold, color = Color(0xFF1A1200))
        }
        val url = Skjold.graph.urls.image(avatarUrl, (size.value * 2).toInt())
        if (url != null) AsyncImage(model = url, contentDescription = name, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
    }
}

private fun parseColor(hex: String?): Color? {
    val raw = hex?.trim()?.removePrefix("#") ?: return null
    val v = raw.toLongOrNull(16) ?: return null
    return when (raw.length) {
        6 -> Color(0xFF000000 or v)
        8 -> Color(v)
        else -> null
    }
}

@Composable
private fun TvKidBadge(modifier: Modifier = Modifier) {
    Box(
        modifier
            .clip(RoundedCornerShape(6.dp))
            .background(TvColors.accent)
            .padding(horizontal = 8.dp, vertical = 3.dp),
    ) {
        Text(stringResource(R.string.kid_badge), fontFamily = TvPlexMono, fontSize = 12.sp, fontWeight = FontWeight.Medium, color = Color(0xFF1A1200))
    }
}

@Composable
private fun TvProfileTile(profile: Profile, busy: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    var focused by remember { mutableStateOf(false) }
    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(180.dp)) {
        Box(contentAlignment = Alignment.Center) {
            Surface(
                onClick = onClick,
                modifier = modifier
                    .size(160.dp)
                    .onFocusChanged { focused = it.isFocused },
                shape = ClickableSurfaceDefaults.shape(shape = CircleShape),
                scale = ClickableSurfaceDefaults.scale(focusedScale = 1.1f),
                border = ClickableSurfaceDefaults.border(
                    border = Border(BorderStroke(3.dp, if (profile.active) Color.White.copy(alpha = 0.55f) else Color.Transparent), shape = CircleShape),
                    focusedBorder = Border(BorderStroke(4.dp, Color.White), inset = 4.dp, shape = CircleShape),
                ),
                colors = ClickableSurfaceDefaults.colors(containerColor = Color.Transparent, focusedContainerColor = Color.Transparent),
            ) {
                TvAvatar(profile.name, profile.avatarUrl, profile.avatar, 160.dp)
                if (busy) {
                    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)), contentAlignment = Alignment.Center) {
                        Text("…", color = Color.White, fontSize = 32.sp)
                    }
                }
            }
            if (profile.isKid) TvKidBadge(Modifier.align(Alignment.BottomCenter).offset(y = 8.dp))
        }
        Spacer(Modifier.height(18.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                profile.name,
                style = MaterialTheme.typography.titleMedium,
                color = if (focused) TvColors.label else TvColors.label.copy(alpha = 0.7f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (profile.hasPin) {
                Spacer(Modifier.width(6.dp))
                TvIcon(Icons.Rounded.Lock, TvColors.secondaryLabel, Modifier.size(16.dp))
            }
        }
    }
}

@Composable
private fun TvAddProfileTile(onClick: () -> Unit) {
    var focused by remember { mutableStateOf(false) }
    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(180.dp)) {
        Surface(
            onClick = onClick,
            modifier = Modifier.size(160.dp).onFocusChanged { focused = it.isFocused },
            shape = ClickableSurfaceDefaults.shape(shape = CircleShape),
            scale = ClickableSurfaceDefaults.scale(focusedScale = 1.1f),
            border = ClickableSurfaceDefaults.border(
                border = Border(BorderStroke(1.dp, Color.White.copy(alpha = 0.3f)), shape = CircleShape),
                focusedBorder = Border(BorderStroke(4.dp, Color.White), shape = CircleShape),
            ),
            colors = ClickableSurfaceDefaults.colors(
                containerColor = Color.White.copy(alpha = 0.08f),
                contentColor = Color.White,
                focusedContainerColor = Color.White.copy(alpha = 0.2f),
                focusedContentColor = Color.White,
            ),
        ) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { TvIcon(Icons.Rounded.Add, Color.White, Modifier.size(56.dp)) }
        }
        Spacer(Modifier.height(18.dp))
        Text(
            stringResource(R.string.add_profile),
            style = MaterialTheme.typography.titleMedium,
            color = if (focused) TvColors.label else TvColors.label.copy(alpha = 0.7f),
        )
    }
}

/** On-screen PIN pad: D-pad over 1–9/0/⌫, or the remote's number keys. Submits on the fourth digit. */
@Composable
private fun TvPinPad(profile: Profile, error: String?, busy: Boolean, onSubmit: (String) -> Unit, onDismiss: () -> Unit) {
    var pin by remember(profile.id) { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    LaunchedEffect(error) { if (error != null) pin = "" }
    LaunchedEffect(Unit) {
        delay(120)
        runCatching { focus.requestFocus() }
    }
    fun press(d: String) {
        if (busy || pin.length >= 4) return
        pin += d
        if (pin.length == 4) onSubmit(pin)
    }
    fun erase() {
        if (pin.isNotEmpty()) pin = pin.dropLast(1)
    }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Row(
            Modifier
                .fillMaxSize()
                .background(TvColors.background.copy(alpha = 0.96f))
                .onPreviewKeyEvent { e ->
                    if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (val code = e.nativeKeyEvent.keyCode) {
                        in KeyEvent.KEYCODE_0..KeyEvent.KEYCODE_9 -> { press((code - KeyEvent.KEYCODE_0).toString()); true }
                        KeyEvent.KEYCODE_DEL -> { erase(); true }
                        else -> false
                    }
                }
                .padding(horizontal = TvGutter, vertical = 48.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            Column(Modifier.widthIn(max = 420.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(20.dp)) {
                TvAvatar(profile.name, profile.avatarUrl, profile.avatar, 140.dp)
                Text(stringResource(R.string.pin_title, profile.name), style = MaterialTheme.typography.headlineMedium, color = TvColors.label, textAlign = TextAlign.Center)
                Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                    repeat(4) { i ->
                        Box(
                            Modifier
                                .size(20.dp)
                                .clip(CircleShape)
                                .background(if (i < pin.length) Color.White else Color.White.copy(alpha = 0.15f)),
                        )
                    }
                }
                Text(
                    when {
                        busy -> stringResource(R.string.loading)
                        error != null -> error
                        else -> stringResource(R.string.pin_hint)
                    },
                    style = MaterialTheme.typography.bodyLarge,
                    color = if (error != null && !busy) TvColors.red else TvColors.secondaryLabel,
                    textAlign = TextAlign.Center,
                )
            }
            Spacer(Modifier.width(80.dp))
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf("x", "0", "<")).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        row.forEach { key ->
                            TvPinKey(
                                key,
                                modifier = if (key == "5") Modifier.focusRequester(focus) else Modifier,
                                onClick = {
                                    when (key) {
                                        "<" -> erase()
                                        "x" -> onDismiss()
                                        else -> press(key)
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TvPinKey(key: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Surface(
        onClick = onClick,
        modifier = modifier.size(84.dp),
        shape = ClickableSurfaceDefaults.shape(shape = CircleShape),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.1f),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Color.White.copy(alpha = 0.1f),
            contentColor = Color.White,
            focusedContainerColor = Color.White,
            focusedContentColor = Color.Black,
        ),
    ) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            when (key) {
                "<" -> TvIcon(Icons.AutoMirrored.Rounded.Backspace, androidx.tv.material3.LocalContentColor.current, Modifier.size(28.dp))
                "x" -> Text(stringResource(R.string.cancel), style = MaterialTheme.typography.labelLarge)
                else -> Text(key, fontSize = 30.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

/** Admin: quick «Legg til profil» on the TV (name + kids' profile; avatar picked at random, PIN set elsewhere). */
@Composable
private fun TvCreateProfileDialog(onDismiss: () -> Unit, onCreate: (String, Boolean, (String?) -> Unit) -> Unit) {
    var name by remember { mutableStateOf("") }
    var kid by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        delay(120)
        runCatching { focus.requestFocus() }
    }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().background(TvColors.background.copy(alpha = 0.96f)), contentAlignment = Alignment.Center) {
            Column(Modifier.widthIn(max = 560.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                Text(stringResource(R.string.add_profile), style = MaterialTheme.typography.headlineLarge, color = TvColors.label)
                TvTextField(name, { name = it.take(24) }, stringResource(R.string.profile_name), modifier = Modifier.fillMaxWidth().focusRequester(focus))
                TvButton(
                    stringResource(R.string.profile_kid) + ": " + stringResource(if (kid) R.string.on else R.string.off),
                    onClick = { kid = !kid },
                    selected = kid,
                )
                error?.let { Text(it, color = TvColors.red, style = MaterialTheme.typography.bodyLarge) }
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    TvButton(
                        if (busy) stringResource(R.string.loading) else stringResource(R.string.save),
                        accent = true,
                        onClick = {
                            if (busy || name.isBlank()) return@TvButton
                            busy = true
                            onCreate(name.trim(), kid) { err ->
                                busy = false
                                if (err == null) onDismiss() else error = err
                            }
                        },
                    )
                    TvButton(stringResource(R.string.cancel), onClick = onDismiss)
                }
            }
        }
    }
}
