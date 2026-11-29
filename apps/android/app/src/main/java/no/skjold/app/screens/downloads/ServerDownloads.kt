package no.skjold.app.screens.downloads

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
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.screens.detail.ConfirmDialog
import no.skjold.app.ui.components.EmptyState
import no.skjold.app.ui.components.GlassSurface
import no.skjold.app.ui.components.LoadingBox
import no.skjold.app.ui.components.ProgressLine
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.components.SmallActionButton
import no.skjold.app.ui.components.StatusPill
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.ArrQueueItem
import no.skjold.core.model.ArrRequest
import no.skjold.core.model.text
import no.skjold.core.util.ArrLabels
import no.skjold.core.util.StatusTone
import no.skjold.core.util.formatBytes
import no.skjold.core.util.formatRuntime
import no.skjold.core.util.parseClock

/** «På serveren»: Sonarr/Radarr queue with progress (refreshed every 5 s) and the user's own requests. */
@Composable
internal fun ServerDownloads(navigator: Navigator) {
    val graph = Skjold.graph
    val session by graph.session.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    var queue by remember { mutableStateOf<List<ArrQueueItem>?>(null) }
    var requests by remember { mutableStateOf<List<ArrRequest>>(emptyList()) }
    var error by remember { mutableStateOf<String?>(null) }
    var toRemove by remember { mutableStateOf<ArrQueueItem?>(null) }
    var refreshTick by remember { mutableStateOf(0) }

    LaunchedEffect(refreshTick) {
        while (true) {
            try {
                queue = graph.repo.arrQueue()
                error = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (queue == null) error = e.userMessage()
            }
            requests = runCatching { graph.repo.arrRequests(mine = true) }.getOrDefault(requests)
            delay(5_000)
        }
    }

    Box(Modifier.fillMaxSize()) {
        val q = queue
        when {
            q == null && error == null -> LoadingBox()
            q == null -> EmptyState(error ?: "", null, Icons.Rounded.CloudDownload)
            q.isEmpty() && requests.isEmpty() -> EmptyState(
                stringResource(R.string.server_queue_empty_title),
                stringResource(R.string.server_queue_empty_message),
                Icons.Rounded.CloudDownload,
            )
            else -> LazyColumn(
                contentPadding = PaddingValues(start = Skj.gutter, end = Skj.gutter, top = 4.dp, bottom = 32.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (q.isNotEmpty()) {
                    item("queue-header") { Header(stringResource(R.string.server_queue)) }
                    items(q) { item ->
                        QueueRow(item, canRemove = session.isAdmin && item.idText != null, onRemove = { toRemove = item })
                    }
                }
                if (requests.isNotEmpty()) {
                    item("req-header") { Header(stringResource(R.string.my_requests)) }
                    items(requests) { r ->
                        RequestRow(
                            r,
                            trailing = {
                                val id = r.idText
                                if (r.isPending && id != null) {
                                    SmallActionButton(stringResource(R.string.cancel), {
                                        scope.launch {
                                            try {
                                                graph.repo.cancelRequest(id)
                                                requests = requests.filterNot { it.idText == id }
                                            } catch (e: CancellationException) {
                                                throw e
                                            } catch (e: Throwable) {
                                                snackbar.showSnackbar(e.userMessage())
                                            }
                                        }
                                    }, accent = false)
                                }
                            },
                        )
                    }
                }
            }
        }
        SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).padding(16.dp))
    }

    toRemove?.let { item ->
        ConfirmDialog(
            title = stringResource(R.string.server_queue_remove_title),
            message = stringResource(R.string.server_queue_remove_message, item.title),
            confirmText = stringResource(R.string.remove),
            onConfirm = {
                val id = item.idText ?: return@ConfirmDialog
                scope.launch {
                    try {
                        graph.repo.removeFromQueue(item.kind, id)
                        refreshTick++
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Throwable) {
                        snackbar.showSnackbar(e.userMessage())
                    }
                }
            },
            onDismiss = { toRemove = null },
        )
    }
}

@Composable
private fun Header(title: String) {
    Text(title, style = MaterialTheme.typography.titleLarge, color = Skj.colors.label, modifier = Modifier.padding(top = 12.dp, bottom = 2.dp))
}

/** "12 min" from Sonarr's "00:12:34" (or seconds). */
private fun timeLeftLabel(item: ArrQueueItem): String? {
    val raw = item.timeLeft.text() ?: return null
    val seconds = if (raw.contains(':')) {
        // Sonarr can send "1.02:03:04" (days.hh:mm:ss).
        val days = raw.substringBefore('.', "").takeIf { raw.indexOf('.') in 1 until raw.indexOf(':') }?.toDoubleOrNull() ?: 0.0
        val clock = if (days > 0) raw.substringAfter('.') else raw
        (parseClock(clock) ?: return null) + days * 86_400
    } else raw.toDoubleOrNull() ?: return null
    return formatRuntime(seconds)?.let { "$it igjen" }
}

@Composable
private fun QueueRow(item: ArrQueueItem, canRemove: Boolean, onRemove: () -> Unit) {
    val c = Skj.colors
    GlassSurface(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.width(52.dp).aspectRatio(2f / 3f).clip(RoundedCornerShape(8.dp))) {
                SkjoldImage(Skjold.graph.urls.image(item.posterUrl, 200), item.title, Modifier.fillMaxSize(), placeholderText = item.title.take(10))
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(item.title, style = MaterialTheme.typography.titleSmall, color = c.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val sub = listOfNotNull(item.subtitle, item.quality.text(), item.requestedBy?.let { "av $it" }).joinToString(" · ")
                if (sub.isNotBlank()) Text(sub, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.height(2.dp))
                ProgressLine(item.progress.toFloat(), Modifier.fillMaxWidth())
                val details = listOfNotNull(
                    "${(item.progress.coerceIn(0.0, 1.0) * 100).toInt()} %",
                    item.sizeLeft?.takeIf { it > 0 }?.let { formatBytes(it.toLong()) + " igjen" },
                    timeLeftLabel(item),
                    item.status?.takeIf { it.isNotBlank() && it != "downloading" }?.let { ArrLabels.status(it) },
                ).joinToString(" · ")
                Text(details, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, maxLines = 1)
            }
            if (canRemove) {
                IconButton(onClick = onRemove) { Icon(Icons.Rounded.Close, stringResource(R.string.remove), tint = c.secondaryLabel) }
            }
        }
    }
}

/** Shared by «Mine forespørsler» and the admin «Forespørsler» list. */
@Composable
internal fun RequestRow(r: ArrRequest, trailing: @Composable () -> Unit = {}, footer: (@Composable () -> Unit)? = null) {
    val c = Skj.colors
    GlassSurface(Modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                if (r.posterUrl != null) {
                    Box(Modifier.width(44.dp).aspectRatio(2f / 3f).clip(RoundedCornerShape(6.dp))) {
                        SkjoldImage(Skjold.graph.urls.image(r.posterUrl, 160), r.title, Modifier.fillMaxSize())
                    }
                    Spacer(Modifier.width(12.dp))
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(ArrLabels.requestTitle(r), style = MaterialTheme.typography.titleSmall, color = c.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    val sub = listOfNotNull(
                        ArrLabels.requestDetail(r),
                        r.requester?.let { "av $it" },
                        (r.createdAt ?: r.created)?.take(16)?.replace('T', ' '),
                    ).joinToString(" · ")
                    if (sub.isNotBlank()) Text(sub, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, maxLines = 2)
                    StatusPill(ArrLabels.requestStatus(r.status), ArrLabels.requestTone(r.status))
                    r.message?.takeIf { it.isNotBlank() && ArrLabels.requestTone(r.status) == StatusTone.Warning }?.let {
                        Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                    }
                }
                trailing()
            }
            footer?.invoke()
        }
    }
}
