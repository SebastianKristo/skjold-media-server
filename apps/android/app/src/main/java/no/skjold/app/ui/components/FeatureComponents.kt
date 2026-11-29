package no.skjold.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import no.skjold.app.ui.theme.Brand
import no.skjold.app.ui.theme.PlexMonoFamily
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.model.ProfileAvatar
import no.skjold.core.util.StatusTone

// Small building blocks for the calendar, «Søk og last ned», the server queue and «Hvem ser på?».

@Composable
fun toneColor(tone: StatusTone): Color = when (tone) {
    StatusTone.Positive -> Skj.colors.success
    StatusTone.Active -> Brand.goldLight
    StatusTone.Warning -> Brand.red
    StatusTone.Neutral -> Skj.colors.secondaryLabel
}

/** Status pill with a coloured dot («Tilgjengelig», «Mangler», «Laster ned 42 %»). */
@Composable
fun StatusPill(text: String, tone: StatusTone, modifier: Modifier = Modifier) {
    val c = Skj.colors
    Row(
        modifier
            .clip(CircleShape)
            .background(c.glass)
            .border(0.5.dp, c.separator, CircleShape)
            .padding(horizontal = 9.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(7.dp).clip(CircleShape).background(toneColor(tone)))
        Spacer(Modifier.width(6.dp))
        Text(text, style = MaterialTheme.typography.labelMedium, color = c.label, maxLines = 1)
    }
}

/** Clock-time pill («21:00») in IBM Plex Mono. */
@Composable
fun TimePill(text: String, modifier: Modifier = Modifier) {
    Box(
        modifier
            .clip(RoundedCornerShape(6.dp))
            .background(Skj.colors.label.copy(alpha = 0.1f))
            .padding(horizontal = 7.dp, vertical = 3.dp),
    ) {
        Text(text, fontFamily = PlexMonoFamily, fontWeight = FontWeight.Medium, fontSize = 12.sp, color = Skj.colors.label, maxLines = 1)
    }
}

/** Gold «PREMIERE» / «BARN» style tag. */
@Composable
fun GoldTag(text: String, modifier: Modifier = Modifier) {
    Box(
        modifier
            .clip(RoundedCornerShape(6.dp))
            .background(Brand.gold)
            .padding(horizontal = 7.dp, vertical = 3.dp),
    ) {
        Text(
            text.uppercase(),
            fontFamily = PlexMonoFamily,
            fontWeight = FontWeight.Medium,
            fontSize = 11.sp,
            letterSpacing = 0.6.sp,
            color = Color(0xFF1A1200),
            maxLines = 1,
        )
    }
}

/** Small capsule action button («Last ned»). */
@Composable
fun SmallActionButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, accent: Boolean = true, busy: Boolean = false, enabled: Boolean = true) {
    val c = Skj.colors
    Box(
        modifier
            .height(34.dp)
            .clip(CircleShape)
            .background(if (accent) c.accent.copy(alpha = if (enabled) 1f else 0.4f) else c.glass)
            .border(0.5.dp, if (accent) Color.Transparent else c.separator, CircleShape)
            .clickable(enabled = enabled && !busy, onClick = onClick)
            .padding(horizontal = 14.dp),
        contentAlignment = Alignment.Center,
    ) {
        if (busy) {
            CircularProgressIndicator(color = if (accent) c.onAccent else c.accent, strokeWidth = 2.dp, modifier = Modifier.size(16.dp))
        } else {
            Text(
                text,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                color = if (accent) c.onAccent else c.label,
                maxLines = 1,
            )
        }
    }
}

fun parseHexColor(hex: String?): Color? {
    val raw = hex?.trim()?.removePrefix("#") ?: return null
    val value = raw.toLongOrNull(16) ?: return null
    return when (raw.length) {
        6 -> Color(0xFF000000 or value)
        8 -> Color(value)
        else -> null
    }
}

/**
 * Round profile avatar: picture, emoji on a colour, or the initial on Skjold gold. [selected] draws a light ring,
 * [isKid] the «BARN» badge underneath.
 */
@Composable
fun ProfileAvatarView(
    name: String,
    avatarUrl: String?,
    avatar: ProfileAvatar?,
    modifier: Modifier = Modifier,
    size: Dp = 96.dp,
    selected: Boolean = false,
    isKid: Boolean = false,
) {
    val ring = if (selected) 3.dp else 0.dp
    Box(modifier.size(size), contentAlignment = Alignment.Center) {
        val bg = parseHexColor(avatar?.bg) ?: Brand.gold
        Box(
            Modifier
                .size(size)
                .then(if (selected) Modifier.border(ring, Color.White, CircleShape) else Modifier)
                .padding(if (selected) ring + 3.dp else 0.dp)
                .clip(CircleShape)
                .background(bg),
            contentAlignment = Alignment.Center,
        ) {
            val emoji = avatar?.takeIf { it.kind == "emoji" }?.value?.takeIf { it.isNotBlank() }
            when {
                emoji != null -> Text(emoji, fontSize = (size.value * 0.42f).sp, textAlign = TextAlign.Center)
                else -> Text(
                    name.trim().take(1).uppercase().ifBlank { "?" },
                    fontSize = (size.value * 0.4f).sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color(0xFF1A1200),
                )
            }
            val url = Skjold.graph.urls.image(avatarUrl, (size.value * 3).toInt())
            if (url != null) {
                AsyncImage(model = url, contentDescription = name, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            }
        }
        if (isKid) {
            GoldTag("Barn", Modifier.align(Alignment.BottomCenter).offset(y = 6.dp))
        }
    }
}

/** Column with avatar + name, used in the picker grid. */
@Composable
fun ProfileTile(
    name: String,
    avatarUrl: String?,
    avatar: ProfileAvatar?,
    isKid: Boolean,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    size: Dp = 96.dp,
    busy: Boolean = false,
    locked: Boolean = false,
) {
    Column(
        modifier
            .clip(RoundedCornerShape(16.dp))
            .clickable(onClick = onClick)
            .padding(8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(contentAlignment = Alignment.Center) {
            ProfileAvatarView(name, avatarUrl, avatar, size = size, selected = selected, isKid = isKid)
            if (busy) CircularProgressIndicator(color = Color.White, strokeWidth = 2.5.dp, modifier = Modifier.size(size * 0.4f))
        }
        Spacer(Modifier.height(2.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                name,
                style = MaterialTheme.typography.titleSmall,
                color = if (selected) Color.White else Color.White.copy(alpha = 0.8f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (locked) {
                Spacer(Modifier.width(4.dp))
                Icon(Icons.Rounded.Lock, contentDescription = "PIN", tint = Color.White.copy(alpha = 0.6f), modifier = Modifier.size(14.dp))
            }
        }
    }
}
