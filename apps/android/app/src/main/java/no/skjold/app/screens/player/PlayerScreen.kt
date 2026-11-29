package no.skjold.app.screens.player

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.HighQuality
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.Subtitles
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.cast.CastButton
import no.skjold.app.cast.CastController
import no.skjold.app.cast.CastHandoff
import no.skjold.app.ui.components.AccentButton
import no.skjold.app.ui.components.GlassButton
import no.skjold.app.ui.components.Img
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.Qualities
import no.skjold.core.model.SegmentType
import no.skjold.core.model.SubtitleSearchResult
import no.skjold.core.util.channelLabel
import no.skjold.core.util.episodeCode
import no.skjold.core.util.formatClock
import no.skjold.core.util.languageName
import no.skjold.player.PlayerController
import no.skjold.player.PlayerSurface
import no.skjold.player.PlayerUiState
import no.skjold.player.PlayerViewModel
import java.util.Locale

private enum class Panel { None, Tracks, Quality, SubtitleSearch }

@Composable
fun PlayerScreen(itemId: String, startPosition: Double?, offline: Boolean, navigator: Navigator) {
    val vm: PlayerViewModel = viewModel()
    val controller = vm.controller
    LaunchedEffect(itemId) { vm.loadOnce(itemId, startPosition, offline) }
    val state by controller.state.collectAsStateWithLifecycle()

    ImmersiveLandscape()
    BackHandler { navigator.back() }

    // Chromecast session started while playing here → hand over to the TV at the current position and close.
    val appContext = androidx.compose.ui.platform.LocalContext.current
    DisposableEffect(controller) {
        val cast = CastController.get(appContext)
        val handoff: () -> CastHandoff? = {
            val s = controller.state.value
            val id = s.itemId
            if (id == null || s.offline) {
                null
            } else {
                controller.pause()
                navigator.back()
                CastHandoff(id, s.positionSec, s.selectedSubtitleId.orEmpty(), s.selectedAudioIndex)
            }
        }
        cast?.localHandoff = handoff
        onDispose { cast?.let { if (it.localHandoff === handoff) it.localHandoff = null } }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { controller.pause() }

    var controlsVisible by remember { mutableStateOf(true) }
    var panel by remember { mutableStateOf(Panel.None) }
    var interaction by remember { mutableIntStateOf(0) }
    fun poke() { interaction++; controlsVisible = true }

    // Auto-hide controls while playing.
    LaunchedEffect(controlsVisible, state.isPlaying, interaction, panel) {
        if (controlsVisible && state.isPlaying && panel == Panel.None) {
            delay(4_000)
            controlsVisible = false
        }
    }
    // Finished without a next episode → leave the player.
    LaunchedEffect(state.ended, state.nextEpisode) {
        if (state.ended && state.nextEpisode == null) navigator.back()
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black),
    ) {
        PlayerSurface(controller.player, Modifier.fillMaxSize())

        // Gesture layer: tap toggles controls, double tap seeks ±10 s.
        Box(
            Modifier
                .fillMaxSize()
                .pointerInput(Unit) {
                    detectTapGestures(
                        onTap = {
                            if (panel != Panel.None) panel = Panel.None
                            else controlsVisible = !controlsVisible
                            interaction++
                        },
                        onDoubleTap = { offset ->
                            controller.seekBy(if (offset.x < size.width / 2) -10.0 else 10.0)
                            poke()
                        },
                    )
                },
        )

        if (state.loading || state.isBuffering) {
            CircularProgressIndicator(color = Skj.colors.accent, modifier = Modifier.align(Alignment.Center).size(48.dp), strokeWidth = 3.dp)
        }

        AnimatedVisibility(controlsVisible && panel == Panel.None, enter = fadeIn(), exit = fadeOut(), modifier = Modifier.fillMaxSize()) {
            Controls(
                state,
                controller,
                onBack = { navigator.back() },
                onTracks = { panel = Panel.Tracks; poke() },
                onQuality = { panel = Panel.Quality; poke() },
                onInteract = { poke() },
            )
        }

        // Skip intro – visible regardless of the controls.
        state.skipSegment?.let { seg ->
            if (!state.showNextCard) {
                SkipPill(
                    text = stringResource(if (seg.type == SegmentType.RECAP) R.string.skip_recap else R.string.skip_intro),
                    onClick = { controller.skipSegment() },
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .safeDrawingPadding()
                        .padding(end = 24.dp, bottom = if (controlsVisible) 96.dp else 32.dp),
                )
            }
        }

        if (state.showNextCard && state.nextEpisode != null) {
            NextEpisodeCard(
                state,
                onPlay = { controller.playNext() },
                onDismiss = { controller.dismissNext() },
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .safeDrawingPadding()
                    .padding(end = 24.dp, bottom = if (controlsVisible) 96.dp else 28.dp),
            )
        }

        AnimatedVisibility(
            panel != Panel.None,
            enter = slideInHorizontally { it } + fadeIn(),
            exit = slideOutHorizontally { it } + fadeOut(),
            modifier = Modifier.align(Alignment.CenterEnd),
        ) {
            SidePanel(onClose = { panel = Panel.None }) {
                when (panel) {
                    Panel.Tracks -> TracksPanel(state, controller, onSearch = { panel = Panel.SubtitleSearch })
                    Panel.Quality -> QualityPanel(state, controller) { panel = Panel.None }
                    Panel.SubtitleSearch -> SubtitleSearchPanel(state, controller) { panel = Panel.Tracks }
                    Panel.None -> Unit
                }
            }
        }

        state.error?.let { err ->
            Column(
                Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(20.dp))
                    .background(Skj.colors.glassStrong)
                    .padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(err, color = Color.White, style = MaterialTheme.typography.bodyLarge)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    AccentButton(stringResource(R.string.retry), onClick = { controller.retry() })
                    GlassButton(stringResource(R.string.close), onClick = { navigator.back() })
                }
            }
        }
    }
}

@Composable
private fun Controls(
    state: PlayerUiState,
    controller: PlayerController,
    onBack: () -> Unit,
    onTracks: () -> Unit,
    onQuality: () -> Unit,
    onInteract: () -> Unit,
) {
    var scrubbing by remember { mutableStateOf<Float?>(null) }
    Box(
        Modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    0f to Color.Black.copy(alpha = 0.65f),
                    0.25f to Color.Transparent,
                    0.7f to Color.Transparent,
                    1f to Color.Black.copy(alpha = 0.75f),
                ),
            )
            .safeDrawingPadding(),
    ) {
        // Top bar
        Row(
            Modifier
                .fillMaxWidth()
                .align(Alignment.TopCenter)
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back), tint = Color.White) }
            Column(Modifier.weight(1f).padding(start = 4.dp)) {
                Text(state.title, style = MaterialTheme.typography.titleMedium, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                state.subtitle?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.7f), maxLines = 1) }
            }
            CastButton()
            IconButton(onClick = onTracks) { Icon(Icons.Rounded.Subtitles, stringResource(R.string.audio_and_subtitles), tint = Color.White) }
            if (!state.offline) {
                IconButton(onClick = onQuality) { Icon(Icons.Rounded.HighQuality, stringResource(R.string.quality), tint = Color.White) }
            }
            if (state.nextEpisode != null) {
                IconButton(onClick = { controller.playNext() }) { Icon(Icons.Rounded.SkipNext, stringResource(R.string.next_episode), tint = Color.White) }
            }
        }

        // Centre transport
        Row(
            Modifier.align(Alignment.Center),
            horizontalArrangement = Arrangement.spacedBy(40.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RoundControl(Icons.Rounded.Replay10, stringResource(R.string.rewind_10), 56.dp) { controller.seekBy(-10.0); onInteract() }
            RoundControl(
                if (state.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                stringResource(if (state.isPlaying) R.string.pause else R.string.play),
                76.dp,
            ) { controller.togglePlayPause(); onInteract() }
            RoundControl(Icons.Rounded.Forward10, stringResource(R.string.forward_10), 56.dp) { controller.seekBy(10.0); onInteract() }
        }

        // Bottom: scrubber
        Column(
            Modifier
                .fillMaxWidth()
                .align(Alignment.BottomCenter)
                .padding(horizontal = 24.dp, vertical = 12.dp),
        ) {
            val duration = state.durationSec.coerceAtLeast(1.0)
            val position = scrubbing?.toDouble() ?: state.positionSec
            Slider(
                value = position.coerceIn(0.0, duration).toFloat(),
                onValueChange = { scrubbing = it; onInteract() },
                onValueChangeFinished = {
                    scrubbing?.let { controller.seekTo(it.toDouble()) }
                    scrubbing = null
                },
                valueRange = 0f..duration.toFloat(),
                colors = SliderDefaults.colors(
                    thumbColor = Skj.colors.accent,
                    activeTrackColor = Skj.colors.accent,
                    inactiveTrackColor = Color.White.copy(alpha = 0.3f),
                ),
            )
            Row(Modifier.fillMaxWidth()) {
                Text(formatClock(position), style = MaterialTheme.typography.labelMedium, color = Color.White)
                Spacer(Modifier.weight(1f))
                Text("-" + formatClock((duration - position).coerceAtLeast(0.0)), style = MaterialTheme.typography.labelMedium, color = Color.White)
            }
        }
    }
}

@Composable
private fun RoundControl(icon: androidx.compose.ui.graphics.vector.ImageVector, description: String, size: androidx.compose.ui.unit.Dp, onClick: () -> Unit) {
    Box(
        Modifier
            .size(size)
            .clip(CircleShape)
            .background(Color.Black.copy(alpha = 0.35f))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, description, tint = Color.White, modifier = Modifier.size(size * 0.6f))
    }
}

@Composable
private fun SkipPill(text: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.92f))
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, color = Color.Black, style = MaterialTheme.typography.labelLarge)
        Spacer(Modifier.width(6.dp))
        Icon(Icons.Rounded.SkipNext, null, tint = Color.Black, modifier = Modifier.size(20.dp))
    }
}

@Composable
private fun NextEpisodeCard(state: PlayerUiState, onPlay: () -> Unit, onDismiss: () -> Unit, modifier: Modifier = Modifier) {
    val next = state.nextEpisode ?: return
    Row(
        modifier
            .width(400.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(Skj.colors.glassStrong)
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SkjoldImage(
            Img.thumb(next, 400), next.title,
            Modifier
                .width(140.dp)
                .aspectRatio(16f / 9f)
                .clip(RoundedCornerShape(12.dp)),
        )
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(stringResource(R.string.next_episode).uppercase(), style = MaterialTheme.typography.labelSmall, color = Skj.colors.accent)
            Text(
                listOfNotNull(next.episodeCode(), next.title).joinToString(" · "),
                style = MaterialTheme.typography.titleSmall,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            state.nextCountdown?.let {
                Text(stringResource(R.string.starts_in, it), style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.7f))
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                SmallButton(stringResource(R.string.play_now), accent = true, onClick = onPlay)
                if (!state.ended) SmallButton(stringResource(R.string.watch_credits), accent = false, onClick = onDismiss)
            }
        }
    }
}

@Composable
private fun SmallButton(text: String, accent: Boolean, onClick: () -> Unit) {
    Box(
        Modifier
            .clip(CircleShape)
            .background(if (accent) Skj.colors.accent else Color.White.copy(alpha = 0.16f))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 8.dp),
    ) {
        Text(text, color = if (accent) Skj.colors.onAccent else Color.White, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun SidePanel(onClose: () -> Unit, content: @Composable () -> Unit) {
    Box(
        Modifier
            .fillMaxHeight()
            .width(360.dp)
            .background(Color(0xF0141418))
            .safeDrawingPadding(),
    ) {
        Column(Modifier.fillMaxSize().padding(top = 8.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                IconButton(onClick = onClose) { Icon(Icons.Rounded.Close, stringResource(R.string.close), tint = Color.White) }
            }
            content()
        }
    }
}

@Composable
private fun PanelHeader(text: String) {
    Text(
        text.uppercase(),
        style = MaterialTheme.typography.labelSmall,
        color = Color.White.copy(alpha = 0.6f),
        modifier = Modifier.padding(start = 20.dp, top = 12.dp, bottom = 6.dp),
    )
}

@Composable
private fun OptionRow(label: String, detail: String?, selected: Boolean, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 20.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.width(28.dp)) {
            if (selected) Icon(Icons.Rounded.Check, null, tint = Skj.colors.accent, modifier = Modifier.size(20.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(label, color = Color.White, style = MaterialTheme.typography.bodyLarge)
            detail?.let { Text(it, color = Color.White.copy(alpha = 0.6f), style = MaterialTheme.typography.bodySmall) }
        }
    }
}

@Composable
private fun TracksPanel(state: PlayerUiState, controller: PlayerController, onSearch: () -> Unit) {
    LazyColumn {
        if (state.audioTracks.size > 1) {
            item { PanelHeader(stringResource(R.string.audio)) }
            items(state.audioTracks) { t ->
                OptionRow(
                    label = t.title?.takeIf { it.isNotBlank() } ?: languageName(t.language),
                    detail = listOf(t.codec.uppercase(), channelLabel(t.channels)).joinToString(" · "),
                    selected = t.index == state.selectedAudioIndex,
                ) { controller.selectAudio(t.index) }
            }
        }
        item { PanelHeader(stringResource(R.string.subtitles)) }
        item { OptionRow(stringResource(R.string.off), null, state.selectedSubtitleId == null) { controller.selectSubtitle(null) } }
        items(state.subtitleTracks) { t ->
            OptionRow(
                label = PlayerController.subtitleLabel(t),
                detail = listOfNotNull(t.format.uppercase().takeIf { it.isNotBlank() }, t.source.takeIf { it != "embedded" }).joinToString(" · ").ifBlank { null },
                selected = t.id == state.selectedSubtitleId,
            ) { controller.selectSubtitle(t.id) }
        }
        val selected = state.subtitleTracks.firstOrNull { it.id == state.selectedSubtitleId }
        if (!state.offline && selected?.textBased == true) {
            item {
                Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
                    Text(
                        stringResource(R.string.subtitle_offset, String.format(Locale.forLanguageTag("nb-NO"), "%+.1f", state.subtitleOffsetMs / 1000.0)),
                        color = Color.White,
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    Spacer(Modifier.height(8.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        SmallButton("−1 s", false) { controller.adjustSubtitleOffset(-1000) }
                        SmallButton("−0,1", false) { controller.adjustSubtitleOffset(-100) }
                        SmallButton("+0,1", false) { controller.adjustSubtitleOffset(100) }
                        SmallButton("+1 s", false) { controller.adjustSubtitleOffset(1000) }
                    }
                    if (state.subtitleOffsetMs != 0) {
                        Spacer(Modifier.height(6.dp))
                        SmallButton(stringResource(R.string.reset), false) { controller.resetSubtitleOffset() }
                    }
                }
            }
        }
        if (!state.offline) {
            item { OptionRow(stringResource(R.string.search_subtitles), null, false, onSearch) }
        }
    }
}

@Composable
private fun QualityPanel(state: PlayerUiState, controller: PlayerController, onDone: () -> Unit) {
    var qualities by remember { mutableStateOf(Qualities.defaults) }
    LaunchedEffect(Unit) { qualities = Skjold.graph.repo.qualities() }
    val method = when (state.method) {
        "direct" -> stringResource(R.string.method_direct)
        "remux" -> stringResource(R.string.method_remux)
        else -> stringResource(R.string.method_transcode)
    }
    LazyColumn {
        item {
            Column(Modifier.padding(horizontal = 20.dp, vertical = 4.dp)) {
                Text(method + " · " + Qualities.label(state.quality), color = Color.White.copy(alpha = 0.7f), style = MaterialTheme.typography.bodySmall)
                state.transcodeReasons.forEach {
                    Text("• $it", color = Color.White.copy(alpha = 0.55f), style = MaterialTheme.typography.bodySmall)
                }
            }
        }
        item { PanelHeader(stringResource(R.string.quality)) }
        item {
            OptionRow(stringResource(R.string.quality_auto), Qualities.label(Skjold.graph.repo.preferredQuality()), state.qualityOverride == null) {
                controller.selectQuality(null); onDone()
            }
        }
        items(qualities) { q ->
            OptionRow(q.label, null, state.qualityOverride == q.id) { controller.selectQuality(q.id); onDone() }
        }
    }
}

@Composable
private fun SubtitleSearchPanel(state: PlayerUiState, controller: PlayerController, onDone: () -> Unit) {
    val graph = Skjold.graph
    val scope = rememberCoroutineScope()
    var results by remember { mutableStateOf<List<SubtitleSearchResult>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val itemId = state.itemId ?: return
    LaunchedEffect(itemId) {
        val prefs = graph.session.current.user?.preferences
        val langs = listOfNotNull(prefs?.subtitleLanguage, "nor", "eng").distinct()
        try {
            results = graph.repo.searchSubtitles(itemId, langs)
        } catch (e: Throwable) {
            error = e.userMessage()
        }
    }
    LazyColumn {
        item { PanelHeader(stringResource(R.string.search_subtitles)) }
        val list = results
        when {
            error != null -> item { Text(error ?: "", color = Color.White, modifier = Modifier.padding(20.dp)) }
            list == null || busy -> item {
                Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = Skj.colors.accent)
                }
            }
            list.isEmpty() -> item { Text(stringResource(R.string.no_results), color = Color.White, modifier = Modifier.padding(20.dp)) }
            else -> items(list) { r ->
                OptionRow(
                    label = r.release ?: r.fileName ?: r.id,
                    detail = listOfNotNull(
                        languageName(r.language),
                        r.provider,
                        r.downloads?.let { "$it nedl." },
                        if (r.hearingImpaired) "HI" else null,
                    ).joinToString(" · "),
                    selected = false,
                ) {
                    busy = true
                    scope.launch {
                        try {
                            val track = graph.repo.downloadSubtitle(itemId, r)
                            controller.onSubtitleAdded(track.id)
                            onDone()
                        } catch (e: Throwable) {
                            error = e.userMessage()
                        } finally {
                            busy = false
                        }
                    }
                }
            }
        }
    }
}

/** Landscape + hidden system bars + screen on while the player is visible. */
@Composable
private fun ImmersiveLandscape() {
    val context = LocalContext.current
    DisposableEffect(Unit) {
        val activity = context.findActivity()
        if (activity == null) {
            onDispose { }
        } else {
            val window = activity.window
            val insets = WindowCompat.getInsetsController(window, window.decorView)
            val previousOrientation = activity.requestedOrientation
            activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            insets.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            insets.hide(WindowInsetsCompat.Type.systemBars())
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            onDispose {
                insets.show(WindowInsetsCompat.Type.systemBars())
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                activity.requestedOrientation = previousOrientation
            }
        }
    }
}

private fun Context.findActivity(): Activity? {
    var c: Context? = this
    while (c is ContextWrapper) {
        if (c is Activity) return c
        c = c.baseContext
    }
    return null
}
