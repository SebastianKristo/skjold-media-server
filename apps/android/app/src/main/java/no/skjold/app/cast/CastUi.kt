package no.skjold.app.cast

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.drawable.Drawable
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.StopCircle
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.graphics.drawable.DrawableCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.mediarouter.app.MediaRouteButton
import com.google.android.gms.cast.framework.CastButtonFactory
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.util.formatClock
import no.skjold.core.util.languageName

/** Chromecast button (MediaRouteButton) – nothing when Cast isn't available on the device. */
@Composable
fun CastButton(modifier: Modifier = Modifier, tint: Color = Color.White) {
    val context = LocalContext.current
    if (remember { CastController.get(context) } == null) return
    val argb = tint.toArgb()
    AndroidView(
        factory = { ctx -> mediaRouteButton(ctx) },
        update = { button -> button.remoteIndicatorDrawable?.let { tinted(it, argb) } },
        modifier = modifier.size(44.dp),
    )
}

private fun mediaRouteButton(context: Context): MediaRouteButton {
    val button = MediaRouteButton(context)
    button.contentDescription = "Cast til TV"
    runCatching { CastButtonFactory.setUpMediaRouteButton(context.applicationContext, button) }
    return button
}

private fun tinted(drawable: Drawable, argb: Int) {
    DrawableCompat.setTintList(DrawableCompat.wrap(drawable), ColorStateList.valueOf(argb))
}

/** Bottom mini-controller while casting, or «Fortsett på telefonen» after it ended. */
@Composable
fun CastMiniController(onResumeOnPhone: (CastResumeOffer) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val cast = remember { CastController.get(context) } ?: return
    val state by cast.state.collectAsStateWithLifecycle()
    val c = Skj.colors
    val current = state.current
    val offer = state.resumeOffer
    if (state.connected && current != null) {
        Column(
            modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 6.dp)
                .clip(RoundedCornerShape(22.dp))
                .background(c.glassStrong)
                .border(0.5.dp, c.separator, RoundedCornerShape(22.dp))
                .clickable { cast.setExpanded(true) },
        ) {
            Row(Modifier.padding(start = 8.dp, end = 4.dp, top = 7.dp, bottom = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                SkjoldImage(
                    Skjold.graph.urls.image(current.imagePath, 320),
                    contentDescription = null,
                    modifier = Modifier.width(64.dp).height(40.dp).clip(RoundedCornerShape(8.dp)),
                )
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                    Text(current.showTitle ?: current.title, color = c.label, fontWeight = FontWeight.SemiBold, maxLines = 1,
                        overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium)
                    Text(miniSubtitle(current, state.deviceName), color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.bodySmall)
                }
                IconButton(onClick = { cast.togglePlayPause() }) {
                    Icon(if (state.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                        contentDescription = if (state.isPlaying) "Pause" else "Spill av", tint = c.label)
                }
            }
            if (state.durationSec > 0) {
                Box(Modifier.fillMaxWidth().padding(horizontal = 18.dp).height(2.dp).background(c.separator)) {
                    Box(Modifier.fillMaxWidth((state.positionSec / state.durationSec).toFloat().coerceIn(0f, 1f)).height(2.dp).background(c.accent))
                }
                Spacer(Modifier.height(4.dp))
            }
        }
    } else if (offer != null) {
        Row(
            modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 6.dp)
                .clip(RoundedCornerShape(22.dp))
                .background(c.glassStrong)
                .border(0.5.dp, c.separator, RoundedCornerShape(22.dp))
                .padding(horizontal = 14.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Rounded.PhoneAndroid, contentDescription = null, tint = c.accent)
            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                Text("Casting avsluttet", color = c.label, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
                Text(offer.title, color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall)
            }
            Text(
                "Fortsett på telefonen",
                color = Color.Black,
                fontWeight = FontWeight.SemiBold,
                style = MaterialTheme.typography.labelLarge,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(Color.White)
                    .clickable { cast.takeResumeOffer()?.let(onResumeOnPhone) }
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            )
            IconButton(onClick = { cast.dismissResumeOffer() }) { Icon(Icons.Rounded.Close, contentDescription = "Lukk", tint = c.secondaryLabel) }
        }
    }
}

private fun miniSubtitle(entry: CastEntry, device: String?): String {
    val what = entry.code?.let { "$it · ${entry.title}" } ?: if (entry.showTitle != null) entry.title else null
    return listOfNotNull(what, "på ${device ?: "TV"}").joinToString(" – ")
}

/** Expanded controller: scrubber, ±10 s, subtitles/audio, «Neste episode», volume and «Stopp casting». */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CastExpandedSheet() {
    val context = LocalContext.current
    val cast = remember { CastController.get(context) } ?: return
    val state by cast.state.collectAsStateWithLifecycle()
    if (!state.expanded) return
    val c = Skj.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(onDismissRequest = { cast.setExpanded(false) }, sheetState = sheetState, containerColor = c.glassStrong) {
        val current = state.current
        LazyColumn(
            Modifier.fillMaxWidth().navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(18.dp),
            contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 20.dp, vertical = 8.dp),
        ) {
            item {
                Text(state.deviceName?.let { "Caster til $it" } ?: "Caster til TV", color = c.secondaryLabel, style = MaterialTheme.typography.labelLarge)
            }
            if (current != null) {
                item {
                    SkjoldImage(
                        Skjold.graph.urls.image(current.imagePath, 1280),
                        contentDescription = null,
                        modifier = Modifier.fillMaxWidth().aspectRatio(16f / 9f).clip(RoundedCornerShape(20.dp)),
                    )
                }
                item {
                    Column {
                        Text(current.showTitle ?: current.title, color = c.label, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                        if (current.showTitle != null) {
                            Text(listOfNotNull(current.code, current.title).joinToString(" · "), color = c.secondaryLabel, style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }
                item { Scrubber(state, cast) }
                item { Transport(state, cast) }
                item { TrackPickers(current, state, cast) }
                item { Volume(state, cast) }
                if (state.upNext.isNotEmpty() || state.buildingQueue) {
                    item {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("Neste episode", color = c.label, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                            if (state.buildingQueue) CircularProgressIndicator(Modifier.size(18.dp), color = c.accent, strokeWidth = 2.dp)
                        }
                    }
                    state.upNext.forEach { entry ->
                        item(key = "next-${entry.itemId}") { UpNextRow(entry) { cast.jumpTo(entry) } }
                    }
                }
            }
            state.error?.let { err -> item { Text(err, color = c.accent, style = MaterialTheme.typography.bodySmall) } }
            item {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(c.glass)
                        .border(0.5.dp, c.separator, RoundedCornerShape(14.dp))
                        .clickable { cast.stopCasting() }
                        .padding(vertical = 14.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Rounded.StopCircle, contentDescription = null, tint = Color(0xFFFF6B6B))
                    Spacer(Modifier.width(8.dp))
                    Text("Stopp casting", color = Color(0xFFFF6B6B), fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

@Composable
private fun Scrubber(state: CastUiState, cast: CastController) {
    val c = Skj.colors
    var scrub by remember { mutableStateOf<Float?>(null) }
    val duration = state.durationSec.coerceAtLeast(1.0)
    val fraction = scrub ?: (state.positionSec / duration).toFloat().coerceIn(0f, 1f)
    Column {
        Slider(
            value = fraction,
            onValueChange = { scrub = it },
            onValueChangeFinished = {
                scrub?.let { cast.seekTo(it * duration) }
                scrub = null
            },
            colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = c.accent, inactiveTrackColor = c.separator),
        )
        Row {
            Text(formatClock(fraction * duration), color = c.secondaryLabel, style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
            Text("-" + formatClock((1 - fraction) * duration), color = c.secondaryLabel, style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun Transport(state: CastUiState, cast: CastController) {
    val c = Skj.colors
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically) {
        GlassIconButton(Icons.Rounded.Replay10, "Tilbake 10 sekunder", onClick = { cast.seekBy(-10.0) }, size = 54.dp)
        Box(contentAlignment = Alignment.Center) {
            GlassIconButton(
                if (state.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                if (state.isPlaying) "Pause" else "Spill av",
                onClick = { cast.togglePlayPause() },
                size = 72.dp,
                active = true,
            )
            if (state.isBuffering) CircularProgressIndicator(Modifier.size(76.dp), color = c.accent, strokeWidth = 2.dp)
        }
        GlassIconButton(Icons.Rounded.Forward10, "Frem 10 sekunder", onClick = { cast.seekBy(10.0) }, size = 54.dp)
        GlassIconButton(Icons.Rounded.SkipNext, "Neste episode", onClick = { cast.next() }, size = 54.dp, tint = if (state.upNext.isEmpty()) c.secondaryLabel else c.label)
    }
}

@Composable
private fun TrackPickers(current: CastEntry, state: CastUiState, cast: CastController) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        var subsOpen by remember { mutableStateOf(false) }
        var audioOpen by remember { mutableStateOf(false) }
        val subId = state.activeSubtitleId ?: current.subtitleChoice.takeIf { id -> current.subtitleTracks.any { it.id == id && !it.textBased } }
        val subLabel = current.subtitleTracks.firstOrNull { it.id == subId }?.let { subtitleName(it) } ?: "Av"
        Box(Modifier.weight(1f)) {
            Picker("Undertekster", subLabel) { subsOpen = true }
            DropdownMenu(expanded = subsOpen, onDismissRequest = { subsOpen = false }) {
                DropdownMenuItem(text = { Text(if (subId == null) "✓ Av" else "Av") }, onClick = { subsOpen = false; cast.selectSubtitle(null) })
                current.subtitleTracks.forEach { t ->
                    DropdownMenuItem(
                        text = { Text((if (t.id == subId) "✓ " else "") + subtitleName(t)) },
                        onClick = { subsOpen = false; cast.selectSubtitle(t) },
                    )
                }
            }
        }
        Box(Modifier.weight(1f)) {
            val audio = current.audioTracks.firstOrNull { it.index == current.audioIndex }
            Picker("Lyd", audio?.let { languageName(it.language) } ?: "Standard") { if (current.audioTracks.size > 1) audioOpen = true }
            DropdownMenu(expanded = audioOpen, onDismissRequest = { audioOpen = false }) {
                current.audioTracks.forEach { a ->
                    val label = listOfNotNull(languageName(a.language), a.title?.takeIf { it.isNotBlank() }, a.codec.uppercase()).joinToString(" · ")
                    DropdownMenuItem(
                        text = { Text((if (a.index == current.audioIndex) "✓ " else "") + label) },
                        onClick = { audioOpen = false; cast.selectAudio(a.index) },
                    )
                }
            }
        }
    }
}

private fun subtitleName(t: no.skjold.core.model.SubtitleTrack): String {
    val base = languageName(t.language)
    val title = t.title?.takeIf { it.isNotBlank() && !it.equals(base, ignoreCase = true) }
    return listOfNotNull(base, title).joinToString(" – ") + if (t.forced) " (tvungen)" else ""
}

@Composable
private fun Picker(title: String, value: String, onClick: () -> Unit) {
    val c = Skj.colors
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(c.glass)
            .border(0.5.dp, c.separator, RoundedCornerShape(16.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 10.dp),
    ) {
        Text(title, color = c.secondaryLabel, style = MaterialTheme.typography.labelSmall)
        Text(value, color = c.label, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun Volume(state: CastUiState, cast: CastController) {
    val c = Skj.colors
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(c.glass)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Rounded.VolumeUp, contentDescription = "Volum på TV-en", tint = c.secondaryLabel)
        Slider(
            value = state.volume,
            onValueChange = { cast.setVolume(it) },
            modifier = Modifier.weight(1f).padding(start = 10.dp),
            colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = c.accent, inactiveTrackColor = c.separator),
        )
    }
}

@Composable
private fun UpNextRow(entry: CastEntry, onClick: () -> Unit) {
    val c = Skj.colors
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable(onClick = onClick).padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        SkjoldImage(
            Skjold.graph.urls.image(entry.imagePath, 320),
            contentDescription = null,
            modifier = Modifier.width(96.dp).height(54.dp).clip(RoundedCornerShape(8.dp)),
        )
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            entry.code?.let { Text(it, color = c.accent, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold) }
            Text(entry.title, color = c.label, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (entry.durationSec > 0) Text("${(entry.durationSec / 60).toInt()} min", color = c.secondaryLabel, style = MaterialTheme.typography.bodySmall)
        }
        Icon(Icons.Rounded.PlayArrow, contentDescription = "Spill av på TV-en", tint = c.secondaryLabel)
    }
}
