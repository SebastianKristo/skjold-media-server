package no.skjold.app.screens.library

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Sort
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.ui.components.ChoiceChip
import no.skjold.app.ui.components.EmptyState
import no.skjold.app.ui.components.ErrorBox
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.LargeTitle
import no.skjold.app.ui.components.LoadingBox
import no.skjold.app.ui.components.PosterCard
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.Genre
import no.skjold.core.model.ItemSummary
import no.skjold.core.model.ItemType
import no.skjold.core.repo.ItemsQuery

data class SortOption(val sort: String, val order: String, val label: Int)

val sortOptions = listOf(
    SortOption("title", "asc", R.string.sort_title),
    SortOption("added", "desc", R.string.sort_added),
    SortOption("year", "desc", R.string.sort_year),
    SortOption("rating", "desc", R.string.sort_rating),
    SortOption("played", "desc", R.string.sort_played),
    SortOption("random", "asc", R.string.sort_random),
)

data class LibraryUiState(
    val items: List<ItemSummary> = emptyList(),
    val total: Int = 0,
    val loading: Boolean = true,
    val loadingMore: Boolean = false,
    val error: String? = null,
    val offline: Boolean = false,
    val sort: SortOption = sortOptions.first(),
    val genre: String? = null,
    val unplayed: Boolean = false,
    val favorite: Boolean = false,
    val genres: List<Genre> = emptyList(),
)

class LibraryViewModel(private val type: String, initialGenre: String?) : ViewModel() {
    private val repo = Skjold.graph.repo
    private val _state = MutableStateFlow(LibraryUiState(genre = initialGenre))
    val state: StateFlow<LibraryUiState> = _state.asStateFlow()
    private var job: Job? = null

    init {
        viewModelScope.launch { _state.update { it.copy(genres = repo.genres(type)) } }
        reload()
    }

    fun setSort(option: SortOption) { _state.update { it.copy(sort = option) }; reload() }
    fun setGenre(genre: String?) { _state.update { it.copy(genre = genre) }; reload() }
    fun toggleUnplayed() { _state.update { it.copy(unplayed = !it.unplayed) }; reload() }
    fun toggleFavorite() { _state.update { it.copy(favorite = !it.favorite) }; reload() }

    fun reload() = fetch(reset = true)

    fun loadMore() {
        val s = _state.value
        if (s.loading || s.loadingMore || s.items.size >= s.total) return
        fetch(reset = false)
    }

    private fun fetch(reset: Boolean) {
        if (reset) job?.cancel()
        val s = _state.value
        val offset = if (reset) 0 else s.items.size
        _state.update { if (reset) it.copy(loading = true, error = null) else it.copy(loadingMore = true) }
        job = viewModelScope.launch {
            try {
                val page = repo.items(
                    ItemsQuery(
                        types = listOf(type),
                        genre = s.genre,
                        sort = s.sort.sort,
                        order = s.sort.order,
                        unplayed = s.unplayed,
                        favorite = s.favorite,
                        limit = PAGE,
                        offset = offset,
                    ),
                )
                _state.update {
                    it.copy(
                        items = if (reset) page.items else it.items + page.items,
                        total = page.total,
                        loading = false,
                        loadingMore = false,
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                _state.update { it.copy(loading = false, loadingMore = false, error = e.userMessage(), offline = e is java.io.IOException) }
            }
        }
    }

    private companion object {
        const val PAGE = 100
    }
}

@Composable
fun LibraryScreen(type: String, initialGenre: String?, navigator: Navigator, showBack: Boolean = false) {
    val vm: LibraryViewModel = viewModel(key = "library-$type-${initialGenre.orEmpty()}") { LibraryViewModel(type, initialGenre) }
    val state by vm.state.collectAsStateWithLifecycle()
    val gridState = rememberLazyGridState()
    var sortMenu by remember { mutableStateOf(false) }

    val shouldLoadMore by remember {
        derivedStateOf {
            val last = gridState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0
            last >= gridState.layoutInfo.totalItemsCount - 12
        }
    }
    LaunchedEffect(shouldLoadMore, state.items.size) { if (shouldLoadMore) vm.loadMore() }

    val title = when {
        initialGenre != null -> initialGenre
        type == ItemType.SHOW -> stringResource(R.string.tab_shows)
        else -> stringResource(R.string.tab_movies)
    }

    Column(Modifier.fillMaxSize()) {
        LargeTitle(title) {
            if (showBack) {
                GlassIconButton(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back), onClick = { navigator.back() })
                Spacer(Modifier.width(8.dp))
            }
            Box {
                GlassIconButton(Icons.AutoMirrored.Rounded.Sort, stringResource(R.string.sort), onClick = { sortMenu = true })
                DropdownMenu(expanded = sortMenu, onDismissRequest = { sortMenu = false }) {
                    sortOptions.forEach { option ->
                        DropdownMenuItem(
                            text = { Text(stringResource(option.label)) },
                            onClick = {
                                sortMenu = false
                                vm.setSort(option)
                            },
                            trailingIcon = {
                                if (option == state.sort) Icon(Icons.Rounded.Check, null, tint = Skj.colors.accent)
                            },
                        )
                    }
                }
            }
            if (!showBack) {
                Spacer(Modifier.width(8.dp))
                GlassIconButton(Icons.Rounded.Settings, stringResource(R.string.settings), onClick = { navigator.settings() })
            }
        }

        // Filter chips: unwatched, favourites, genres.
        LazyRow(
            contentPadding = PaddingValues(horizontal = Skj.gutter, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            item {
                ChoiceChip(stringResource(R.string.filter_unwatched), state.unplayed, { vm.toggleUnplayed() }, icon = Icons.Rounded.VisibilityOff)
            }
            item {
                ChoiceChip(stringResource(R.string.filter_favorites), state.favorite, { vm.toggleFavorite() }, icon = Icons.Rounded.Favorite)
            }
            if (initialGenre == null) {
                item { ChoiceChip(stringResource(R.string.all_genres), state.genre == null, { vm.setGenre(null) }) }
                items(state.genres) { genre ->
                    ChoiceChip(genre.name, state.genre == genre.name, { vm.setGenre(if (state.genre == genre.name) null else genre.name) })
                }
            }
        }

        when {
            state.loading && state.items.isEmpty() -> LoadingBox()
            state.error != null && state.items.isEmpty() -> ErrorBox(state.error ?: "", offline = state.offline, onRetry = { vm.reload() })
            state.items.isEmpty() -> EmptyState(stringResource(R.string.nothing_here), stringResource(R.string.nothing_here_filters), Icons.Rounded.Movie)
            else -> LazyVerticalGrid(
                state = gridState,
                columns = GridCells.Adaptive(minSize = 108.dp),
                contentPadding = PaddingValues(start = Skj.gutter, end = Skj.gutter, top = 12.dp, bottom = 32.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Text(
                        pluralCount(state.total, type),
                        color = Skj.colors.secondaryLabel,
                        style = androidx.compose.material3.MaterialTheme.typography.bodySmall,
                    )
                }
                itemsIndexed(state.items) { _, item ->
                    PosterCard(item, onClick = { navigator.detail(item.id) }, modifier = Modifier.fillMaxWidth())
                }
                if (state.loadingMore) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = Skj.colors.accent, modifier = Modifier.size(28.dp))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun pluralCount(total: Int, type: String): String =
    if (type == ItemType.SHOW) stringResource(R.string.count_shows, total) else stringResource(R.string.count_movies, total)
