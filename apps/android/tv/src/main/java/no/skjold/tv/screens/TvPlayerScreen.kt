package no.skjold.tv.screens

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.HighQuality
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.Subtitles
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import kotlinx.coroutines.delay
import no.skjold.core.model.Qualities
import no.skjold.core.model.SegmentType
import no.skjold.core.util.channelLabel
import no.skjold.core.util.episodeCode
import no.skjold.core.util.formatClock
import no.skjold.core.util.languageName
import no.skjold.player.PlayerController
import no.skjold.player.PlayerSurface
import no.skjold.player.PlayerUiState
import no.skjold.player.PlayerViewModel
import no.skjold.tv.R
import no.skjold.tv.TvNavigator
import no.skjold.tv.ui.TvButton
import no.skjold.tv.ui.TvColors
import no.skjold.tv.ui.TvIconButton
import no.skjold.tv.ui.TvImage
import no.skjold.tv.ui.TvImg
import no.skjold.tv.ui.TvListRow

private enum class TvPanel { None, Tracks, Quality }

@Composable
fun TvPlayerScreen(itemId: String, startPosition: Double?, navigator: TvNavigator) {
    val vm: PlayerViewModel = viewModel()
    val controller = vm.controller
    LaunchedEffect(itemId) { vm.loadOnce(itemId, startPosition, false) }
    val state by controller.state.collectAsStateWithLifecycle()

    var controlsVisible by remember { mutableStateOf(true) }
    var panel by remember { mutableStateOf(TvPanel.None) }
    var interaction by remember { mutableIntStateOf(0) }
    val rootFocus = remember { FocusRequester() }
    val playFocus = remember { FocusRequester() }
    val skipFocus = remember { FocusRequester() }
    val nextFocus = remember { FocusRequester() }
    val panelFocus = remember { FocusRequester() }

    KeepScreenOn()
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { controller.pause() }
    BackHandler {
        if (panel != TvPanel.None) {
            panel = TvPanel.None
        } else if (controlsVisible) {
            controlsVisible = false
        } else {
            navigator.back()
        }
    }

    // Auto-hide.
    LaunchedEffect(controlsVisible, interaction, state.isPlaying, panel) {
        if (controlsVisible && state.isPlaying && panel == TvPanel.None) {
            delay(5_000)
            controlsVisible = false
        }
    }
    // Focus management: skip/next overlays steal focus, otherwise controls or the key catcher.
    val skipVisible = state.skipSegment != null && !state.showNextCard
    LaunchedEffect(controlsVisible, panel, skipVisible, state.showNextCard) {
        delay(30)
        runCatching {
            when {
                panel != TvPanel.None -> panelFocus.requestFocus()
                state.showNextCard -> nextFocus.requestFocus()
                skipVisible -> skipFocus.requestFocus()
                controlsVisible -> playFocus.requestFocus()
                else -> rootFocus.requestFocus()
            }
        }
    }
    LaunchedEffect(state.ended, state.nextEpisode) {
        if (state.ended && state.nextEpisode == null) navigator.back()
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                interaction++
                when (event.key) {
                    Key.MediaPlayPause -> { controller.togglePlayPause(); controlsVisible = true; true }
                    Key.MediaPlay -> { controller.play(); true }
                    Key.MediaPause -> { controller.pause(); controlsVisible = true; true }
                    Key.MediaFastForward -> { controller.seekBy(30.0); controlsVisible = true; true }
                    Key.MediaRewind -> { controller.seekBy(-30.0); controlsVisible = true; true }
                    Key.MediaNext -> { controller.playNext(); true }
                    else -> false
                }
            },
    ) {
        PlayerSurface(controller.player, Modifier.fillMaxSize())

        // Invisible key catcher, focused while the controls are hidden.
        Box(
            Modifier
                .fillMaxSize()
                .focusRequester(rootFocus)
                .onKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onKeyEvent false
                    when (event.key) {
                        Key.DirectionLeft -> { controller.seekBy(-10.0); controlsVisible = true; true }
                        Key.DirectionRight -> { controller.seekBy(10.0); controlsVisible = true; true }
                        Key.DirectionCenter, Key.Enter, Key.NumPadEnter, Key.DirectionUp, Key.DirectionDown -> {
                            controlsVisible = true
                            true
                        }
                        else -> false
                    }
                }
                .focusable(),
        )

        if (state.loading || state.isBuffering) {
            Text(stringResource(R.string.loading), color = Color.White.copy(alpha = 0.8f), modifier = Modifier.align(Alignment.Center))
        }

        AnimatedVisibility(controlsVisible && panel == TvPanel.None, enter = fadeIn(), exit = fadeOut(), modifier = Modifier.fillMaxSize()) {
            TvControls(
                state, controller, playFocus,
                onTracks = { panel = TvPanel.Tracks },
                onQuality = { panel = TvPanel.Quality },
            )
        }

        if (skipVisible) {
            TvButton(
                stringResource(if (state.skipSegment?.type == SegmentType.RECAP) R.string.skip_recap else R.string.skip_intro),
                onClick = { controller.skipSegment() },
                icon = Icons.Rounded.SkipNext,
                accent = true,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(end = 80.dp, bottom = if (controlsVisible) 200.dp else 64.dp)
                    .focusRequester(skipFocus),
            )
        }

        if (state.showNextCard && state.nextEpisode != null) {
            TvNextCard(
                state, nextFocus,
                onPlay = { controller.playNext() },
                onDismiss = { controller.dismissNext() },
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(end = 80.dp, bottom = 64.dp),
            )
        }

        if (panel != TvPanel.None) {
            Box(
                Modifier
                    .align(Alignment.CenterEnd)
                    .fillMaxHeight()
                    .width(440.dp)
                    .background(Color(0xF0141418)),
            ) {
                when (panel) {
                    TvPanel.Tracks -> TracksPanel(state, controller, panelFocus)
                    TvPanel.Quality -> QualityPanel(state, controller, panelFocus) { panel = TvPanel.None }
                    TvPanel.None -> Unit
                }
            }
        }

        state.error?.let { err ->
            Column(
                Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(20.dp))
                    .background(TvColors.glassStrong)
                    .padding(32.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Text(err, style = MaterialTheme.typography.titleMedium, color = Color.White)
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    TvButton(stringResource(R.string.retry), onClick = { controller.retry() }, accent = true)
                    TvButton(stringResource(R.string.close), onClick = { navigator.back() })
                }
            }
        }
    }
}

@Composable
private fun TvControls(
    state: PlayerUiState,
    controller: PlayerController,
    playFocus: FocusRequester,
    onTracks: () -> Unit,
    onQuality: () -> Unit,
) {
    Box(
        Modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    0f to Color.Black.copy(alpha = 0.6f),
                    0.25f to Color.Transparent,
                    0.6f to Color.Transparent,
                    1f to Color.Black.copy(alpha = 0.85f),
                ),
            ),
    ) {
        Column(Modifier.align(Alignment.TopStart).padding(horizontal = 80.dp, vertical = 40.dp)) {
            Text(state.title, style = MaterialTheme.typography.headlineMedium, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            state.subtitle?.let { Text(it, style = MaterialTheme.typography.titleMedium, color = Color.White.copy(alpha = 0.7f)) }
        }
        Column(
            Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .padding(horizontal = 80.dp, vertical = 40.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            SeekBar(state, controller)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                TvIconButton(Icons.Rounded.Replay10, stringResource(R.string.rewind_10), onClick = { controller.seekBy(-10.0) })
                TvIconButton(
                    if (state.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                    stringResource(if (state.isPlaying) R.string.pause else R.string.play),
                    onClick = { controller.togglePlayPause() },
                    size = 68.dp,
                    modifier = Modifier.focusRequester(playFocus),
                )
                TvIconButton(Icons.Rounded.Forward10, stringResource(R.string.forward_10), onClick = { controller.seekBy(10.0) })
                Spacer(Modifier.weight(1f))
                TvButton(stringResource(R.string.audio_and_subtitles), onClick = onTracks, icon = Icons.Rounded.Subtitles)
                TvButton(Qualities.label(state.qualityOverride ?: state.quality), onClick = onQuality, icon = Icons.Rounded.HighQuality)
                if (state.nextEpisode != null) {
                    TvButton(stringResource(R.string.next_episode), onClick = { controller.playNext() }, icon = Icons.Rounded.SkipNext)
                }
            }
        }
    }
}

/** Focusable scrubber: ◀ / ▶ seek 10 s while focused. */
@Composable
private fun SeekBar(state: PlayerUiState, controller: PlayerController) {
    var focused by remember { mutableStateOf(false) }
    val duration = state.durationSec.coerceAtLeast(1.0)
    val progress = (state.positionSec / duration).toFloat().coerceIn(0f, 1f)
    val buffered = (state.bufferedSec / duration).toFloat().coerceIn(0f, 1f)
    Column {
        Box(
            Modifier
                .fillMaxWidth()
                .height(if (focused) 10.dp else 6.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.25f))
                .then(if (focused) Modifier.border(2.dp, TvColors.accent, CircleShape) else Modifier)
                .onFocusChanged { focused = it.isFocused }
                .onKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onKeyEvent false
                    when (event.key) {
                        Key.DirectionLeft -> { controller.seekBy(-10.0); true }
                        Key.DirectionRight -> { controller.seekBy(10.0); true }
                        Key.DirectionCenter, Key.Enter -> { controller.togglePlayPause(); true }
                        else -> false
                    }
                }
                .focusable(),
        ) {
            Box(Modifier.fillMaxWidth(buffered).fillMaxHeight().background(Color.White.copy(alpha = 0.25f)))
            Box(Modifier.fillMaxWidth(progress).fillMaxHeight().clip(CircleShape).background(TvColors.accent))
        }
        Row(Modifier.fillMaxWidth().padding(top = 8.dp)) {
            Text(formatClock(state.positionSec), color = Color.White, style = MaterialTheme.typography.labelLarge)
            Spacer(Modifier.weight(1f))
            Text("-" + formatClock((duration - state.positionSec).coerceAtLeast(0.0)), color = Color.White, style = MaterialTheme.typography.labelLarge)
        }
    }
}

@Composable
private fun TvNextCard(state: PlayerUiState, focus: FocusRequester, onPlay: () -> Unit, onDismiss: () -> Unit, modifier: Modifier) {
    val next = state.nextEpisode ?: return
    Row(
        modifier
            .width(620.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(TvColors.glassStrong)
            .padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TvImage(TvImg.thumb(next, 480), next.title, Modifier.width(220.dp).aspectRatio(16f / 9f).clip(RoundedCornerShape(12.dp)))
        Spacer(Modifier.width(16.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.next_episode).uppercase(), style = MaterialTheme.typography.labelSmall, color = TvColors.accent)
            Text(listOfNotNull(next.episodeCode(), next.title).joinToString(" · "), style = MaterialTheme.typography.titleMedium, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
            state.nextCountdown?.let { Text(stringResource(R.string.starts_in, it), style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.7f)) }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                TvButton(stringResource(R.string.play_now), onClick = onPlay, accent = true, modifier = Modifier.focusRequester(focus))
                if (!state.ended) TvButton(stringResource(R.string.watch_credits), onClick = onDismiss)
            }
        }
    }
}

@Composable
private fun TracksPanel(state: PlayerUiState, controller: PlayerController, focus: FocusRequester) {
    LazyColumn(contentPadding = PaddingValues(24.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        item { PanelHeader(stringResource(R.string.subtitles)) }
        item {
            TvListRow(stringResource(R.string.off), selected = state.selectedSubtitleId == null, onClick = { controller.selectSubtitle(null) }, modifier = Modifier.focusRequester(focus))
        }
        itemsIndexed(state.subtitleTracks) { _, t ->
            TvListRow(PlayerController.subtitleLabel(t), t.format.uppercase(), selected = t.id == state.selectedSubtitleId, onClick = { controller.selectSubtitle(t.id) })
        }
        val sel = state.subtitleTracks.firstOrNull { it.id == state.selectedSubtitleId }
        if (!state.offline && sel?.textBased == true) {
            item {
                Column(Modifier.padding(horizontal = 18.dp, vertical = 8.dp)) {
                    Text(
                        stringResource(R.string.subtitle_offset, String.format(java.util.Locale.forLanguageTag("nb-NO"), "%+.1f", state.subtitleOffsetMs / 1000.0)),
                        color = Color.White, style = MaterialTheme.typography.bodyMedium,
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 8.dp)) {
                        TvButton("−0,5", onClick = { controller.adjustSubtitleOffset(-500) })
                        TvButton("−0,1", onClick = { controller.adjustSubtitleOffset(-100) })
                        TvButton("+0,1", onClick = { controller.adjustSubtitleOffset(100) })
                        TvButton("+0,5", onClick = { controller.adjustSubtitleOffset(500) })
                    }
                }
            }
        }
        if (state.audioTracks.size > 1) {
            item { PanelHeader(stringResource(R.string.audio)) }
            itemsIndexed(state.audioTracks) { _, t ->
                TvListRow(
                    t.title?.takeIf { it.isNotBlank() } ?: languageName(t.language),
                    "${t.codec.uppercase()} ${channelLabel(t.channels)}",
                    selected = t.index == state.selectedAudioIndex,
                    onClick = { controller.selectAudio(t.index) },
                )
            }
        }
    }
}

@Composable
private fun QualityPanel(state: PlayerUiState, controller: PlayerController, focus: FocusRequester, onDone: () -> Unit) {
    var qualities by remember { mutableStateOf(Qualities.defaults) }
    LaunchedEffect(Unit) { qualities = no.skjold.core.Skjold.graph.repo.qualities() }
    val method = when (state.method) {
        "direct" -> stringResource(R.string.method_direct)
        "remux" -> stringResource(R.string.method_remux)
        else -> stringResource(R.string.method_transcode)
    }
    LazyColumn(contentPadding = PaddingValues(24.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        item { PanelHeader(stringResource(R.string.quality)) }
        item {
            Column(Modifier.padding(horizontal = 18.dp, vertical = 4.dp)) {
                Text(method, color = Color.White.copy(alpha = 0.7f), style = MaterialTheme.typography.bodySmall)
                state.transcodeReasons.forEach { Text("• $it", color = Color.White.copy(alpha = 0.55f), style = MaterialTheme.typography.bodySmall) }
            }
        }
        item {
            TvListRow(
                stringResource(R.string.quality_auto), Qualities.label(no.skjold.core.Skjold.graph.repo.preferredQuality()),
                selected = state.qualityOverride == null,
                onClick = { controller.selectQuality(null); onDone() },
                modifier = Modifier.focusRequester(focus),
            )
        }
        itemsIndexed(qualities) { _, q ->
            TvListRow(q.label, selected = state.qualityOverride == q.id, onClick = { controller.selectQuality(q.id); onDone() })
        }
    }
}

@Composable
private fun PanelHeader(text: String) {
    Text(text.uppercase(), style = MaterialTheme.typography.labelSmall, color = Color.White.copy(alpha = 0.6f), modifier = Modifier.padding(start = 18.dp, top = 16.dp, bottom = 6.dp))
}

@Composable
private fun KeepScreenOn() {
    val context = LocalContext.current
    DisposableEffect(Unit) {
        val window = context.findActivity()?.window
        window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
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
