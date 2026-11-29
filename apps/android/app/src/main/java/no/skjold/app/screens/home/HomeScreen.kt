package no.skjold.app.screens.home

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.LibraryAdd
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.screens.profiles.ProfileMenuButton
import no.skjold.app.ui.components.AccentButton
import no.skjold.app.ui.components.EmptyState
import no.skjold.app.ui.components.ErrorBox
import no.skjold.app.ui.components.GlassButton
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.Img
import no.skjold.app.ui.components.LoadingBox
import no.skjold.app.ui.components.Pill
import no.skjold.app.ui.components.Shelf
import no.skjold.app.ui.components.ShelfStyle
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.rememberAsync
import no.skjold.app.ui.theme.Skj
import no.skjold.app.cast.CastButton
import no.skjold.core.Skjold
import no.skjold.core.model.HomeResponse
import no.skjold.core.model.ItemDetail
import no.skjold.core.model.ItemType
import no.skjold.core.ui.Async
import no.skjold.core.util.formatRating
import no.skjold.core.util.formatRuntime

@Composable
fun HomeScreen(navigator: Navigator) {
    val vm = rememberAsync("home") { Skjold.graph.repo.home() }
    val state by vm.state.collectAsStateWithLifecycle()
    // Coming back from the player: refresh "continue watching" quietly.
    LaunchedEffect(Unit) { vm.refreshIfOlderThan(5_000) }

    when (val s = state) {
        is Async.Loading -> LoadingBox()
        is Async.Failure -> ErrorBox(
            message = s.message,
            offline = s.offline,
            onRetry = { vm.reload() },
            secondaryAction = stringResource(R.string.go_to_downloads) to { navigator.downloads() },
        )
        is Async.Success -> HomeContent(s.value, navigator)
    }
}

@Composable
private fun HomeContent(home: HomeResponse, navigator: Navigator) {
    val empty = home.featured.isEmpty() && home.continueWatching.isEmpty() && home.recentMovies.isEmpty() &&
        home.recentShows.isEmpty() && home.rows.all { it.items.isEmpty() }
    Box(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
            if (home.featured.isNotEmpty()) {
                item("hero") { Hero(home.featured, navigator) }
            } else {
                item("spacer") { Spacer(Modifier.statusBarsPadding().height(64.dp)) }
            }
            if (empty) {
                item("empty") {
                    EmptyState(
                        stringResource(R.string.library_empty_title),
                        stringResource(R.string.library_empty_message),
                        Icons.Rounded.LibraryAdd,
                    )
                }
            }
            item("continue") {
                Shelf(
                    stringResource(R.string.continue_watching), home.continueWatching,
                    onClick = { navigator.open(it, playDirectly = true) },
                    style = ShelfStyle.Thumb,
                    onLongClick = { navigator.detail(it.id) },
                )
            }
            item("nextup") {
                Shelf(
                    stringResource(R.string.next_up), home.nextUp,
                    onClick = { navigator.open(it, playDirectly = true) },
                    style = ShelfStyle.Thumb,
                    onLongClick = { navigator.detail(it.id) },
                )
            }
            item("recentMovies") {
                Shelf(stringResource(R.string.recent_movies), home.recentMovies, onClick = { navigator.detail(it.id) })
            }
            item("recentShows") {
                Shelf(stringResource(R.string.recent_shows), home.recentShows, onClick = { navigator.detail(it.id) })
            }
            home.rows.forEachIndexed { index, row ->
                item("row-$index") { Shelf(row.title, row.items, onClick = { navigator.detail(it.id) }) }
            }
        }
        // Floating buttons over the hero: «Koble til en enhet» (scan a TV's QR code) + settings.
        Row(
            Modifier
                .align(Alignment.TopEnd)
                .statusBarsPadding()
                .padding(top = 8.dp, end = Skj.gutter),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // Chromecast: pick a TV – Play then casts and the phone becomes the remote.
            CastButton(Modifier.clip(CircleShape).background(Skj.colors.glass))
            GlassIconButton(
                Icons.Rounded.QrCodeScanner,
                stringResource(R.string.link_device),
                onClick = { navigator.linkDevice() },
            )
            GlassIconButton(
                Icons.Rounded.CalendarMonth,
                stringResource(R.string.calendar),
                onClick = { navigator.calendar() },
            )
            // Profile menu: «Bytt profil», «Søk og last ned», «Innstillinger» …
            ProfileMenuButton(navigator)
        }
    }
}

@Composable
private fun Hero(featured: List<ItemDetail>, navigator: Navigator) {
    val c = Skj.colors
    val config = LocalConfiguration.current
    val height = (config.screenHeightDp * 0.66f).coerceIn(420f, 720f).dp
    val pager = rememberPagerState { featured.size }

    LaunchedEffect(pager, featured.size) {
        while (featured.size > 1) {
            kotlinx.coroutines.delay(8_000)
            if (!pager.isScrollInProgress) pager.animateScrollToPage((pager.currentPage + 1) % featured.size)
        }
    }

    Box(Modifier.fillMaxWidth().height(height)) {
        HorizontalPager(state = pager, modifier = Modifier.fillMaxSize()) { page ->
            val item = featured[page]
            Box(Modifier.fillMaxSize()) {
                SkjoldImage(Img.backdrop(item, 1280), item.title, Modifier.fillMaxSize())
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(
                            Brush.verticalGradient(
                                0f to Color.Black.copy(alpha = 0.35f),
                                0.25f to Color.Transparent,
                                0.55f to c.background.copy(alpha = 0.35f),
                                1f to c.background,
                            ),
                        ),
                )
                HeroInfo(
                    item,
                    navigator,
                    Modifier
                        .align(Alignment.BottomStart)
                        .padding(horizontal = Skj.gutter)
                        .padding(bottom = 36.dp),
                )
            }
        }
        if (featured.size > 1) {
            Row(
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                repeat(featured.size) { i ->
                    Box(
                        Modifier
                            .size(if (i == pager.currentPage) 8.dp else 6.dp)
                            .clip(CircleShape)
                            .background(if (i == pager.currentPage) c.label else c.label.copy(alpha = 0.35f)),
                    )
                }
            }
        }
    }
}

@Composable
private fun HeroInfo(item: ItemDetail, navigator: Navigator, modifier: Modifier) {
    val c = Skj.colors
    Column(modifier.widthIn(max = 560.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        val logo = Img.logo(item)
        if (logo != null) {
            SkjoldImageLogo(logo, item.title)
        } else {
            Text(item.title, style = MaterialTheme.typography.headlineLarge, color = c.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            formatRating(item.rating)?.let { Pill("★ $it") }
            item.year?.let { Pill(it.toString()) }
            item.officialRating?.let { Pill(it) }
            if (item.type == ItemType.MOVIE) formatRuntime(item.runtime)?.let { Pill(it) }
            item.genres.take(2).forEach { Pill(it) }
        }
        item.overview?.let {
            Text(it, style = MaterialTheme.typography.bodyMedium, color = c.secondaryLabel, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            AccentButton(
                stringResource(R.string.play),
                icon = Icons.Rounded.PlayArrow,
                onClick = {
                    val target = if (item.type == ItemType.SHOW) item.nextUp else null
                    when {
                        target != null -> navigator.open(target, playDirectly = true)
                        item.type == ItemType.SHOW -> navigator.detail(item.id)
                        else -> navigator.open(item, playDirectly = true)
                    }
                },
            )
            GlassButton(stringResource(R.string.more_info), icon = Icons.Rounded.Info, onClick = { navigator.detail(item.id) })
        }
    }
}

@Composable
private fun SkjoldImageLogo(url: String, title: String) {
    AsyncImage(
        model = url,
        contentDescription = title,
        contentScale = ContentScale.Fit,
        alignment = Alignment.CenterStart,
        modifier = Modifier
            .fillMaxWidth(0.7f)
            .height(90.dp),
    )
}
