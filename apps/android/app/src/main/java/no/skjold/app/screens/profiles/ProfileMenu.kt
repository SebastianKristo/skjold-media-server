package no.skjold.app.screens.profiles

import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material.icons.rounded.Group
import androidx.compose.material.icons.rounded.Inbox
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.ui.components.ProfileAvatarView
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold

/** Avatar button with the profile menu: «Bytt profil» (household devices), Kalender, Søk og last ned, Innstillinger. */
@Composable
fun ProfileMenuButton(navigator: Navigator, modifier: Modifier = Modifier) {
    val session by Skjold.graph.session.state.collectAsStateWithLifecycle()
    val user = session.user
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        ProfileAvatarView(
            name = user?.displayName ?: "?",
            avatarUrl = user?.avatarUrl,
            avatar = user?.avatar,
            size = 44.dp,
            modifier = Modifier
                .clip(CircleShape)
                .border(0.5.dp, Skj.colors.separator, CircleShape)
                .clickable { open = true },
        )
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (user != null) {
                Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                    Text(user.displayName, style = MaterialTheme.typography.titleSmall)
                    if (user.isKid) Text(stringResource(R.string.profile_kid), style = MaterialTheme.typography.bodySmall, color = Skj.colors.secondaryLabel)
                }
                HorizontalDivider()
            }
            if (session.profilesEnabled && session.householdDevice != false) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.switch_profile)) },
                    leadingIcon = { Icon(Icons.Rounded.Group, null) },
                    onClick = { open = false; navigator.switchProfile() },
                )
            }
            DropdownMenuItem(
                text = { Text(stringResource(R.string.calendar)) },
                leadingIcon = { Icon(Icons.Rounded.CalendarMonth, null) },
                onClick = { open = false; navigator.calendar() },
            )
            if (session.arr != null) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.arr_search_title)) },
                    leadingIcon = { Icon(Icons.Rounded.CloudDownload, null) },
                    onClick = { open = false; navigator.arrSearch() },
                )
                if (session.isAdmin) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.requests)) },
                        leadingIcon = { Icon(Icons.Rounded.Inbox, null) },
                        onClick = { open = false; navigator.requests() },
                    )
                }
            }
            DropdownMenuItem(
                text = { Text(stringResource(R.string.link_device)) },
                leadingIcon = { Icon(Icons.Rounded.QrCodeScanner, null) },
                onClick = { open = false; navigator.linkDevice() },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.settings)) },
                leadingIcon = { Icon(Icons.Rounded.Settings, null) },
                onClick = { open = false; navigator.settings() },
            )
        }
    }
}
