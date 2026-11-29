package no.skjold.app.screens.calendar

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.ui.components.ChoiceChip
import no.skjold.app.ui.components.EmptyState
import no.skjold.app.ui.components.ErrorBox
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.GlassSurface
import no.skjold.app.ui.components.GoldTag
import no.skjold.app.ui.components.LargeTitle
import no.skjold.app.ui.components.LoadingBox
import no.skjold.app.ui.components.Pill
import no.skjold.app.ui.components.ProgressLine
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.components.StatusPill
import no.skjold.app.ui.components.TimePill
import no.skjold.app.ui.theme.Brand
import no.skjold.app.ui.theme.PlexMonoFamily
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.model.ArrStatus
import no.skjold.core.model.CalendarItem
import no.skjold.core.model.CalendarScope
import no.skjold.core.model.ItemType
import no.skjold.core.ui.CalendarViewModel
import no.skjold.core.util.ArrLabels
import no.skjold.core.util.CalendarDates
import java.time.LocalDate

/** «Kalender»: week strip, Følger/Alle, one section per day with time pill, PREMIERE and download status. */
@Composable
fun CalendarScreen(navigator: Navigator) {
    val vm: CalendarViewModel = viewModel(key = "calendar") { CalendarViewModel() }
    val state by vm.state.collectAsStateWithLifecycle()
    val listState = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val today = remember { CalendarDates.today() }
    var selected by remember { mutableStateOf(today) }
    LaunchedEffect(state.weekStart) {
        if (selected !in state.weekDays) selected = if (today in state.weekDays) today else state.weekStart
    }
    // Downloads move on – refresh quietly when coming back.
    LaunchedEffect(Unit) { if (state.days.isNotEmpty()) vm.load(silent = true) }

    val visibleDays = state.days.filter { it.items.isNotEmpty() }

    Column(Modifier.fillMaxSize()) {
        LargeTitle(stringResource(R.string.calendar)) {
            GlassIconButton(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back), onClick = { navigator.back() })
        }
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = Skj.gutter, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            ChoiceChip(stringResource(R.string.calendar_following), state.scope == CalendarScope.MINE, { vm.setScope(CalendarScope.MINE) })
            ChoiceChip(stringResource(R.string.calendar_all), state.scope == CalendarScope.ALL, { vm.setScope(CalendarScope.ALL) })
            Spacer(Modifier.weight(1f))
            if (today !in state.weekDays) {
                ChoiceChip(stringResource(R.string.calendar_today), false, { vm.goToToday() })
            }
        }
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = Skj.gutter)
                .padding(top = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            GlassIconButton(Icons.AutoMirrored.Rounded.KeyboardArrowLeft, stringResource(R.string.calendar_previous_week), onClick = { vm.shiftWeek(-1) }, size = 36.dp)
            Text(
                CalendarDates.weekTitle(state.weekStart),
                style = MaterialTheme.typography.titleSmall,
                color = Skj.colors.label,
                modifier = Modifier.weight(1f).padding(horizontal = 12.dp),
            )
            GlassIconButton(Icons.AutoMirrored.Rounded.KeyboardArrowRight, stringResource(R.string.calendar_next_week), onClick = { vm.shiftWeek(1) }, size = 36.dp)
        }
        WeekStrip(
            days = state.weekDays,
            today = today,
            selected = selected,
            hasItems = { date -> state.days.any { it.date == date && it.items.isNotEmpty() } },
            onSelect = { date ->
                selected = date
                val index = visibleDays.indexOfFirst { it.date >= date }
                if (index >= 0) scope.launch { listState.animateScrollToItem(index) }
            },
            modifier = Modifier.padding(horizontal = Skj.gutter, vertical = 12.dp),
        )
        when {
            state.loading && state.days.isEmpty() -> LoadingBox()
            state.error != null -> ErrorBox(state.error ?: "", offline = state.offline, onRetry = { vm.load() })
            visibleDays.isEmpty() -> EmptyState(
                stringResource(R.string.calendar_empty_title),
                stringResource(if (state.scope == CalendarScope.MINE) R.string.calendar_empty_mine else R.string.calendar_empty_all),
                Icons.Rounded.CalendarMonth,
            )
            else -> LazyColumn(
                state = listState,
                contentPadding = PaddingValues(start = Skj.gutter, end = Skj.gutter, bottom = 32.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                visibleDays.forEach { day ->
                    item(key = "day-${day.date}") {
                        Text(
                            CalendarDates.dayTitle(day.date, today),
                            style = MaterialTheme.typography.titleLarge,
                            color = if (day.date == today) Brand.goldLight else Skj.colors.label,
                            modifier = Modifier.padding(top = 14.dp, bottom = 2.dp),
                        )
                    }
                    items(day.items, key = { "cal-${day.date}-${it.id}-${it.seasonNumber}-${it.episodeNumber}-${it.releaseKind}" }) { item ->
                        CalendarRow(item, onOpen = item.openItemId?.let { id -> { navigator.detail(id) } })
                    }
                }
            }
        }
    }
}

@Composable
private fun WeekStrip(
    days: List<LocalDate>,
    today: LocalDate,
    selected: LocalDate,
    hasItems: (LocalDate) -> Boolean,
    onSelect: (LocalDate) -> Unit,
    modifier: Modifier = Modifier,
) {
    val c = Skj.colors
    Row(modifier.fillMaxWidth().widthIn(max = 720.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        days.take(7).forEach { date ->
            val isSelected = date == selected
            val isToday = date == today
            Column(
                Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(14.dp))
                    .background(if (isSelected) c.label else c.glass)
                    .border(0.5.dp, if (isToday && !isSelected) Brand.gold else c.separator, RoundedCornerShape(14.dp))
                    .clickable { onSelect(date) }
                    .padding(vertical = 8.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    CalendarDates.shortWeekday(date).uppercase(),
                    fontFamily = PlexMonoFamily,
                    style = MaterialTheme.typography.labelSmall,
                    color = if (isSelected) c.background else c.secondaryLabel,
                )
                Text(
                    date.dayOfMonth.toString(),
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = when {
                        isSelected -> c.background
                        isToday -> Brand.goldLight
                        else -> c.label
                    },
                )
                Box(
                    Modifier
                        .size(5.dp)
                        .clip(CircleShape)
                        .background(if (hasItems(date)) (if (isSelected) c.background else Brand.gold) else Color.Transparent),
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun CalendarRow(item: CalendarItem, onOpen: (() -> Unit)?) {
    val c = Skj.colors
    val urls = Skjold.graph.urls
    val state = item.state()
    GlassSurface(Modifier.fillMaxWidth()) {
        Row(
            Modifier
                .fillMaxWidth()
                .then(if (onOpen != null) Modifier.clickable(onClick = onOpen) else Modifier)
                .padding(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val poster = urls.image(item.posterUrl, 200)
                ?: item.showId?.let { urls.itemImage(it, "poster", 200) }
            Box(
                Modifier
                    .width(56.dp)
                    .aspectRatio(2f / 3f)
                    .clip(RoundedCornerShape(8.dp)),
            ) {
                SkjoldImage(poster, item.showTitle ?: item.title, Modifier.fillMaxSize(), placeholderText = (item.showTitle ?: item.title).take(12))
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                val isMovie = item.type == ItemType.MOVIE
                Text(
                    if (isMovie) item.title else item.showTitle ?: item.title,
                    style = MaterialTheme.typography.titleSmall,
                    color = c.label,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val subtitle = if (isMovie) {
                    listOfNotNull(item.year?.toString(), ArrLabels.releaseKind(item.releaseKind)?.let { stringResource(R.string.calendar_release, it) })
                        .joinToString(" · ")
                } else {
                    listOfNotNull(item.episodeLabel, item.title.takeIf { it.isNotBlank() && it != item.showTitle }).joinToString(" · ")
                }
                if (subtitle.isNotBlank()) {
                    Text(subtitle, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    val millis = item.airMillis
                    if (millis != null && item.hasAirTime) TimePill(CalendarDates.clock(millis))
                    if (item.premiere) GoldTag(stringResource(R.string.calendar_premiere))
                    if (isMovie) ArrLabels.releaseKind(item.releaseKind)?.let { Pill(it) }
                    StatusPill(ArrLabels.status(state, item.progress), ArrLabels.tone(state))
                }
                if (state == ArrStatus.DOWNLOADING && (item.progress ?: 0.0) > 0) {
                    ProgressLine((item.progress ?: 0.0).toFloat(), Modifier.fillMaxWidth().padding(top = 2.dp))
                }
            }
        }
    }
}
