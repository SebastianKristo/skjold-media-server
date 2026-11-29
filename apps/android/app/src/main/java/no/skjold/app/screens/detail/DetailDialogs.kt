package no.skjold.app.screens.detail

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.ui.components.ChoiceChip
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.components.SkjoldTextField
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.IdentifyResult
import no.skjold.core.model.ItemDetail
import no.skjold.core.model.Quality
import no.skjold.core.model.SegmentInput
import no.skjold.core.model.SegmentType
import no.skjold.core.util.formatClock
import no.skjold.core.util.parseClock

@Composable
fun SkjoldAlertDialog(
    title: String,
    onDismiss: () -> Unit,
    confirmText: String?,
    onConfirm: () -> Unit,
    confirmEnabled: Boolean = true,
    dismissText: String = stringResource(R.string.cancel),
    content: @Composable () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = Skj.colors.glassStrong,
        shape = RoundedCornerShape(20.dp),
        title = { Text(title, style = MaterialTheme.typography.titleLarge) },
        text = content,
        confirmButton = {
            if (confirmText != null) {
                TextButton(onClick = onConfirm, enabled = confirmEnabled) { Text(confirmText, color = Skj.colors.accent, fontWeight = FontWeight.SemiBold) }
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(dismissText, color = Skj.colors.label) } },
    )
}

@Composable
fun ConfirmDialog(title: String, message: String, confirmText: String, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    SkjoldAlertDialog(title, onDismiss, confirmText, onConfirm = {
        onConfirm()
        onDismiss()
    }) {
        Text(message, style = MaterialTheme.typography.bodyMedium)
    }
}

/** Quality chooser shown before downloading. */
@Composable
fun QualityDialog(title: String, initial: String, onDismiss: () -> Unit, onPick: (Quality) -> Unit) {
    var qualities by remember { mutableStateOf<List<Quality>>(emptyList()) }
    var selected by remember { mutableStateOf(initial) }
    LaunchedEffect(Unit) { qualities = Skjold.graph.repo.qualities() }

    SkjoldAlertDialog(
        title = title,
        onDismiss = onDismiss,
        confirmText = stringResource(R.string.download),
        confirmEnabled = qualities.any { it.id == selected },
        onConfirm = {
            qualities.firstOrNull { it.id == selected }?.let(onPick)
            onDismiss()
        },
    ) {
        if (qualities.isEmpty()) {
            Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = Skj.colors.accent)
            }
        } else {
            LazyColumn(Modifier.heightIn(max = 380.dp)) {
                items(qualities) { q ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .clickable { selected = q.id }
                            .padding(vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        RadioButton(
                            selected = selected == q.id,
                            onClick = { selected = q.id },
                            colors = RadioButtonDefaults.colors(selectedColor = Skj.colors.accent),
                        )
                        Column {
                            Text(q.label, style = MaterialTheme.typography.bodyLarge)
                            if (q.id == "original") {
                                Text(stringResource(R.string.quality_original_hint), style = MaterialTheme.typography.bodySmall, color = Skj.colors.secondaryLabel)
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Admin: search TMDB and re-match the item ("Korriger treff"). */
@Composable
fun IdentifyDialog(item: ItemDetail, onDismiss: () -> Unit, onPick: (IdentifyResult) -> Unit) {
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf(item.showTitle?.takeIf { item.type == "episode" } ?: item.title) }
    var year by remember { mutableStateOf(item.year?.toString().orEmpty()) }
    var results by remember { mutableStateOf<List<IdentifyResult>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var picked by remember { mutableStateOf<IdentifyResult?>(null) }

    fun search() {
        loading = true
        error = null
        scope.launch {
            try {
                results = Skjold.graph.repo.identifySearch(item.id, query, year.toIntOrNull())
                if (results.isEmpty()) error = null
            } catch (e: Throwable) {
                error = e.userMessage()
            } finally {
                loading = false
            }
        }
    }
    LaunchedEffect(Unit) { search() }

    SkjoldAlertDialog(
        title = stringResource(R.string.fix_match),
        onDismiss = onDismiss,
        confirmText = stringResource(R.string.use_this_match),
        confirmEnabled = picked != null,
        onConfirm = {
            picked?.let(onPick)
            onDismiss()
        },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            SkjoldTextField(query, { query = it }, stringResource(R.string.title), imeAction = ImeAction.Search, onDone = { search() })
            Row(verticalAlignment = Alignment.CenterVertically) {
                SkjoldTextField(
                    year, { year = it.filter(Char::isDigit).take(4) }, stringResource(R.string.year),
                    keyboardType = KeyboardType.Number, imeAction = ImeAction.Search, onDone = { search() },
                    modifier = Modifier.width(120.dp),
                )
                Spacer(Modifier.width(12.dp))
                ChoiceChip(stringResource(R.string.search), false, { search() })
            }
            when {
                loading -> Box(Modifier.fillMaxWidth().height(80.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = Skj.colors.accent)
                }
                error != null -> Text(error ?: "", color = MaterialTheme.colorScheme.error)
                results.isEmpty() -> Text(stringResource(R.string.no_results), color = Skj.colors.secondaryLabel)
                else -> LazyColumn(Modifier.heightIn(max = 340.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(results) { r ->
                        val isPicked = picked?.tmdbId == r.tmdbId
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .clickable { picked = r }
                                .padding(4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            SkjoldImage(
                                r.posterUrl, r.title,
                                Modifier
                                    .size(width = 48.dp, height = 72.dp)
                                    .clip(RoundedCornerShape(8.dp)),
                            )
                            Spacer(Modifier.width(10.dp))
                            Column(Modifier.weight(1f)) {
                                Text(
                                    r.title + (r.year?.let { " ($it)" } ?: ""),
                                    style = MaterialTheme.typography.titleSmall,
                                    color = if (isPicked) Skj.colors.accent else Skj.colors.label,
                                )
                                r.overview?.let {
                                    Text(it, style = MaterialTheme.typography.bodySmall, color = Skj.colors.secondaryLabel, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                }
                            }
                            RadioButton(
                                selected = isPicked,
                                onClick = { picked = r },
                                colors = RadioButtonDefaults.colors(selectedColor = Skj.colors.accent),
                            )
                        }
                    }
                }
            }
        }
    }
}

private class EditableSegment(type: String, start: String, end: String) {
    var type by mutableStateOf(type)
    var start by mutableStateOf(start)
    var end by mutableStateOf(end)
}

/** Admin: edit intro / credits times (PUT /api/items/:id/segments). */
@Composable
fun SegmentsDialog(item: ItemDetail, onDismiss: () -> Unit, onSaved: (String) -> Unit) {
    val scope = rememberCoroutineScope()
    val rows = remember { mutableStateListOf<EditableSegment>() }
    var loading by remember { mutableStateOf(true) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val savedText = stringResource(R.string.segments_saved)
    val invalidText = stringResource(R.string.segments_invalid)

    LaunchedEffect(Unit) {
        val segments = runCatching { Skjold.graph.repo.segments(item.id) }.getOrNull() ?: item.segments
        rows.clear()
        segments.forEach { rows += EditableSegment(it.type, formatClock(it.start), formatClock(it.end)) }
        if (rows.none { it.type == SegmentType.INTRO }) rows += EditableSegment(SegmentType.INTRO, "", "")
        if (rows.none { it.type == SegmentType.CREDITS }) rows += EditableSegment(SegmentType.CREDITS, "", "")
        loading = false
    }

    SkjoldAlertDialog(
        title = stringResource(R.string.edit_segments),
        onDismiss = onDismiss,
        confirmText = stringResource(R.string.save),
        confirmEnabled = !loading && !saving,
        onConfirm = {
            val parsed = rows.filter { it.start.isNotBlank() || it.end.isNotBlank() }.map { r ->
                val s = parseClock(r.start)
                val e = parseClock(r.end)
                if (s == null || e == null || e <= s) null else SegmentInput(r.type, s, e)
            }
            if (parsed.any { it == null }) {
                error = invalidText
                return@SkjoldAlertDialog
            }
            saving = true
            scope.launch {
                try {
                    Skjold.graph.repo.saveSegments(item.id, parsed.filterNotNull())
                    onSaved(savedText)
                    onDismiss()
                } catch (e: Throwable) {
                    error = e.userMessage()
                } finally {
                    saving = false
                }
            }
        },
    ) {
        if (loading) {
            Box(Modifier.fillMaxWidth().height(100.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Skj.colors.accent) }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(stringResource(R.string.segments_help), style = MaterialTheme.typography.bodySmall, color = Skj.colors.secondaryLabel)
                rows.forEachIndexed { index, row ->
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(segmentLabel(row.type), style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f))
                            IconButton(onClick = { rows.removeAt(index) }) {
                                Icon(Icons.Rounded.Delete, stringResource(R.string.remove), tint = Skj.colors.secondaryLabel)
                            }
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            SkjoldTextField(row.start, { row.start = it }, stringResource(R.string.start), placeholder = "0:45", modifier = Modifier.weight(1f))
                            SkjoldTextField(row.end, { row.end = it }, stringResource(R.string.end), placeholder = "1:30", modifier = Modifier.weight(1f))
                        }
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    ChoiceChip("+ " + stringResource(R.string.segment_recap), false, { rows += EditableSegment(SegmentType.RECAP, "", "") })
                    ChoiceChip("+ " + stringResource(R.string.segment_preview), false, { rows += EditableSegment(SegmentType.PREVIEW, "", "") })
                }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
            }
        }
    }
}

@Composable
fun segmentLabel(type: String): String = when (type) {
    SegmentType.INTRO -> stringResource(R.string.segment_intro)
    SegmentType.CREDITS -> stringResource(R.string.segment_credits)
    SegmentType.RECAP -> stringResource(R.string.segment_recap)
    SegmentType.PREVIEW -> stringResource(R.string.segment_preview)
    else -> type
}
