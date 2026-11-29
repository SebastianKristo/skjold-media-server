package no.skjold.app.screens.arr

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import no.skjold.app.R
import no.skjold.app.ui.components.GlassSurface
import no.skjold.app.ui.components.SmallActionButton
import no.skjold.app.ui.theme.Skj
import no.skjold.core.model.ArrEpisode

/** «Manglende episoder» on a show's detail page: aired episodes missing from Skjold, each with «Last ned». */
@Composable
fun MissingEpisodesSection(
    episodes: List<ArrEpisode>,
    busy: Set<String>,
    requested: Set<String>,
    onDownload: (List<ArrEpisode>) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (episodes.isEmpty()) return
    val c = Skj.colors
    var showAll by remember { mutableStateOf(false) }
    val open = episodes.filter { it.code !in requested }
    Column(modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().padding(top = 20.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(stringResource(R.string.arr_missing_episodes), style = MaterialTheme.typography.titleLarge, color = c.label)
                Text(
                    stringResource(R.string.arr_missing_count, episodes.size),
                    style = MaterialTheme.typography.bodySmall,
                    color = c.secondaryLabel,
                )
            }
            if (open.size > 1) {
                SmallActionButton(
                    stringResource(R.string.arr_download_all_missing),
                    { onDownload(open) },
                    busy = open.any { it.code in busy },
                )
            }
        }
        GlassSurface(Modifier.fillMaxWidth()) {
            Column(Modifier.padding(end = 10.dp)) {
                val shown = if (showAll) episodes else episodes.take(8)
                shown.forEachIndexed { index, ep ->
                    EpisodeRequestRow(
                        ep,
                        busy = ep.code in busy,
                        requested = ep.code in requested,
                        onDownload = { onDownload(listOf(ep)) },
                    )
                    if (index < shown.lastIndex) HorizontalDivider(color = c.separator, modifier = Modifier.padding(start = 16.dp))
                }
                if (episodes.size > 8) {
                    TextButton(onClick = { showAll = !showAll }, modifier = Modifier.padding(start = 4.dp)) {
                        Text(
                            if (showAll) stringResource(R.string.arr_show_fewer) else stringResource(R.string.arr_show_all, episodes.size),
                            color = c.accent,
                            fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }
        }
    }
}
