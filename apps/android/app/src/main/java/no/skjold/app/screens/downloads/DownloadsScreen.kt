package no.skjold.app.screens.downloads

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.DownloadForOffline
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.screens.detail.ConfirmDialog
import no.skjold.app.ui.components.ChoiceChip
import no.skjold.app.ui.components.EmptyState
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.GlassSurface
import no.skjold.app.ui.components.LargeTitle
import no.skjold.app.ui.components.ProgressLine
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.download.OfflineItem
import no.skjold.core.download.OfflineStatus
import no.skjold.core.model.ItemType
import no.skjold.core.model.Qualities
import no.skjold.core.util.episodeCode
import no.skjold.core.util.formatBytes
import java.io.File

private enum class DownloadsTab { Device, Server }

/** «Nedlastinger»: offline copies on this device, and (with Sonarr/Radarr) the server's download queue. */
@Composable
fun DownloadsScreen(navigator: Navigator) {
    val session by Skjold.graph.session.state.collectAsStateWithLifecycle()
    var tab by rememberSaveable { mutableStateOf(DownloadsTab.Device) }
    val serverTab = session.arr != null
    Column(Modifier.fillMaxSize()) {
        LargeTitle(stringResource(R.string.tab_downloads)) {
            GlassIconButton(Icons.Rounded.Settings, stringResource(R.string.settings), onClick = { navigator.settings() })
        }
        if (serverTab) {
            Row(
                Modifier.padding(horizontal = Skj.gutter).padding(bottom = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ChoiceChip(stringResource(R.string.downloads_on_device), tab == DownloadsTab.Device, { tab = DownloadsTab.Device })
                ChoiceChip(stringResource(R.string.downloads_on_server), tab == DownloadsTab.Server, { tab = DownloadsTab.Server })
            }
        }
        if (serverTab && tab == DownloadsTab.Server) {
            ServerDownloads(navigator)
        } else {
            DeviceDownloads(navigator)
        }
    }
}

@Composable
private fun DeviceDownloads(navigator: Navigator) {
    val graph = Skjold.graph
    val scope = rememberCoroutineScope()
    val items by graph.downloads.items.collectAsStateWithLifecycle()
    var toDelete by remember { mutableStateOf<OfflineItem?>(null) }
    val used = remember(items) { graph.downloads.usedBytes() }

    // Movies first, then shows grouped by show title.
    val movies = items.filter { it.item.type != ItemType.EPISODE }.sortedBy { it.item.title }
    val shows = items.filter { it.item.type == ItemType.EPISODE }
        .groupBy { it.item.showTitle ?: it.item.title }
        .toSortedMap()
        .mapValues { (_, eps) -> eps.sortedWith(compareBy({ it.item.seasonNumber ?: 0 }, { it.item.episodeNumber ?: 0 })) }

    Column(Modifier.fillMaxSize()) {
        if (items.isEmpty()) {
            EmptyState(stringResource(R.string.downloads_empty_title), stringResource(R.string.downloads_empty_message), Icons.Rounded.DownloadForOffline)
            return@Column
        }
        Text(
            stringResource(R.string.storage_used, formatBytes(used), items.size),
            style = MaterialTheme.typography.bodySmall,
            color = Skj.colors.secondaryLabel,
            modifier = Modifier.padding(horizontal = Skj.gutter),
        )
        LazyColumn(
            contentPadding = PaddingValues(start = Skj.gutter, end = Skj.gutter, top = 12.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (movies.isNotEmpty()) {
                item { GroupHeader(stringResource(R.string.section_movies)) }
                items(movies, key = { it.itemId }) { d ->
                    DownloadRow(d, onPlay = { navigator.play(d.itemId, d.position.takeIf { it > 0 }, offline = true) },
                        onDelete = { toDelete = d }, onRetry = { graph.downloadManager.retry(d.itemId) })
                }
            }
            shows.forEach { (show, eps) ->
                item(key = "header-$show") { GroupHeader(show) }
                items(eps, key = { it.itemId }) { d ->
                    DownloadRow(d, onPlay = { navigator.play(d.itemId, d.position.takeIf { it > 0 }, offline = true) },
                        onDelete = { toDelete = d }, onRetry = { graph.downloadManager.retry(d.itemId) })
                }
            }
        }
    }

    toDelete?.let { d ->
        ConfirmDialog(
            title = stringResource(R.string.delete_download),
            message = stringResource(R.string.delete_download_message),
            confirmText = stringResource(R.string.delete),
            onConfirm = { scope.launch { graph.downloadManager.delete(d.itemId) } },
            onDismiss = { toDelete = null },
        )
    }
}

@Composable
private fun GroupHeader(title: String) {
    Text(title, style = MaterialTheme.typography.titleLarge, color = Skj.colors.label, modifier = Modifier.padding(top = 12.dp, bottom = 2.dp))
}

@Composable
private fun DownloadRow(d: OfflineItem, onPlay: () -> Unit, onDelete: () -> Unit, onRetry: () -> Unit) {
    val c = Skj.colors
    GlassSurface(Modifier.fillMaxWidth()) {
        Row(
            Modifier
                .fillMaxWidth()
                .clickable(enabled = d.isCompleted, onClick = onPlay)
                .padding(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val image: Any? = (d.thumbFile ?: d.posterFile)?.let { File(it) }
                ?: Skjold.graph.urls.image(d.item.thumbUrl ?: d.item.posterUrl, 300)
            Box(
                Modifier
                    .width(if (d.item.type == ItemType.EPISODE) 112.dp else 60.dp)
                    .aspectRatio(if (d.item.type == ItemType.EPISODE) 16f / 9f else 2f / 3f)
                    .clip(RoundedCornerShape(8.dp)),
            ) {
                SkjoldImage(image, d.item.title, Modifier.fillMaxSize())
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                val title = if (d.item.type == ItemType.EPISODE) listOfNotNull(d.item.episodeCode(), d.item.title).joinToString(" · ") else d.item.title
                Text(title, style = MaterialTheme.typography.titleSmall, color = c.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                val status = when (d.status) {
                    OfflineStatus.QUEUED -> stringResource(R.string.dl_queued)
                    OfflineStatus.PREPARING -> stringResource(R.string.dl_preparing, (d.progress * 100).toInt())
                    OfflineStatus.DOWNLOADING -> stringResource(
                        R.string.dl_downloading,
                        formatBytes(d.bytesDownloaded),
                        formatBytes(d.totalBytes),
                    )
                    OfflineStatus.FAILED -> stringResource(R.string.dl_failed, d.error ?: "")
                    else -> stringResource(R.string.dl_ready, Qualities.label(d.quality), formatBytes(d.totalBytes ?: d.bytesDownloaded))
                }
                Text(status, style = MaterialTheme.typography.bodySmall, color = if (d.status == OfflineStatus.FAILED) MaterialTheme.colorScheme.error else c.secondaryLabel, maxLines = 2)
                if (d.isActive) {
                    Spacer(Modifier.height(4.dp))
                    ProgressLine(d.progress.toFloat(), Modifier.fillMaxWidth())
                }
            }
            if (d.status == OfflineStatus.FAILED) {
                IconButton(onClick = onRetry) { Icon(Icons.Rounded.Refresh, stringResource(R.string.retry), tint = c.accent) }
            }
            IconButton(onClick = onDelete) { Icon(Icons.Rounded.Delete, stringResource(R.string.delete), tint = c.secondaryLabel) }
        }
    }
}
