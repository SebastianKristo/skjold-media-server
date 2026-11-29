package no.skjold.app.screens.profiles

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Backspace
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.screens.auth.OnboardingBackButton
import no.skjold.app.screens.auth.OnboardingBackground
import no.skjold.app.screens.auth.OnboardingErrorRow
import no.skjold.app.screens.auth.OnboardingLogo
import no.skjold.app.screens.auth.OnboardingPrimaryButton
import no.skjold.app.screens.detail.SkjoldAlertDialog
import no.skjold.app.ui.components.ChoiceChip
import no.skjold.app.ui.components.ProfileAvatarView
import no.skjold.app.ui.components.ProfileTile
import no.skjold.app.ui.components.SkjoldTextField
import no.skjold.app.ui.components.parseHexColor
import no.skjold.app.ui.theme.Brand
import no.skjold.core.Skjold
import no.skjold.core.model.AgeLimits
import no.skjold.core.model.AvatarColors
import no.skjold.core.model.Profile
import no.skjold.core.model.ProfileAvatar
import no.skjold.core.ui.ProfilesViewModel

/**
 * «Hvem ser på?» (docs/PROFILES.md): round avatars, «BARN» badge, «Legg til profil» for admins and a PIN pad.
 * [atStart] = shown as the start screen of a household device (continues straight on when there is nothing to pick).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ProfilesScreen(atStart: Boolean, navigator: Navigator) {
    val vm: ProfilesViewModel = viewModel(key = "profiles") { ProfilesViewModel() }
    val state by vm.state.collectAsStateWithLifecycle()
    val session by Skjold.graph.session.state.collectAsStateWithLifecycle()
    var adding by remember { mutableStateOf(false) }

    LaunchedEffect(state.switchedTo) {
        if (state.switchedTo != null) {
            vm.consumeSwitched()
            navigator.toHome()
        }
    }
    // As the start screen: nothing to choose (single profile / not a household device any more) → straight on.
    LaunchedEffect(state.loading, state.profiles.size, session.householdDevice) {
        if (atStart && !state.loading && (session.householdDevice == false || (state.error == null && state.profiles.size <= 1))) {
            navigator.toHome()
        }
    }

    Box(Modifier.fillMaxSize()) {
        OnboardingBackground(warm = false)
        Column(
            Modifier
                .fillMaxSize()
                .systemBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box(Modifier.fillMaxWidth()) {
                if (atStart) OnboardingLogo() else OnboardingBackButton(stringResource(R.string.back)) { navigator.back() }
            }
            Spacer(Modifier.height(56.dp))
            Text(
                stringResource(R.string.who_is_watching),
                color = Color.White,
                fontSize = 36.sp,
                lineHeight = 40.sp,
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(36.dp))
            when {
                state.loading -> CircularProgressIndicator(color = Color.White, strokeWidth = 2.5.dp)
                state.error != null && state.profiles.isEmpty() -> Column(
                    Modifier.widthIn(max = 420.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    OnboardingErrorRow(state.error ?: "")
                    OnboardingPrimaryButton(stringResource(R.string.retry), onClick = { vm.load() })
                    if (atStart) {
                        TextButton(onClick = { navigator.toHome() }, modifier = Modifier.align(Alignment.CenterHorizontally)) {
                            Text(stringResource(R.string.profiles_continue), color = Color.White)
                        }
                    }
                }
                else -> FlowRow(
                    Modifier.widthIn(max = 640.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
                    verticalArrangement = Arrangement.spacedBy(20.dp),
                ) {
                    state.profiles.forEach { p ->
                        ProfileTile(
                            name = p.name,
                            avatarUrl = p.avatarUrl,
                            avatar = p.avatar,
                            isKid = p.isKid,
                            selected = p.active,
                            locked = p.hasPin,
                            busy = state.switching == p.id && state.pinFor == null,
                            onClick = { vm.select(p) },
                            modifier = Modifier.width(128.dp),
                        )
                    }
                    if (session.isAdmin) AddProfileTile(onClick = { adding = true }, modifier = Modifier.width(128.dp))
                }
            }
            state.error?.takeIf { state.profiles.isNotEmpty() }?.let {
                Spacer(Modifier.height(20.dp))
                OnboardingErrorRow(it)
            }
        }
    }

    state.pinFor?.let { profile ->
        PinPadDialog(
            profile = profile,
            error = state.pinError,
            busy = state.switching == profile.id,
            onSubmit = { vm.submitPin(it) },
            onDismiss = { vm.cancelPin() },
        )
    }
    if (adding) {
        CreateProfileDialog(
            onDismiss = { adding = false },
            onCreate = { name, avatar, kid, rating, pin, done -> vm.create(name, avatar, kid, rating, pin, done) },
        )
    }
}

@Composable
private fun AddProfileTile(onClick: () -> Unit, modifier: Modifier = Modifier) {
    Column(
        modifier
            .clip(androidx.compose.foundation.shape.RoundedCornerShape(16.dp))
            .clickable(onClick = onClick)
            .padding(8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            Modifier
                .size(96.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.08f))
                .border(1.dp, Color.White.copy(alpha = 0.25f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Rounded.Add, contentDescription = null, tint = Color.White, modifier = Modifier.size(40.dp))
        }
        Text(stringResource(R.string.add_profile), style = MaterialTheme.typography.titleSmall, color = Color.White.copy(alpha = 0.8f))
    }
}

/** 4-digit PIN pad; submits automatically on the fourth digit. */
@Composable
private fun PinPadDialog(profile: Profile, error: String?, busy: Boolean, onSubmit: (String) -> Unit, onDismiss: () -> Unit) {
    var pin by remember(profile.id) { mutableStateOf("") }
    LaunchedEffect(error) { if (error != null) pin = "" }
    fun press(digit: String) {
        if (busy || pin.length >= 4) return
        pin += digit
        if (pin.length == 4) onSubmit(pin)
    }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.92f)), contentAlignment = Alignment.Center) {
            Column(
                Modifier.padding(24.dp).widthIn(max = 360.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(18.dp),
            ) {
                ProfileAvatarView(profile.name, profile.avatarUrl, profile.avatar, size = 84.dp, isKid = profile.isKid)
                Text(stringResource(R.string.pin_title, profile.name), color = Color.White, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    repeat(4) { i ->
                        Box(
                            Modifier
                                .size(16.dp)
                                .clip(CircleShape)
                                .background(if (i < pin.length) Color.White else Color.Transparent)
                                .border(1.5.dp, if (error != null) Brand.red else Color.White.copy(alpha = 0.6f), CircleShape),
                        )
                    }
                }
                if (busy) CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.size(22.dp))
                error?.let { OnboardingErrorRow(it) }
                val rows = listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf("", "0", "<"))
                rows.forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                        row.forEach { key ->
                            PinKey(key, onClick = {
                                when (key) {
                                    "<" -> if (pin.isNotEmpty()) pin = pin.dropLast(1)
                                    "" -> Unit
                                    else -> press(key)
                                }
                            })
                        }
                    }
                }
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel), color = Color.White) }
            }
        }
    }
}

@Composable
private fun PinKey(key: String, onClick: () -> Unit) {
    if (key.isEmpty()) {
        Spacer(Modifier.size(72.dp))
        return
    }
    Box(
        Modifier
            .size(72.dp)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = if (key == "<") 0f else 0.1f))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        if (key == "<") {
            Icon(Icons.AutoMirrored.Rounded.Backspace, contentDescription = stringResource(R.string.pin_delete), tint = Color.White)
        } else {
            Text(key, color = Color.White, fontSize = 28.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

/** Admin: «Legg til profil» – name, emoji + colour, kids' profile with age limit, optional PIN. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun CreateProfileDialog(
    onDismiss: () -> Unit,
    onCreate: (String, ProfileAvatar, Boolean, String?, String?, (String?) -> Unit) -> Unit,
) {
    var name by remember { mutableStateOf("") }
    var emoji by remember { mutableStateOf(AvatarColors.emojis.first()) }
    var color by remember { mutableStateOf(AvatarColors.all.first()) }
    var kid by remember { mutableStateOf(false) }
    var rating by remember { mutableStateOf<String?>("9") }
    var pin by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    SkjoldAlertDialog(
        title = stringResource(R.string.add_profile),
        onDismiss = onDismiss,
        confirmText = stringResource(R.string.save),
        confirmEnabled = !busy && name.isNotBlank() && (pin.isEmpty() || pin.length == 4),
        onConfirm = {
            busy = true
            onCreate(name, ProfileAvatar("emoji", emoji, color), kid, if (kid) rating else null, pin.ifBlank { null }) { err ->
                busy = false
                if (err == null) onDismiss() else error = err
            }
        },
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                ProfileAvatarView(name.ifBlank { "?" }, null, ProfileAvatar("emoji", emoji, color), size = 56.dp, isKid = kid)
                Spacer(Modifier.width(14.dp))
                Box(Modifier.weight(1f)) { SkjoldTextField(name, { name = it.take(24) }, stringResource(R.string.profile_name)) }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                AvatarColors.emojis.forEach { e ->
                    Box(
                        Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(if (e == emoji) Color.White.copy(alpha = 0.2f) else Color.Transparent)
                            .clickable { emoji = e },
                        contentAlignment = Alignment.Center,
                    ) { Text(e, fontSize = 20.sp) }
                }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                AvatarColors.all.forEach { hex ->
                    Box(
                        Modifier
                            .size(30.dp)
                            .clip(CircleShape)
                            .background(parseHexColor(hex) ?: Brand.gold)
                            .border(2.dp, if (hex == color) Color.White else Color.Transparent, CircleShape)
                            .clickable { color = hex },
                    )
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.profile_kid), style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
                Switch(checked = kid, onCheckedChange = { kid = it }, colors = SwitchDefaults.colors(checkedTrackColor = Brand.gold, checkedThumbColor = Color.White))
            }
            if (kid) {
                Text(stringResource(R.string.profile_age_limit), style = MaterialTheme.typography.bodySmall)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    AgeLimits.all.forEach { r -> ChoiceChip(AgeLimits.label(r), rating == r, { rating = r }) }
                }
            }
            SkjoldTextField(
                pin,
                { v -> pin = v.filter { it.isDigit() }.take(4) },
                stringResource(R.string.profile_pin_optional),
                keyboardType = KeyboardType.NumberPassword,
            )
            error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
        }
    }
}
