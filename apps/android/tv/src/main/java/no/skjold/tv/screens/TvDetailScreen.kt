package no.skjold.tv.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.BaseItem
import no.skjold.core.model.ItemDetail
import no.skjold.core.model.ItemSummary
import no.skjold.core.model.ItemType
import no.skjold.core.ui.Async
import no.skjold.core.ui.AsyncViewModel
import no.skjold.core.util.crewLines
import no.skjold.core.util.displayRole
import no.skjold.core.util.formatDate
import no.skjold.core.util.formatRuntime
import no.skjold.core.util.formatStars
import no.skjold.core.util.seasonEpisodeText
import no.skjold.tv.R
import no.skjold.tv.TvNavigator
import no.skjold.tv.ui.TvButton
import no.skjold.tv.ui.TvCardStyle
import no.skjold.tv.ui.TvColors
import no.skjold.tv.ui.TvGutter
import no.skjold.tv.ui.TvImg
import no.skjold.tv.ui.TvItemCard
import no.skjold.tv.ui.TvPill
import no.skjold.tv.ui.TvShelf

private class TvDetailViewModel(private val id: String) : ViewModel() {
    data class State(
        val loading: Boolean = true,
        val error: String? = null,
        val detail: ItemDetail? = null,
        val seasons: List<ItemSummary> = emptyList(),
        val seasonId: String? = null,
        val episodes: List<ItemSummary> = emptyList(),
        val similar: List<ItemSummary> = emptyList(),
    )

    private val repo = Skjold.graph.repo
    private val _state = MutableStateFlow(State())
    val state = _state.asStateFlow()
    private var episodesJob: Job? = null

    init { load() }

    fun load() {
        viewModelScope.launch {
            try {
                val d = repo.item(id)
                _state.update { it.copy(loading = false, error = null, detail = d) }
                if (d.type == ItemType.SHOW) {
                    val seasons = d.seasons ?: repo.children(d.id)
                    _state.update { it.copy(seasons = seasons) }
                    val initial = _state.value.seasonId ?: d.nextUp?.seasonId?.takeIf { sid -> seasons.any { it.id == sid } } ?: seasons.firstOrNull()?.id
                    initial?.let { selectSeason(it) }
                } else if (d.type == ItemType.SEASON) {
                    selectSeason(d.id)
                }
                _state.update { it.copy(similar = repo.similar(id)) }
            } catch (e: Throwable) {
                if (_state.value.detail == null) _state.update { it.copy(loading = false, error = e.userMessage()) }
            }
        }
    }

    fun selectSeason(seasonId: String) {
        _state.update { it.copy(seasonId = seasonId) }
        episodesJob?.cancel()
        episodesJob = viewModelScope.launch {
            runCatching { repo.children(seasonId) }.getOrNull()?.let { eps -> _state.update { it.copy(episodes = eps) } }
        }
    }

    fun togglePlayed() {
        val d = _state.value.detail ?: return
        viewModelScope.launch {
            runCatching { repo.setPlayed(d.id, !d.userData.played) }.getOrNull()?.let { ud ->
                _state.update { it.copy(detail = it.detail?.copy(userData = ud)) }
                if (d.type != ItemType.MOVIE) load()
            }
        }
    }

    fun toggleFavorite() {
        val d = _state.value.detail ?: return
        viewModelScope.launch {
            runCatching { repo.setFavorite(d.id, !d.userData.favorite) }.getOrNull()?.let { ud ->
                _state.update { it.copy(detail = it.detail?.copy(userData = ud)) }
            }
        }
    }
}

@Composable
fun TvDetailScreen(id: String, navigator: TvNavigator) {
    val vm: TvDetailViewModel = viewModel(key = "tv-detail-$id") { TvDetailViewModel(id) }
    val state by vm.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { if (state.detail != null) vm.load() } // refresh after playback
    val d = state.detail
    when {
        d != null -> TvDetailContent(d, state, vm, navigator)
        state.loading -> CenterText(stringResource(R.string.loading))
        else -> TvError(state.error ?: "") { vm.load() }
    }
}

@Composable
private fun TvDetailContent(d: ItemDetail, state: TvDetailViewModel.State, vm: TvDetailViewModel, navigator: TvNavigator) {
    val playFocus = remember { FocusRequester() }
    LaunchedEffect(d.id) { runCatching { playFocus.requestFocus() } }

    Box(Modifier.fillMaxSize()) {
        AsyncImage(model = TvImg.backdrop(d), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to TvColors.background, 0.6f to TvColors.background.copy(alpha = 0.55f), 1f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Color.Transparent, 0.5f to Color.Transparent, 1f to TvColors.background)))

        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 56.dp, bottom = 56.dp)) {
            item("info") {
                Column(Modifier.padding(horizontal = TvGutter).widthIn(max = 640.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (d.type == ItemType.EPISODE && d.showTitle != null) {
                        Text(d.showTitle ?: "", style = MaterialTheme.typography.titleLarge, color = TvColors.accent)
                    }
                    val logo = TvImg.logo(d)
                    if (logo != null && d.type != ItemType.EPISODE) {
                        AsyncImage(model = logo, contentDescription = d.title, contentScale = ContentScale.Fit, alignment = androidx.compose.ui.Alignment.CenterStart, modifier = Modifier.fillMaxWidth(0.8f).height(120.dp))
                    } else {
                        Text(d.title, style = MaterialTheme.typography.displaySmall, color = TvColors.label)
                    }
                    // Episodes: «Sesong 1 · Episode 3 · Sendt 20. november 2026»
                    if (d.type == ItemType.EPISODE) {
                        listOfNotNull(d.seasonEpisodeText(), formatDate(d.premiereDate)?.let { "Sendt $it" }).joinToString(" · ").takeIf { it.isNotEmpty() }?.let {
                            Text(it, style = MaterialTheme.typography.titleMedium, color = TvColors.label)
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (d.type != ItemType.EPISODE) d.year?.let { TvPill(it.toString()) }
                        formatStars(d.rating)?.let { TvPill(it) }
                        formatRuntime(d.runtime)?.let { TvPill(it) }
                        d.officialRating?.let { TvPill(it) }
                        d.mediaSources.firstOrNull()?.video?.let { v ->
                            if (v.width >= 3200 || v.height >= 2000) TvPill("4K")
                            if (v.hdr != "SDR") TvPill(if (v.hdr == "DV") "Dolby Vision" else v.hdr)
                        }
                    }
                    d.tagline?.takeIf { it.isNotBlank() }?.let { Text(it, style = MaterialTheme.typography.titleMedium, color = TvColors.label) }
                    d.overview?.let { Text(it, style = MaterialTheme.typography.bodyLarge, color = TvColors.secondaryLabel, maxLines = 4, overflow = TextOverflow.Ellipsis) }
                    if (d.genres.isNotEmpty()) Text(d.genres.joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = TvColors.secondaryLabel)
                    // «Regi: … · Manus: … · Skapt av: … · Kanal: NRK1 · Første episode: …»
                    val facts = buildList<String> {
                        d.crewLines().forEach { (label, names) -> add("$label: $names") }
                        if (d.studios.isNotEmpty()) add((if (d.type == ItemType.MOVIE) "Studio: " else "Kanal: ") + d.studios.take(2).joinToString())
                        if (d.type == ItemType.SHOW || d.type == ItemType.SEASON) {
                            formatDate(d.premiereDate)?.let { add((if (d.type == ItemType.SHOW) "Første episode: " else "Premiere: ") + it) }
                        }
                    }
                    if (facts.isNotEmpty()) {
                        Text(facts.joinToString("  ·  "), style = MaterialTheme.typography.bodySmall, color = TvColors.secondaryLabel, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(16.dp), modifier = Modifier.padding(top = 8.dp)) {
                        val target: BaseItem? = when (d.type) {
                            ItemType.SHOW -> d.nextUp
                            ItemType.SEASON -> state.episodes.firstOrNull { !it.userData.played } ?: state.episodes.firstOrNull()
                            else -> d
                        }
                        if (target != null) {
                            val ud = target.userData
                            val resume = !ud.played && ud.position > 30
                            val label = when {
                                d.type == ItemType.SHOW || d.type == ItemType.SEASON -> {
                                    val code = if (target.seasonNumber != null) "S${target.seasonNumber} E${target.episodeNumber}" else ""
                                    stringResource(if (resume) R.string.resume_episode else R.string.play_episode, code)
                                }
                                resume -> stringResource(R.string.resume)
                                else -> stringResource(R.string.play)
                            }
                            TvButton(label, icon = Icons.Rounded.PlayArrow, accent = true, modifier = Modifier.focusRequester(playFocus), onClick = {
                                navigator.play(target.id, if (resume) ud.position else null)
                            })
                            if (resume) {
                                TvButton(stringResource(R.string.from_start), icon = Icons.Rounded.Replay, onClick = { navigator.play(target.id, 0.0) })
                            }
                        }
                        TvButton(
                            stringResource(if (d.userData.played) R.string.mark_unwatched else R.string.mark_watched),
                            icon = Icons.Rounded.Check, selected = d.userData.played, onClick = { vm.togglePlayed() },
                        )
                        TvButton(
                            stringResource(R.string.favorite),
                            icon = if (d.userData.favorite) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                            selected = d.userData.favorite, onClick = { vm.toggleFavorite() },
                        )
                    }
                }
            }

            if (state.seasons.size > 1) {
                item("seasons") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = TvGutter, vertical = 16.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.padding(top = 24.dp),
                    ) {
                        items(state.seasons) { s ->
                            TvButton(s.title, onClick = { vm.selectSeason(s.id) }, selected = s.id == state.seasonId)
                        }
                    }
                }
            }
            if (state.episodes.isNotEmpty()) {
                item("episodes") {
                    TvShelf(
                        stringResource(R.string.episodes),
                        state.episodes,
                        onClick = { ep -> navigator.play(ep.id, ep.userData.position.takeIf { !ep.userData.played && it > 0 }) },
                        style = TvCardStyle.Thumb,
                        caption = { ep -> listOfNotNull(ep.episodeNumber?.let { "Episode $it" }, formatRuntime(ep.runtime), formatStars(ep.rating)).joinToString(" · ") },
                    )
                }
            }
            if (d.cast.isNotEmpty() || d.crew.isNotEmpty()) {
                item("cast") {
                    Column(Modifier.padding(top = 20.dp)) {
                        Text(stringResource(R.string.cast_and_crew), style = MaterialTheme.typography.titleLarge, color = TvColors.label, modifier = Modifier.padding(start = TvGutter, bottom = 12.dp))
                        LazyRow(contentPadding = PaddingValues(horizontal = TvGutter, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                            items(d.cast + d.crew) { c ->
                                TvPersonCard(c.name, c.displayRole(), Skjold.graph.urls.image(c.profileUrl, 300)) { navigator.person(c.personId) }
                            }
                        }
                    }
                }
            }
            if (state.similar.isNotEmpty()) {
                item("similar") { TvShelf(stringResource(R.string.more_like_this), state.similar, { navigator.detail(it.id) }) }
            }
        }
    }
}

@Composable
fun TvPersonScreen(id: String, navigator: TvNavigator) {
    val vm: AsyncViewModel<no.skjold.core.model.PersonDetail> = viewModel(key = "tv-person-$id") { AsyncViewModel { Skjold.graph.repo.person(id) } }
    val state by vm.state.collectAsStateWithLifecycle()
    when (val s = state) {
        is Async.Loading -> CenterText(stringResource(R.string.loading))
        is Async.Failure -> TvError(s.message) { vm.reload() }
        is Async.Success -> {
            val p = s.value
            LazyVerticalGrid(
                columns = GridCells.Adaptive(150.dp),
                contentPadding = PaddingValues(horizontal = TvGutter, vertical = 48.dp),
                horizontalArrangement = Arrangement.spacedBy(24.dp),
                verticalArrangement = Arrangement.spacedBy(28.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(p.name, style = MaterialTheme.typography.displaySmall, color = TvColors.label)
                        p.knownFor?.let { Text(it, style = MaterialTheme.typography.titleMedium, color = TvColors.secondaryLabel) }
                        p.biography?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = TvColors.secondaryLabel, maxLines = 4, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 900.dp)) }
                    }
                }
                items(p.items) { item ->
                    TvItemCard(item, onClick = { navigator.detail(item.id) }, caption = item.role ?: item.year?.toString())
                }
            }
        }
    }
}
