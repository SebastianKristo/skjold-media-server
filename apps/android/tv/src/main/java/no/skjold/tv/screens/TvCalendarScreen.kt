package no.skjold.tv.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import no.skjold.core.Skjold
import no.skjold.core.model.ArrStatus
import no.skjold.core.model.CalendarItem
import no.skjold.core.model.CalendarScope
import no.skjold.core.model.ItemType
import no.skjold.core.ui.CalendarViewModel
import no.skjold.core.util.ArrLabels
import no.skjold.core.util.CalendarDates
import no.skjold.core.util.StatusTone
import no.skjold.tv.R
import no.skjold.tv.TvNavigator
import no.skjold.tv.ui.TvButton
import no.skjold.tv.ui.TvColors
import no.skjold.tv.ui.TvGutter
import no.skjold.tv.ui.TvImage
import no.skjold.tv.ui.TvPlexMono
import no.skjold.tv.ui.TvProgress

/** «Kalender» tab on Android TV: Følger/Alle, week switcher and one row of release cards per day. */
@Composable
fun TvCalendar(navigator: TvNavigator) {
    val vm: CalendarViewModel = viewModel(key = "tv-calendar") { CalendarViewModel() }
    val state by vm.state.collectAsStateWithLifecycle()
    val today = remember { CalendarDates.today() }
    val days = state.days.filter { it.items.isNotEmpty() }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 48.dp)) {
        item("controls") {
            Row(
                Modifier.padding(horizontal = TvGutter, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TvButton(stringResource(R.string.calendar_following), onClick = { vm.setScope(CalendarScope.MINE) }, selected = state.scope == CalendarScope.MINE)
                TvButton(stringResource(R.string.calendar_all), onClick = { vm.setScope(CalendarScope.ALL) }, selected = state.scope == CalendarScope.ALL)
                Spacer(Modifier.width(24.dp))
                TvButton(stringResource(R.string.calendar_previous_week), onClick = { vm.shiftWeek(-1) })
                Text(
                    CalendarDates.weekTitle(state.weekStart),
                    style = MaterialTheme.typography.titleMedium,
                    color = TvColors.label,
                    modifier = Modifier.padding(horizontal = 8.dp),
                )
                TvButton(stringResource(R.string.calendar_next_week), onClick = { vm.shiftWeek(1) })
                if (today !in state.weekDays) TvButton(stringResource(R.string.calendar_today), onClick = { vm.goToToday() })
            }
        }
        when {
            state.loading && state.days.isEmpty() -> item("loading") { CenterText(stringResource(R.string.loading)) }
            state.error != null -> item("error") { TvError(state.error ?: "") { vm.load() } }
            days.isEmpty() -> item("empty") {
                CenterText(stringResource(if (state.scope == CalendarScope.MINE) R.string.calendar_empty_mine else R.string.calendar_empty_all))
            }
            else -> days.forEach { day ->
                item("day-${day.date}") {
                    Column(Modifier.padding(top = 20.dp)) {
                        Text(
                            CalendarDates.dayTitle(day.date, today),
                            style = MaterialTheme.typography.titleLarge,
                            color = if (day.date == today) TvColors.accentLight else TvColors.label,
                            modifier = Modifier.padding(start = TvGutter, bottom = 12.dp),
                        )
                        LazyRow(
                            contentPadding = PaddingValues(horizontal = TvGutter, vertical = 12.dp),
                            horizontalArrangement = Arrangement.spacedBy(20.dp),
                        ) {
                            items(day.items) { item ->
                                TvCalendarCard(item, onClick = { item.openItemId?.let(navigator::detail) })
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TvCalendarCard(item: CalendarItem, onClick: () -> Unit) {
    var focused by remember { mutableStateOf(false) }
    val urls = Skjold.graph.urls
    val state = item.state()
    val isMovie = item.type == ItemType.MOVIE
    val title = if (isMovie) item.title else item.showTitle ?: item.title
    Column(Modifier.width(170.dp)) {
        Surface(
            onClick = onClick,
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(2f / 3f)
                .onFocusChanged { focused = it.isFocused },
            shape = ClickableSurfaceDefaults.shape(shape = RoundedCornerShape(12.dp)),
            scale = ClickableSurfaceDefaults.scale(focusedScale = 1.08f),
            border = ClickableSurfaceDefaults.border(
                focusedBorder = Border(BorderStroke(3.dp, TvColors.accent), shape = RoundedCornerShape(12.dp)),
            ),
            colors = ClickableSurfaceDefaults.colors(containerColor = TvColors.placeholder, focusedContainerColor = TvColors.placeholder),
        ) {
            Box(Modifier.fillMaxSize()) {
                val poster = urls.image(item.posterUrl, 342) ?: item.showId?.let { urls.itemImage(it, "poster", 342) }
                TvImage(poster, title, Modifier.fillMaxSize(), placeholder = title)
                Row(Modifier.align(Alignment.TopStart).padding(8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    val millis = item.airMillis
                    if (millis != null && item.hasAirTime) TvTag(CalendarDates.clock(millis), gold = false)
                    if (item.premiere) TvTag(stringResource(R.string.calendar_premiere), gold = true)
                }
                if (state == ArrStatus.DOWNLOADING && (item.progress ?: 0.0) > 0) {
                    TvProgress((item.progress ?: 0.0).toFloat(), Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(10.dp))
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        Text(title, style = MaterialTheme.typography.titleSmall, color = if (focused) TvColors.label else TvColors.label.copy(alpha = 0.85f), maxLines = 1, overflow = TextOverflow.Ellipsis)
        val sub = if (isMovie) ArrLabels.releaseKind(item.releaseKind) else listOfNotNull(item.episodeLabel, item.title.takeIf { it != title }).joinToString(" · ")
        if (!sub.isNullOrBlank()) {
            Text(sub, style = MaterialTheme.typography.bodySmall, color = TvColors.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 4.dp)) {
            val tone = ArrLabels.tone(state)
            Box(
                Modifier
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(
                        when (tone) {
                            StatusTone.Positive -> TvColors.success
                            StatusTone.Active -> TvColors.accentLight
                            StatusTone.Warning -> TvColors.red
                            StatusTone.Neutral -> TvColors.secondaryLabel
                        },
                    ),
            )
            Spacer(Modifier.width(6.dp))
            Text(ArrLabels.status(state, item.progress), style = MaterialTheme.typography.bodySmall, color = TvColors.secondaryLabel, maxLines = 1)
        }
    }
}

@Composable
private fun TvTag(text: String, gold: Boolean) {
    Box(
        Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(if (gold) TvColors.accent else Color.Black.copy(alpha = 0.65f))
            .padding(horizontal = 7.dp, vertical = 3.dp),
    ) {
        Text(
            text.uppercase(),
            fontFamily = TvPlexMono,
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            color = if (gold) Color(0xFF1A1200) else Color.White,
            maxLines = 1,
        )
    }
}
