package no.skjold.app.screens.arr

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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material.icons.rounded.SearchOff
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.ui.components.ChoiceChip
import no.skjold.app.ui.components.EmptyState
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.GlassSurface
import no.skjold.app.ui.components.LargeTitle
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.components.SkjoldTextField
import no.skjold.app.ui.components.SmallActionButton
import no.skjold.app.ui.components.StatusPill
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.ArrMovie
import no.skjold.core.model.ArrSearchResults
import no.skjold.core.model.ArrShow
import no.skjold.core.model.ArrStatus
import no.skjold.core.util.ArrLabels

private enum class ArrFilter(val type: String) { All("all"), Movies("movie"), Shows("show") }

/** «Søk og last ned»: Sonarr/Radarr lookup through Skjold with status pills; movies are requested directly, shows open the sheet. */
@Composable
fun ArrSearchScreen(initialQuery: String?, navigator: Navigator) {
    val graph = Skjold.graph
    val session by graph.session.state.collectAsStateWithLifecycle()
    val arr = session.arr
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    var query by rememberSaveable { mutableStateOf(initialQuery.orEmpty()) }
    var filter by rememberSaveable { mutableStateOf(ArrFilter.All) }
    var results by remember { mutableStateOf<ArrSearchResults?>(null) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var busyIds by remember { mutableStateOf(setOf<Long>()) }
    var sheetShow by remember { mutableStateOf<ArrShow?>(null) }

    val effectiveFilter = when {
        arr?.radarr == true && arr.sonarr -> filter
        arr?.radarr == true -> ArrFilter.Movies
        arr?.sonarr == true -> ArrFilter.Shows
        else -> filter
    }

    LaunchedEffect(query, effectiveFilter) {
        val q = query.trim()
        if (q.length < 2) {
            results = null
            loading = false
            error = null
            return@LaunchedEffect
        }
        delay(400)
        loading = true
        error = null
        try {
            results = graph.repo.arrSearch(q, effectiveFilter.type)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            error = e.userMessage()
        } finally {
            loading = false
        }
    }

    fun requestMovie(movie: ArrMovie) {
        busyIds = busyIds + movie.tmdbId
        scope.launch {
            try {
                val request = graph.repo.requestMovie(movie.tmdbId)
                results = results?.let { r ->
                    r.copy(movies = r.movies.map { if (it.tmdbId == movie.tmdbId) it.copy(status = ArrStatus.REQUESTED) else it })
                }
                snackbar.showSnackbar(ArrLabels.requestCreated(request))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                snackbar.showSnackbar(e.userMessage())
            } finally {
                busyIds = busyIds - movie.tmdbId
            }
        }
    }

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize()) {
            LargeTitle(stringResource(R.string.arr_search_title)) {
                GlassIconButton(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back), onClick = { navigator.back() })
            }
            if (arr == null) {
                EmptyState(stringResource(R.string.arr_not_configured_title), stringResource(R.string.arr_not_configured_message), Icons.Rounded.CloudDownload)
                return@Column
            }
            Box(Modifier.padding(horizontal = Skj.gutter)) {
                SkjoldTextField(query, { query = it }, stringResource(R.string.arr_search_hint), imeAction = ImeAction.Search)
            }
            if (arr.radarr && arr.sonarr) {
                Row(
                    Modifier.padding(horizontal = Skj.gutter, vertical = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    ChoiceChip(stringResource(R.string.arr_filter_all), filter == ArrFilter.All, { filter = ArrFilter.All })
                    ChoiceChip(stringResource(R.string.section_movies), filter == ArrFilter.Movies, { filter = ArrFilter.Movies })
                    ChoiceChip(stringResource(R.string.section_shows), filter == ArrFilter.Shows, { filter = ArrFilter.Shows })
                }
            }
            val r = results
            when {
                loading && r == null -> Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = Skj.colors.accent)
                }
                error != null -> EmptyState(error ?: "", null, Icons.Rounded.SearchOff)
                r == null -> EmptyState(stringResource(R.string.arr_search_empty_title), stringResource(R.string.arr_search_empty_message), Icons.Rounded.CloudDownload)
                r.isEmpty -> EmptyState(stringResource(R.string.no_results), stringResource(R.string.no_results_for, query), Icons.Rounded.SearchOff)
                else -> LazyColumn(
                    contentPadding = PaddingValues(start = Skj.gutter, end = Skj.gutter, bottom = 32.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (r.movies.isNotEmpty() && effectiveFilter != ArrFilter.Shows) {
                        item("movies-header") { GroupTitle(stringResource(R.string.section_movies)) }
                        items(r.movies, key = { "m-${it.tmdbId}-${it.title}" }) { movie ->
                            ArrResultRow(
                                title = movie.title,
                                subtitle = listOfNotNull(movie.year?.toString()).joinToString(" · "),
                                overview = movie.overview,
                                posterUrl = movie.posterUrl,
                                status = movie.status,
                                progress = movie.progress,
                                onClick = { movie.libraryItemId?.let(navigator::detail) },
                                action = {
                                    when {
                                        movie.status == ArrStatus.AVAILABLE && movie.libraryItemId != null ->
                                            SmallActionButton(stringResource(R.string.arr_open), { navigator.detail(movie.libraryItemId!!) }, accent = false)
                                        movie.status == ArrStatus.NOT_REQUESTED || movie.status == ArrStatus.MISSING ->
                                            SmallActionButton(stringResource(R.string.download), { requestMovie(movie) }, busy = movie.tmdbId in busyIds)
                                        else -> Unit
                                    }
                                },
                            )
                        }
                    }
                    if (r.shows.isNotEmpty() && effectiveFilter != ArrFilter.Movies) {
                        item("shows-header") { GroupTitle(stringResource(R.string.section_shows)) }
                        items(r.shows, key = { "s-${it.tvdbId}-${it.title}" }) { show ->
                            ArrResultRow(
                                title = show.title,
                                subtitle = listOfNotNull(
                                    show.year?.toString(),
                                    show.network,
                                    show.seasonCount.takeIf { it > 0 }?.let { n -> if (n == 1) "1 sesong" else "$n sesonger" },
                                ).joinToString(" · "),
                                overview = show.overview,
                                posterUrl = show.posterUrl,
                                status = show.status,
                                progress = null,
                                onClick = { sheetShow = show },
                                action = {
                                    SmallActionButton(
                                        stringResource(if (show.status == ArrStatus.AVAILABLE) R.string.arr_more else R.string.download),
                                        { sheetShow = show },
                                        accent = show.status != ArrStatus.AVAILABLE,
                                    )
                                },
                            )
                        }
                    }
                }
            }
        }
        SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).padding(16.dp))
    }

    sheetShow?.let { show ->
        ShowRequestSheet(
            tvdbId = show.tvdbId,
            title = show.title,
            fallbackSeasonCount = show.seasonCount,
            libraryItemId = show.libraryItemId,
            onOpenLibrary = { id ->
                sheetShow = null
                navigator.detail(id)
            },
            onDismiss = { sheetShow = null },
            onRequested = { message, requested ->
                sheetShow = null
                if (requested) {
                    results = results?.let { r ->
                        r.copy(shows = r.shows.map { if (it.tvdbId == show.tvdbId && it.status != ArrStatus.AVAILABLE) it.copy(status = ArrStatus.REQUESTED) else it })
                    }
                }
                scope.launch { snackbar.showSnackbar(message) }
            },
        )
    }
}

@Composable
internal fun GroupTitle(title: String, modifier: Modifier = Modifier) {
    Text(title, style = MaterialTheme.typography.titleLarge, color = Skj.colors.label, modifier = modifier.padding(top = 14.dp, bottom = 2.dp))
}

@Composable
private fun ArrResultRow(
    title: String,
    subtitle: String,
    overview: String?,
    posterUrl: String?,
    status: String,
    progress: Double?,
    onClick: () -> Unit,
    action: @Composable () -> Unit,
) {
    val c = Skj.colors
    GlassSurface(Modifier.fillMaxWidth()) {
        Row(
            Modifier
                .fillMaxWidth()
                .clickable(onClick = onClick)
                .padding(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier
                    .width(64.dp)
                    .aspectRatio(2f / 3f)
                    .clip(RoundedCornerShape(8.dp)),
            ) {
                SkjoldImage(Skjold.graph.urls.image(posterUrl, 240), title, Modifier.fillMaxSize(), placeholderText = title.take(14))
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, style = MaterialTheme.typography.titleSmall, color = c.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (subtitle.isNotBlank()) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, maxLines = 1)
                overview?.takeIf { it.isNotBlank() }?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    StatusPill(ArrLabels.status(status, progress), ArrLabels.tone(status))
                    Spacer(Modifier.weight(1f))
                    action()
                }
            }
        }
    }
}
