package no.skjold.app.screens.arr

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.ui.components.AccentButton
import no.skjold.app.ui.components.ChoiceChip
import no.skjold.app.ui.components.GlassButton
import no.skjold.app.ui.components.SmallActionButton
import no.skjold.app.ui.components.StatusPill
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.ArrEpisode
import no.skjold.core.model.ArrSeason
import no.skjold.core.model.ArrShowDetail
import no.skjold.core.model.ArrStatus
import no.skjold.core.model.ArrTime
import no.skjold.core.model.EpisodeRef
import no.skjold.core.model.SeasonSelection
import no.skjold.core.util.ArrLabels
import no.skjold.core.util.CalendarDates

private enum class SeasonMode { All, Future, Pick }

/**
 * Request sheet for a show: «Alle» seasons, «Kun nye» (future episodes) or picked seasons, plus «Last ned» per episode.
 * [onRequested] gets the snackbar text and whether something was requested.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShowRequestSheet(
    tvdbId: Long,
    title: String,
    fallbackSeasonCount: Int,
    libraryItemId: String?,
    onOpenLibrary: (String) -> Unit,
    onDismiss: () -> Unit,
    onRequested: (message: String, requested: Boolean) -> Unit,
) {
    val c = Skj.colors
    val repo = Skjold.graph.repo
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var detail by remember { mutableStateOf<ArrShowDetail?>(null) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var mode by remember { mutableStateOf(SeasonMode.All) }
    var picked by remember { mutableStateOf(setOf<Int>()) }
    var expanded by remember { mutableStateOf<Int?>(null) }
    var busy by remember { mutableStateOf(false) }
    var busyEpisodes by remember { mutableStateOf(setOf<String>()) }
    var requestedEpisodes by remember { mutableStateOf(setOf<String>()) }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(tvdbId) {
        try {
            detail = repo.arrShow(tvdbId)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            loadError = e.userMessage()
        }
    }

    val seasons: List<ArrSeason> = detail?.allSeasons()?.takeIf { it.isNotEmpty() }
        ?: (1..fallbackSeasonCount.coerceAtLeast(0)).map { ArrSeason(seasonNumber = it) }

    fun submit() {
        val selection = when (mode) {
            SeasonMode.All -> SeasonSelection.All
            SeasonMode.Future -> SeasonSelection.Future
            SeasonMode.Pick -> SeasonSelection.Seasons(picked.toList())
        }
        busy = true
        error = null
        scope.launch {
            try {
                val request = repo.requestShow(tvdbId, selection)
                onRequested(ArrLabels.requestCreated(request), true)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                busy = false
            }
        }
    }

    fun requestEpisode(ep: ArrEpisode) {
        val key = ep.code
        busyEpisodes = busyEpisodes + key
        error = null
        scope.launch {
            try {
                repo.requestEpisodes(tvdbId, listOf(EpisodeRef(ep.seasonNumber, ep.episodeNumber)))
                requestedEpisodes = requestedEpisodes + key
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                busyEpisodes = busyEpisodes - key
            }
        }
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState, containerColor = c.glassStrong) {
        Column(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .navigationBarsPadding()
                .padding(bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(title, style = MaterialTheme.typography.headlineSmall, color = c.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
            val meta = listOfNotNull(detail?.year?.toString(), detail?.network).joinToString(" · ")
            if (meta.isNotBlank()) Text(meta, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel)
            detail?.status?.let { StatusPill(ArrLabels.status(it), ArrLabels.tone(it)) }

            Text(stringResource(R.string.arr_what_to_download), style = MaterialTheme.typography.titleSmall, color = c.label)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                ChoiceChip(stringResource(R.string.arr_all_seasons), mode == SeasonMode.All, { mode = SeasonMode.All })
                ChoiceChip(stringResource(R.string.arr_only_new), mode == SeasonMode.Future, { mode = SeasonMode.Future })
                if (seasons.isNotEmpty()) {
                    ChoiceChip(stringResource(R.string.arr_pick_seasons), mode == SeasonMode.Pick, { mode = SeasonMode.Pick })
                }
            }
            Text(
                stringResource(
                    when (mode) {
                        SeasonMode.All -> R.string.arr_all_seasons_help
                        SeasonMode.Future -> R.string.arr_only_new_help
                        SeasonMode.Pick -> R.string.arr_pick_seasons_help
                    },
                ),
                style = MaterialTheme.typography.bodySmall,
                color = c.secondaryLabel,
            )

            if (detail == null && loadError == null) {
                Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = c.accent, strokeWidth = 2.5.dp, modifier = Modifier.size(26.dp))
                }
            }
            loadError?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }

            if (seasons.isNotEmpty()) {
                LazyColumn(Modifier.fillMaxWidth().heightIn(max = 380.dp)) {
                    items(seasons, key = { "season-${it.seasonNumber}" }) { season ->
                        Column {
                            SeasonRow(
                                season = season,
                                checked = mode == SeasonMode.Pick && season.seasonNumber in picked,
                                showCheckbox = mode == SeasonMode.Pick,
                                expanded = expanded == season.seasonNumber,
                                onToggleCheck = {
                                    mode = SeasonMode.Pick
                                    picked = if (season.seasonNumber in picked) picked - season.seasonNumber else picked + season.seasonNumber
                                },
                                onToggleExpand = { expanded = if (expanded == season.seasonNumber) null else season.seasonNumber },
                            )
                            if (expanded == season.seasonNumber) {
                                if (season.episodes.isEmpty()) {
                                    Text(
                                        stringResource(R.string.arr_no_episode_info),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = c.secondaryLabel,
                                        modifier = Modifier.padding(start = 16.dp, bottom = 8.dp),
                                    )
                                }
                                season.episodes.forEach { ep ->
                                    EpisodeRequestRow(
                                        ep,
                                        busy = ep.code in busyEpisodes,
                                        requested = ep.code in requestedEpisodes,
                                        onDownload = { requestEpisode(ep) },
                                    )
                                }
                            }
                            HorizontalDivider(color = c.separator)
                        }
                    }
                }
            }

            error?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                val lib = libraryItemId ?: detail?.libraryItemId
                if (lib != null) {
                    GlassButton(stringResource(R.string.arr_open), onClick = { onOpenLibrary(lib) })
                }
                AccentButton(
                    text = if (busy) stringResource(R.string.loading) else stringResource(R.string.download),
                    icon = Icons.Rounded.Download,
                    enabled = !busy && (mode != SeasonMode.Pick || picked.isNotEmpty()),
                    onClick = { submit() },
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@Composable
private fun SeasonRow(
    season: ArrSeason,
    checked: Boolean,
    showCheckbox: Boolean,
    expanded: Boolean,
    onToggleCheck: () -> Unit,
    onToggleExpand: () -> Unit,
) {
    val c = Skj.colors
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onToggleCheck)
            .padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (showCheckbox) {
            Checkbox(
                checked = checked,
                onCheckedChange = { onToggleCheck() },
                colors = CheckboxDefaults.colors(checkedColor = c.accent, checkmarkColor = c.onAccent),
            )
        } else {
            Spacer(Modifier.width(12.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(
                if (season.seasonNumber == 0) stringResource(R.string.arr_specials) else stringResource(R.string.arr_season_n, season.seasonNumber),
                style = MaterialTheme.typography.bodyLarge,
                color = c.label,
            )
            val eps = season.episodes
            if (eps.isNotEmpty()) {
                val have = eps.count { it.isAvailable }
                Text(
                    stringResource(R.string.arr_season_summary, have, eps.size),
                    style = MaterialTheme.typography.bodySmall,
                    color = c.secondaryLabel,
                )
            } else if (season.episodeCount != null) {
                Text(stringResource(R.string.arr_episode_count, season.episodeCount ?: 0), style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel)
            }
        }
        IconButton(onClick = onToggleExpand) {
            Icon(
                if (expanded) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown,
                contentDescription = stringResource(R.string.arr_show_episodes),
                tint = c.secondaryLabel,
            )
        }
    }
}

@Composable
internal fun EpisodeRequestRow(ep: ArrEpisode, busy: Boolean, requested: Boolean, onDownload: () -> Unit, modifier: Modifier = Modifier) {
    val c = Skj.colors
    Row(
        modifier
            .fillMaxWidth()
            .padding(start = 16.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                listOf(ep.code, ep.title).filter { it.isNotBlank() }.joinToString(" · "),
                style = MaterialTheme.typography.bodyMedium,
                color = c.label,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val aired = ArrTime.parseMillis(ep.airDateUtc ?: ep.airDate)
            val status = if (requested) ArrStatus.REQUESTED else ep.status
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                StatusPill(ArrLabels.status(status, ep.progress), ArrLabels.tone(status))
                if (aired != null) {
                    Text(CalendarDates.dayTitle(CalendarDates.localDate(aired)), style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel)
                }
            }
        }
        val canDownload = !requested && !ep.isAvailable && ep.status != ArrStatus.DOWNLOADING && ep.status != ArrStatus.QUEUED
        if (canDownload) {
            SmallActionButton(stringResource(R.string.download), onDownload, busy = busy, accent = false)
        }
    }
}
