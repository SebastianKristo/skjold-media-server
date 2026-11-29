package no.skjold.app.screens.search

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
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SearchOff
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.background
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.delay
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.ui.components.EmptyState
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.Img
import no.skjold.app.ui.components.LargeTitle
import no.skjold.app.ui.components.PersonCircle
import no.skjold.app.ui.components.SectionHeader
import no.skjold.app.ui.components.Shelf
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.components.SkjoldTextField
import no.skjold.app.ui.components.ThumbCard
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.Genre
import no.skjold.core.model.ItemType
import no.skjold.core.model.SearchResults

@Composable
fun SearchScreen(navigator: Navigator) {
    val repo = Skjold.graph.repo
    var query by rememberSaveable { mutableStateOf("") }
    var results by remember { mutableStateOf<SearchResults?>(null) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var genres by remember { mutableStateOf<List<Genre>>(emptyList()) }

    LaunchedEffect(Unit) { genres = repo.genres(ItemType.MOVIE) }
    // Instant search with a small debounce.
    LaunchedEffect(query) {
        val q = query.trim()
        if (q.length < 2) {
            results = null
            loading = false
            return@LaunchedEffect
        }
        delay(300)
        loading = true
        error = null
        try {
            results = repo.search(q)
        } catch (e: Throwable) {
            if (e is kotlinx.coroutines.CancellationException) throw e
            error = e.userMessage()
        } finally {
            loading = false
        }
    }

    val session by Skjold.graph.session.state.collectAsStateWithLifecycle()
    val arr = session.arr
    Column(Modifier.fillMaxSize()) {
        LargeTitle(stringResource(R.string.tab_search)) {
            // «Søk og last ned» – Sonarr/Radarr (hidden when the server has none).
            if (arr != null) {
                GlassIconButton(
                    Icons.Rounded.CloudDownload,
                    stringResource(R.string.arr_search_title),
                    onClick = { navigator.arrSearch(query.trim().takeIf { it.isNotEmpty() }) },
                )
            }
        }
        Box(Modifier.padding(horizontal = Skj.gutter)) {
            SkjoldTextField(
                query, { query = it }, stringResource(R.string.search_hint),
                imeAction = ImeAction.Search,
            )
        }
        val r = results
        when {
            loading && r == null -> Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = Skj.colors.accent)
            }
            error != null -> EmptyState(error ?: "", null, Icons.Rounded.SearchOff)
            r == null -> GenreGrid(genres) { navigator.genre(ItemType.MOVIE, it.name) }
            r.isEmpty -> Column {
                EmptyState(stringResource(R.string.no_results), stringResource(R.string.no_results_for, query), Icons.Rounded.Search)
                if (arr != null) ArrSearchHint(query) { navigator.arrSearch(query.trim()) }
            }
            else -> LazyColumn(contentPadding = PaddingValues(bottom = 32.dp)) {
                item { Shelf(stringResource(R.string.section_movies), r.movies, onClick = { navigator.detail(it.id) }) }
                item { Shelf(stringResource(R.string.section_shows), r.shows, onClick = { navigator.detail(it.id) }) }
                if (r.episodes.isNotEmpty()) {
                    item {
                        Column {
                            SectionHeader(stringResource(R.string.section_episodes))
                            LazyRow(contentPadding = PaddingValues(horizontal = Skj.gutter), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                items(r.episodes) { ep ->
                                    ThumbCard(ep, onClick = { navigator.detail(ep.id) }, modifier = Modifier.width(220.dp))
                                }
                            }
                        }
                    }
                }
                if (arr != null) {
                    item("arr-hint") { ArrSearchHint(query) { navigator.arrSearch(query.trim()) } }
                }
                if (r.people.isNotEmpty()) {
                    item {
                        Column {
                            SectionHeader(stringResource(R.string.section_people))
                            LazyRow(contentPadding = PaddingValues(horizontal = Skj.gutter), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                items(r.people) { p ->
                                    PersonCircle(p.name, p.knownFor, Img.person(p.profileUrl), onClick = { navigator.person(p.id) })
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** «Ikke i biblioteket? Søk og last ned «q»». */
@Composable
private fun ArrSearchHint(query: String, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = Skj.gutter, vertical = 16.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(Skj.colors.glass)
            .clickable(onClick = onClick)
            .padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Rounded.CloudDownload, contentDescription = null, tint = Skj.colors.accent)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.arr_not_in_library), style = MaterialTheme.typography.titleSmall, color = Skj.colors.label)
            Text(stringResource(R.string.arr_search_for, query.trim()), style = MaterialTheme.typography.bodySmall, color = Skj.colors.secondaryLabel)
        }
    }
}

@Composable
private fun GenreGrid(genres: List<Genre>, onClick: (Genre) -> Unit) {
    if (genres.isEmpty()) return
    Column {
        SectionHeader(stringResource(R.string.browse_genres))
        LazyVerticalGrid(
            columns = GridCells.Adaptive(160.dp),
            contentPadding = PaddingValues(start = Skj.gutter, end = Skj.gutter, bottom = 32.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(genres) { g ->
                Box(
                    Modifier
                        .fillMaxWidth()
                        .aspectRatio(16f / 9f)
                        .clip(RoundedCornerShape(12.dp))
                        .clickable { onClick(g) },
                ) {
                    SkjoldImage(Skjold.graph.urls.image(g.backdropUrl, 500), g.name, Modifier.fillMaxSize())
                    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.75f)))))
                    Text(
                        g.name,
                        style = MaterialTheme.typography.titleMedium,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.align(Alignment.BottomStart).padding(10.dp),
                    )
                }
            }
        }
    }
}

