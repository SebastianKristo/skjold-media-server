package no.skjold.tv.screens

import androidx.compose.animation.Crossfade
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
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
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.BaseItem
import no.skjold.core.model.HomeResponse
import no.skjold.core.model.ItemSummary
import no.skjold.core.model.ItemType
import no.skjold.core.model.Qualities
import no.skjold.core.model.SearchResults
import no.skjold.core.repo.ItemsQuery
import no.skjold.core.ui.Async
import no.skjold.core.ui.AsyncViewModel
import no.skjold.core.util.formatRating
import no.skjold.core.util.formatRuntime
import no.skjold.core.util.languageName
import no.skjold.tv.R
import no.skjold.tv.TvNavigator
import no.skjold.tv.ui.TvButton
import no.skjold.tv.ui.TvCardStyle
import no.skjold.tv.ui.TvColors
import no.skjold.tv.ui.TvGutter
import no.skjold.tv.ui.TvImg
import no.skjold.tv.ui.TvItemCard
import no.skjold.tv.ui.TvListRow
import no.skjold.tv.ui.TvPill
import no.skjold.tv.ui.TvShelf
import no.skjold.tv.ui.TvTextField

private enum class TvTab(val label: Int) {
    Home(R.string.tab_home), Movies(R.string.tab_movies), Shows(R.string.tab_shows), Calendar(R.string.calendar),
    Search(R.string.tab_search), Settings(R.string.settings),
}

@Composable
fun TvMainScreen(navigator: TvNavigator) {
    var tab by rememberSaveable { mutableStateOf(TvTab.Home) }
    Column(Modifier.fillMaxSize()) {
        TopNavigation(tab, onSelect = { tab = it }, onProfile = { navigator.switchProfile() })
        Box(Modifier.fillMaxSize()) {
            when (tab) {
                TvTab.Home -> TvHome(navigator)
                TvTab.Movies -> TvLibrary(ItemType.MOVIE, navigator)
                TvTab.Shows -> TvLibrary(ItemType.SHOW, navigator)
                TvTab.Calendar -> TvCalendar(navigator)
                TvTab.Search -> TvSearch(navigator)
                TvTab.Settings -> TvSettings(navigator)
            }
        }
    }
}

@Composable
private fun TopNavigation(selected: TvTab, onSelect: (TvTab) -> Unit, onProfile: () -> Unit) {
    val session by Skjold.graph.session.state.collectAsStateWithLifecycle()
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = TvGutter, vertical = 18.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(stringResource(R.string.app_name), style = MaterialTheme.typography.titleLarge, color = TvColors.accent, modifier = Modifier.padding(end = 24.dp))
        TvTab.entries.forEach { t ->
            val isSelected = t == selected
            Surface(
                onClick = { onSelect(t) },
                modifier = Modifier.height(40.dp),
                shape = ClickableSurfaceDefaults.shape(shape = CircleShape),
                scale = ClickableSurfaceDefaults.scale(focusedScale = 1.05f),
                colors = ClickableSurfaceDefaults.colors(
                    containerColor = if (isSelected) Color.White.copy(alpha = 0.16f) else Color.Transparent,
                    contentColor = if (isSelected) TvColors.label else TvColors.secondaryLabel,
                    focusedContainerColor = Color.White,
                    focusedContentColor = Color.Black,
                ),
            ) {
                Box(Modifier.fillMaxHeight().padding(horizontal = 18.dp), contentAlignment = Alignment.Center) {
                    Text(stringResource(t.label), style = MaterialTheme.typography.titleSmall)
                }
            }
        }
        // Avatar → «Hvem ser på?» (household devices, docs/PROFILES.md).
        val user = session.user
        if (session.profilesEnabled && session.householdDevice != false && user != null) {
            Spacer(Modifier.weight(1f))
            Surface(
                onClick = onProfile,
                modifier = Modifier.size(44.dp),
                shape = ClickableSurfaceDefaults.shape(shape = CircleShape),
                scale = ClickableSurfaceDefaults.scale(focusedScale = 1.12f),
                border = ClickableSurfaceDefaults.border(
                    focusedBorder = androidx.tv.material3.Border(androidx.compose.foundation.BorderStroke(3.dp, Color.White), shape = CircleShape),
                ),
                colors = ClickableSurfaceDefaults.colors(containerColor = Color.Transparent, focusedContainerColor = Color.Transparent),
            ) {
                TvAvatar(user.displayName, user.avatarUrl, user.avatar, 44.dp)
            }
        }
    }
}

// ------------------------------------------------------------------ home

@Composable
private fun TvHome(navigator: TvNavigator) {
    val vm: AsyncViewModel<HomeResponse> = viewModel(key = "tv-home") { AsyncViewModel { Skjold.graph.repo.home() } }
    val state by vm.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { vm.refreshIfOlderThan(5_000) }
    when (val s = state) {
        is Async.Loading -> CenterText(stringResource(R.string.loading))
        is Async.Failure -> TvError(s.message) { vm.reload() }
        is Async.Success -> TvHomeContent(s.value, navigator)
    }
}

@Composable
private fun TvHomeContent(home: HomeResponse, navigator: TvNavigator) {
    var backdropItem by remember { mutableStateOf<BaseItem?>(home.featured.firstOrNull() ?: home.continueWatching.firstOrNull()) }
    var heroIndex by remember { mutableIntStateOf(0) }
    var heroFocused by remember { mutableStateOf(false) }
    val playFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { playFocus.requestFocus() } }
    // Rotate featured items while the hero isn't being interacted with.
    LaunchedEffect(home.featured.size, heroFocused) {
        while (home.featured.size > 1 && !heroFocused) {
            delay(10_000)
            heroIndex = (heroIndex + 1) % home.featured.size
            backdropItem = home.featured[heroIndex]
        }
    }

    Box(Modifier.fillMaxSize()) {
        // Backdrop of the focused item, fading into the background.
        Crossfade(targetState = backdropItem?.let { TvImg.backdrop(it) }, label = "backdrop") { url ->
            Box(Modifier.fillMaxSize()) {
                if (url != null) AsyncImage(model = url, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(Brush.horizontalGradient(0f to TvColors.background, 0.55f to TvColors.background.copy(alpha = 0.4f), 1f to Color.Transparent)),
                )
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(Brush.verticalGradient(0f to Color.Transparent, 0.45f to Color.Transparent, 0.85f to TvColors.background)),
                )
            }
        }

        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 48.dp)) {
            val featured = home.featured.getOrNull(heroIndex)
            if (featured != null) {
                item("hero") {
                    Column(
                        Modifier
                            .padding(horizontal = TvGutter)
                            .padding(top = 24.dp, bottom = 16.dp)
                            .widthIn(max = 560.dp)
                            .onFocusChanged {
                                heroFocused = it.hasFocus
                                if (it.hasFocus) backdropItem = featured
                            },
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        val logo = TvImg.logo(featured)
                        if (logo != null) {
                            AsyncImage(
                                model = logo, contentDescription = featured.title, contentScale = ContentScale.Fit,
                                alignment = Alignment.CenterStart, modifier = Modifier.fillMaxWidth(0.8f).height(110.dp),
                            )
                        } else {
                            Text(featured.title, style = MaterialTheme.typography.displaySmall, color = TvColors.label, maxLines = 2)
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            formatRating(featured.rating)?.let { TvPill("★ $it") }
                            featured.year?.let { TvPill(it.toString()) }
                            featured.officialRating?.let { TvPill(it) }
                            if (featured.type == ItemType.MOVIE) formatRuntime(featured.runtime)?.let { TvPill(it) }
                            featured.genres.take(2).forEach { TvPill(it) }
                        }
                        featured.overview?.let {
                            Text(it, style = MaterialTheme.typography.bodyLarge, color = TvColors.secondaryLabel, maxLines = 3, overflow = TextOverflow.Ellipsis)
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            TvButton(
                                stringResource(R.string.play), icon = Icons.Rounded.PlayArrow, accent = true,
                                modifier = Modifier.focusRequester(playFocus),
                                onClick = {
                                    val next = featured.nextUp
                                    when {
                                        featured.type == ItemType.SHOW && next != null -> navigator.open(next, playDirectly = true)
                                        featured.type == ItemType.SHOW -> navigator.detail(featured.id)
                                        else -> navigator.open(featured, playDirectly = true)
                                    }
                                },
                            )
                            TvButton(stringResource(R.string.more_info), icon = Icons.Rounded.Info, onClick = { navigator.detail(featured.id) })
                        }
                        if (home.featured.size > 1) {
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                home.featured.indices.forEach { i ->
                                    Box(
                                        Modifier
                                            .size(if (i == heroIndex) 8.dp else 6.dp)
                                            .clip(CircleShape)
                                            .background(if (i == heroIndex) TvColors.label else TvColors.label.copy(alpha = 0.35f)),
                                    )
                                }
                            }
                        }
                    }
                }
            } else {
                item("spacer") { Spacer(Modifier.height(240.dp)) }
            }
            val onFocus: (ItemSummary) -> Unit = { backdropItem = it }
            item("cw") {
                TvShelf(stringResource(R.string.continue_watching), home.continueWatching, { navigator.open(it, playDirectly = true) }, TvCardStyle.Thumb, onFocus)
            }
            item("nu") {
                TvShelf(stringResource(R.string.next_up), home.nextUp, { navigator.open(it, playDirectly = true) }, TvCardStyle.Thumb, onFocus)
            }
            item("rm") { TvShelf(stringResource(R.string.recent_movies), home.recentMovies, { navigator.detail(it.id) }, onFocus = onFocus) }
            item("rs") { TvShelf(stringResource(R.string.recent_shows), home.recentShows, { navigator.detail(it.id) }, onFocus = onFocus) }
            home.rows.forEachIndexed { i, row ->
                item("row-$i") { TvShelf(row.title, row.items, { navigator.detail(it.id) }, onFocus = onFocus) }
            }
        }
    }
}

// ------------------------------------------------------------------ library

private class TvLibraryViewModel(private val type: String) : ViewModel() {
    data class State(
        val items: List<ItemSummary> = emptyList(),
        val total: Int = 0,
        val loading: Boolean = true,
        val error: String? = null,
        val sort: Int = 0,
        val unplayed: Boolean = false,
    )

    val sorts = listOf("title" to "asc", "added" to "desc", "year" to "desc", "rating" to "desc")
    private val _state = MutableStateFlow(State())
    val state = _state.asStateFlow()
    private var loadingMore = false

    init { reload() }

    fun cycleSort() { _state.update { it.copy(sort = (it.sort + 1) % sorts.size) }; reload() }
    fun toggleUnplayed() { _state.update { it.copy(unplayed = !it.unplayed) }; reload() }

    fun reload() = load(reset = true)

    fun loadMore() {
        val s = _state.value
        if (s.loading || loadingMore || s.items.size >= s.total) return
        load(reset = false)
    }

    private fun load(reset: Boolean) {
        val s = _state.value
        if (reset) _state.update { it.copy(loading = true, error = null) } else loadingMore = true
        viewModelScope.launch {
            try {
                val (sort, order) = sorts[s.sort]
                val page = Skjold.graph.repo.items(
                    ItemsQuery(types = listOf(type), sort = sort, order = order, unplayed = s.unplayed, offset = if (reset) 0 else s.items.size),
                )
                _state.update { it.copy(items = if (reset) page.items else it.items + page.items, total = page.total, loading = false) }
            } catch (e: Throwable) {
                _state.update { it.copy(loading = false, error = e.userMessage()) }
            } finally {
                loadingMore = false
            }
        }
    }
}

@Composable
private fun TvLibrary(type: String, navigator: TvNavigator) {
    val vm: TvLibraryViewModel = viewModel(key = "tv-library-$type") { TvLibraryViewModel(type) }
    val state by vm.state.collectAsStateWithLifecycle()
    val sortLabels = listOf(
        stringResource(R.string.sort_title), stringResource(R.string.sort_added),
        stringResource(R.string.sort_year), stringResource(R.string.sort_rating),
    )
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.padding(horizontal = TvGutter, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            TvButton(stringResource(R.string.sort_by, sortLabels[state.sort]), onClick = { vm.cycleSort() })
            TvButton(stringResource(R.string.filter_unwatched), onClick = { vm.toggleUnplayed() }, selected = state.unplayed)
        }
        when {
            state.loading && state.items.isEmpty() -> CenterText(stringResource(R.string.loading))
            state.error != null && state.items.isEmpty() -> TvError(state.error ?: "") { vm.reload() }
            state.items.isEmpty() -> CenterText(stringResource(R.string.nothing_here))
            else -> LazyVerticalGrid(
                columns = GridCells.Adaptive(150.dp),
                contentPadding = PaddingValues(horizontal = TvGutter, vertical = 20.dp),
                horizontalArrangement = Arrangement.spacedBy(24.dp),
                verticalArrangement = Arrangement.spacedBy(28.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                itemsIndexed(state.items) { index, item ->
                    if (index >= state.items.size - 18) LaunchedEffect(state.items.size) { vm.loadMore() }
                    TvItemCard(item, onClick = { navigator.detail(item.id) })
                }
            }
        }
    }
}

// ------------------------------------------------------------------ search

@Composable
private fun TvSearch(navigator: TvNavigator) {
    var query by rememberSaveable { mutableStateOf("") }
    var results by remember { mutableStateOf<SearchResults?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    LaunchedEffect(query) {
        val q = query.trim()
        if (q.length < 2) {
            results = null
            return@LaunchedEffect
        }
        delay(350)
        try {
            results = Skjold.graph.repo.search(q)
            error = null
        } catch (e: Throwable) {
            if (e is kotlinx.coroutines.CancellationException) throw e
            error = e.userMessage()
        }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 48.dp)) {
        item {
            TvTextField(
                query, { query = it }, stringResource(R.string.search_hint),
                imeAction = androidx.compose.ui.text.input.ImeAction.Search,
                modifier = Modifier
                    .padding(horizontal = TvGutter, vertical = 8.dp)
                    .widthIn(max = 720.dp)
                    .focusRequester(focus),
            )
        }
        val r = results
        when {
            error != null -> item { CenterText(error ?: "") }
            r == null -> Unit
            r.isEmpty -> item { CenterText(stringResource(R.string.no_results)) }
            else -> {
                item { TvShelf(stringResource(R.string.section_movies), r.movies, { navigator.detail(it.id) }) }
                item { TvShelf(stringResource(R.string.section_shows), r.shows, { navigator.detail(it.id) }) }
                item { TvShelf(stringResource(R.string.section_episodes), r.episodes, { navigator.detail(it.id) }, TvCardStyle.Thumb) }
                if (r.people.isNotEmpty()) {
                    item {
                        Column(Modifier.padding(top = 20.dp)) {
                            Text(stringResource(R.string.section_people), style = MaterialTheme.typography.titleLarge, color = TvColors.label, modifier = Modifier.padding(start = TvGutter, bottom = 12.dp))
                            LazyRow(contentPadding = PaddingValues(horizontal = TvGutter, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                                items(r.people) { p ->
                                    TvPersonCard(p.name, p.knownFor, Skjold.graph.urls.image(p.profileUrl, 300)) { navigator.person(p.id) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// ------------------------------------------------------------------ settings

@Composable
private fun TvSettings(navigator: TvNavigator) {
    val graph = Skjold.graph
    val scope = rememberCoroutineScope()
    val session by graph.session.state.collectAsStateWithLifecycle()
    val prefs = session.user?.preferences ?: no.skjold.core.model.UserPreferences()
    var error by remember { mutableStateOf<String?>(null) }
    var qualities by remember { mutableStateOf(Qualities.defaults) }
    LaunchedEffect(Unit) {
        qualities = graph.repo.qualities()
        graph.repo.refreshUser()
    }

    fun update(key: String, value: Any?) {
        scope.launch {
            try {
                graph.repo.updatePreferences(mapOf(key to value))
                error = null
            } catch (e: Throwable) {
                error = e.userMessage()
            }
        }
    }
    fun <T> next(list: List<T>, current: T): T = list[(list.indexOf(current) + 1).mod(list.size)]

    val langs = listOf(null, "nor", "eng", "swe", "dan", "fin", "ger", "fre", "spa")
    val modes = listOf("off", "auto", "always", "forcedOnly")
    val modeLabels = mapOf(
        "off" to stringResource(R.string.sub_mode_off), "auto" to stringResource(R.string.sub_mode_auto),
        "always" to stringResource(R.string.sub_mode_always), "forcedOnly" to stringResource(R.string.sub_mode_forced),
    )
    val none = stringResource(R.string.none)
    val on = stringResource(R.string.on)
    val off = stringResource(R.string.off)

    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(horizontal = TvGutter, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        item { SettingsHeader(stringResource(R.string.settings_playback)) }
        item {
            TvListRow(stringResource(R.string.quality), Qualities.label(prefs.qualityWifi), onClick = {
                val ids = qualities.map { it.id }
                update("qualityWifi", next(ids, prefs.qualityWifi))
            })
        }
        item {
            TvListRow(stringResource(R.string.quality_remote), Qualities.label(prefs.qualityCellular), onClick = {
                val ids = qualities.map { it.id }
                update("qualityCellular", next(ids, prefs.qualityCellular))
            })
        }
        item {
            TvListRow(stringResource(R.string.subtitle_language), prefs.subtitleLanguage?.let { languageName(it) } ?: none, onClick = {
                update("subtitleLanguage", next(langs, prefs.subtitleLanguage))
            })
        }
        item {
            TvListRow(stringResource(R.string.subtitle_mode), modeLabels[prefs.subtitleMode] ?: prefs.subtitleMode, onClick = {
                update("subtitleMode", next(modes, prefs.subtitleMode))
            })
        }
        item {
            TvListRow(stringResource(R.string.audio_language), prefs.audioLanguage?.let { languageName(it) } ?: stringResource(R.string.original_language), onClick = {
                update("audioLanguage", next(langs, prefs.audioLanguage))
            })
        }
        item { TvListRow(stringResource(R.string.auto_skip_intro), if (prefs.autoSkipIntro) on else off, onClick = { update("autoSkipIntro", !prefs.autoSkipIntro) }) }
        item { TvListRow(stringResource(R.string.autoplay_next), if (prefs.autoPlayNext) on else off, onClick = { update("autoPlayNext", !prefs.autoPlayNext) }) }
        error?.let { e -> item { Text(e, color = Color(0xFFFF6961), modifier = Modifier.padding(8.dp)) } }

        item { SettingsHeader(stringResource(R.string.settings_account)) }
        item { TvListRow(stringResource(R.string.username), session.user?.displayName ?: "–", onClick = {}) }
        if (session.profilesEnabled && session.householdDevice != false) {
            item { TvListRow(stringResource(R.string.switch_profile), onClick = { navigator.switchProfile() }) }
        }
        if (session.profilesEnabled && session.isAdmin) {
            item {
                TvListRow(
                    stringResource(R.string.household_device),
                    if (session.householdDevice != false) on else off,
                    onClick = {
                        scope.launch {
                            try {
                                graph.repo.setHouseholdDevice(session.householdDevice == false)
                                error = null
                            } catch (e: Throwable) {
                                error = e.userMessage()
                            }
                        }
                    },
                )
            }
        }
        item {
            TvListRow(stringResource(R.string.log_out), onClick = {
                scope.launch {
                    graph.repo.logout()
                    navigator.toLogin()
                }
            })
        }
        item { SettingsHeader(stringResource(R.string.settings_server)) }
        item { TvListRow(stringResource(R.string.server_name), session.serverName ?: "–", onClick = {}) }
        item { TvListRow(stringResource(R.string.server_address), session.serverUrl ?: "–", onClick = {}) }
        item {
            TvListRow(stringResource(R.string.change_server), onClick = {
                scope.launch {
                    graph.session.forgetServer()
                    navigator.toConnect()
                }
            })
        }
        item {
            Text(
                stringResource(R.string.admin_web_hint),
                style = MaterialTheme.typography.bodySmall,
                color = TvColors.secondaryLabel,
                modifier = Modifier.padding(top = 24.dp),
            )
        }
    }
}

@Composable
private fun SettingsHeader(text: String) {
    Text(text.uppercase(), style = MaterialTheme.typography.labelSmall, color = TvColors.secondaryLabel, modifier = Modifier.padding(top = 20.dp, bottom = 6.dp, start = 18.dp))
}

// ------------------------------------------------------------------ shared bits

@Composable
fun CenterText(text: String) {
    Box(Modifier.fillMaxWidth().padding(48.dp), contentAlignment = Alignment.Center) {
        Text(text, style = MaterialTheme.typography.titleMedium, color = TvColors.secondaryLabel)
    }
}

@Composable
fun TvError(message: String, onRetry: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(48.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(message, style = MaterialTheme.typography.titleMedium, color = TvColors.label)
        TvButton(stringResource(R.string.retry), onClick = onRetry, accent = true)
    }
}

@Composable
fun TvPersonCard(name: String, role: String?, imageUrl: String?, onClick: () -> Unit) {
    Column(Modifier.width(130.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Surface(
            onClick = onClick,
            modifier = Modifier.size(120.dp),
            shape = ClickableSurfaceDefaults.shape(shape = CircleShape),
            scale = ClickableSurfaceDefaults.scale(focusedScale = 1.08f),
            border = ClickableSurfaceDefaults.border(
                focusedBorder = androidx.tv.material3.Border(androidx.compose.foundation.BorderStroke(3.dp, TvColors.accent), shape = CircleShape),
            ),
            colors = ClickableSurfaceDefaults.colors(containerColor = TvColors.placeholder, focusedContainerColor = TvColors.placeholder),
        ) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(name.split(" ").mapNotNull { it.firstOrNull()?.toString() }.take(2).joinToString(""), color = TvColors.secondaryLabel)
                if (imageUrl != null) AsyncImage(model = imageUrl, contentDescription = name, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize().clip(CircleShape))
            }
        }
        Spacer(Modifier.height(8.dp))
        Text(name, style = MaterialTheme.typography.titleSmall, color = TvColors.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
        if (!role.isNullOrBlank()) Text(role, style = MaterialTheme.typography.bodySmall, color = TvColors.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
