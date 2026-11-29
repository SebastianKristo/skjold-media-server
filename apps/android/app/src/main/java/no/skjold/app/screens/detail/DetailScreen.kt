package no.skjold.app.screens.detail

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.DownloadDone
import androidx.compose.material.icons.rounded.Downloading
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import coil3.compose.AsyncImage
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.screens.arr.MissingEpisodesSection
import no.skjold.app.ui.components.AccentButton
import no.skjold.app.ui.components.ChoiceChip
import no.skjold.app.ui.components.ErrorBox
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.Img
import no.skjold.app.ui.components.LoadingBox
import no.skjold.app.ui.components.PersonCircle
import no.skjold.app.ui.components.Pill
import no.skjold.app.ui.components.PlayedBadge
import no.skjold.app.ui.components.ProgressLine
import no.skjold.app.ui.components.SectionHeader
import no.skjold.app.ui.components.Shelf
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.components.fadeToBackground
import no.skjold.app.ui.theme.Skj
import no.skjold.app.cast.CastButton
import no.skjold.core.Skjold
import no.skjold.core.download.OfflineItem
import no.skjold.core.model.BaseItem
import no.skjold.core.model.ItemDetail
import no.skjold.core.model.ItemSummary
import no.skjold.core.model.ItemType
import no.skjold.core.util.crewLines
import no.skjold.core.util.displayRole
import no.skjold.core.util.formatDate
import no.skjold.core.util.formatRuntime
import no.skjold.core.util.formatStars
import no.skjold.core.util.seasonEpisodeText

@Composable
fun DetailScreen(id: String, navigator: Navigator) {
    val vm: DetailViewModel = viewModel(key = "detail-$id") { DetailViewModel(id) }
    val state by vm.state.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }

    LaunchedEffect(state.message) {
        state.message?.let {
            snackbar.showSnackbar(it)
            vm.consumeMessage()
        }
    }
    // Refresh progress/watched state when returning from the player.
    LaunchedEffect(Unit) { if (state.detail != null) vm.load(silent = true) }

    Box(Modifier.fillMaxSize()) {
        val detail = state.detail
        when {
            detail != null -> DetailContent(detail, state, vm, navigator)
            state.loading -> LoadingBox()
            else -> ErrorBox(state.error ?: "", offline = state.offline, onRetry = { vm.load() })
        }
        GlassIconButton(
            Icons.AutoMirrored.Rounded.ArrowBack,
            stringResource(R.string.back),
            onClick = { navigator.back() },
            modifier = Modifier
                .statusBarsPadding()
                .padding(start = Skj.gutter, top = 8.dp),
        )
        // Chromecast: pick a TV, then «Spill av» casts (a series continues episode by episode on the TV).
        CastButton(
            Modifier
                .align(Alignment.TopEnd)
                .statusBarsPadding()
                .padding(end = Skj.gutter, top = 8.dp)
                .clip(androidx.compose.foundation.shape.CircleShape)
                .background(Skj.colors.glass),
        )
        SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).padding(16.dp))
        if (state.busy) {
            CircularProgressIndicator(
                color = Skj.colors.accent,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding()
                    .padding(top = 14.dp)
                    .size(24.dp),
                strokeWidth = 2.5.dp,
            )
        }
    }
}

private enum class DetailDialog { None, Quality, QualitySeason, Identify, Segments, DeleteDownload }

@Composable
private fun DetailContent(detail: ItemDetail, state: DetailUiState, vm: DetailViewModel, navigator: Navigator) {
    val c = Skj.colors
    val context = LocalContext.current
    val graph = Skjold.graph
    val session by graph.session.state.collectAsStateWithLifecycle()
    val downloads by graph.downloads.items.collectAsStateWithLifecycle()
    val offline: OfflineItem? = downloads.firstOrNull { it.itemId == detail.id }
    val isTablet = LocalConfiguration.current.screenWidthDp >= 600
    var dialog by remember { mutableStateOf(DetailDialog.None) }
    var menuOpen by remember { mutableStateOf(false) }

    val notificationPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    fun requestNotificationsIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
    }

    val texts = DetailTexts(
        refreshed = stringResource(R.string.metadata_refreshed),
        matched = stringResource(R.string.match_updated),
        detectQueued = stringResource(R.string.segments_detect_queued),
        downloadQueued = stringResource(R.string.download_queued),
        downloadQueuedMany = stringResource(R.string.download_queued_many),
    )

    Box(Modifier.fillMaxSize()) {
        // Glassy page background: heavily blurred, dimmed backdrop (blur needs API 31+, otherwise just dim).
        AsyncImage(
            model = Img.backdrop(detail, 780),
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .fillMaxSize()
                .blur(80.dp),
            alpha = 0.35f,
        )
        Box(Modifier.fillMaxSize().background(c.background.copy(alpha = 0.78f)))

        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 40.dp)) {
            item("header") {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .then(if (isTablet) Modifier.height(460.dp) else Modifier.aspectRatio(0.95f)),
                ) {
                    SkjoldImage(Img.backdrop(detail, 1280), detail.title, Modifier.fillMaxSize())
                    Box(Modifier.fillMaxSize().fadeToBackground(c.background, 0.3f))
                    Column(
                        Modifier
                            .align(Alignment.BottomStart)
                            .padding(horizontal = Skj.gutter)
                            .widthIn(max = 640.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (detail.type == ItemType.EPISODE && detail.showTitle != null) {
                            Text(
                                detail.showTitle!!,
                                style = MaterialTheme.typography.titleMedium,
                                color = c.accent,
                                modifier = Modifier.clickable { detail.showId?.let(navigator::detail) },
                            )
                        }
                        val logo = Img.logo(detail)
                        if (logo != null && detail.type != ItemType.EPISODE) {
                            AsyncImage(
                                model = logo,
                                contentDescription = detail.title,
                                contentScale = ContentScale.Fit,
                                alignment = Alignment.CenterStart,
                                modifier = Modifier
                                    .fillMaxWidth(0.75f)
                                    .height(96.dp),
                            )
                        } else {
                            Text(detail.title, style = MaterialTheme.typography.headlineLarge, color = c.label)
                        }
                    }
                }
            }

            item("meta") { MetaLine(detail, Modifier.padding(horizontal = Skj.gutter, vertical = 8.dp)) }

            item("actions") {
                Column(Modifier.padding(horizontal = Skj.gutter), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    PlayButton(detail, offline, navigator)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        GlassIconButton(
                            if (detail.userData.played) Icons.Rounded.CheckCircle else Icons.Rounded.Check,
                            stringResource(if (detail.userData.played) R.string.mark_unwatched else R.string.mark_watched),
                            onClick = { vm.togglePlayed() },
                            active = detail.userData.played,
                        )
                        GlassIconButton(
                            if (detail.userData.favorite) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                            stringResource(R.string.favorite),
                            onClick = { vm.toggleFavorite() },
                            active = detail.userData.favorite,
                        )
                        if (detail.type == ItemType.MOVIE || detail.type == ItemType.EPISODE) {
                            DownloadButton(offline) {
                                dialog = if (offline == null || offline.status == "failed") DetailDialog.Quality else DetailDialog.DeleteDownload
                            }
                        }
                        detail.trailerUrl?.let { url ->
                            GlassIconButton(Icons.Rounded.Movie, stringResource(R.string.trailer), onClick = {
                                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
                            })
                        }
                        Box {
                            GlassIconButton(Icons.Rounded.MoreHoriz, stringResource(R.string.more), onClick = { menuOpen = true })
                            DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                                DropdownMenuItem(
                                    text = { Text(stringResource(if (detail.userData.played) R.string.mark_unwatched else R.string.mark_watched)) },
                                    leadingIcon = { Icon(Icons.Rounded.Check, null) },
                                    onClick = { menuOpen = false; vm.togglePlayed() },
                                )
                                if (detail.type == ItemType.SHOW || detail.type == ItemType.SEASON) {
                                    DropdownMenuItem(
                                        text = { Text(stringResource(R.string.download_all)) },
                                        leadingIcon = { Icon(Icons.Rounded.Download, null) },
                                        onClick = { menuOpen = false; dialog = DetailDialog.QualitySeason },
                                    )
                                }
                                if (session.isAdmin) {
                                    HorizontalDivider()
                                    DropdownMenuItem(
                                        text = { Text(stringResource(R.string.fix_match)) },
                                        leadingIcon = { Icon(Icons.Rounded.Search, null) },
                                        onClick = { menuOpen = false; dialog = DetailDialog.Identify },
                                    )
                                    DropdownMenuItem(
                                        text = { Text(stringResource(R.string.refresh_metadata)) },
                                        leadingIcon = { Icon(Icons.Rounded.Refresh, null) },
                                        onClick = { menuOpen = false; vm.refreshMetadata(texts.refreshed) },
                                    )
                                    if (detail.type == ItemType.MOVIE || detail.type == ItemType.EPISODE) {
                                        DropdownMenuItem(
                                            text = { Text(stringResource(R.string.edit_segments)) },
                                            leadingIcon = { Icon(Icons.Rounded.Edit, null) },
                                            onClick = { menuOpen = false; dialog = DetailDialog.Segments },
                                        )
                                    }
                                    if (detail.type != ItemType.MOVIE) {
                                        DropdownMenuItem(
                                            text = { Text(stringResource(R.string.detect_segments)) },
                                            leadingIcon = { Icon(Icons.Rounded.AutoAwesome, null) },
                                            onClick = { menuOpen = false; vm.detectSegments(texts.detectQueued) },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            item("overview") { Overview(detail, Modifier.padding(horizontal = Skj.gutter, vertical = 16.dp)) }

            if (detail.type == ItemType.SHOW && state.seasons.isNotEmpty()) {
                item("seasons") {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = Skj.gutter),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.padding(top = 8.dp, bottom = 4.dp),
                    ) {
                        items(state.seasons) { season ->
                            ChoiceChip(season.title, season.id == state.selectedSeasonId, { vm.selectSeason(season.id) })
                        }
                    }
                }
            }
            if (detail.type == ItemType.SHOW || detail.type == ItemType.SEASON) {
                if (state.episodesLoading) {
                    item("episodes-loading") {
                        Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = c.accent)
                        }
                    }
                }
                items(state.episodes, key = { "ep-" + it.id }) { ep ->
                    EpisodeRow(
                        ep,
                        downloads.firstOrNull { it.itemId == ep.id },
                        onPlay = {
                            val off = graph.downloads.completed(ep.id) != null
                            navigator.play(ep.id, ep.userData.position.takeIf { !ep.userData.played && it > 0 }, off)
                        },
                        onOpen = { navigator.detail(ep.id) },
                        onTogglePlayed = { vm.toggleEpisodePlayed(ep) },
                    )
                }
            }

            if (detail.type == ItemType.SHOW && state.missing.isNotEmpty()) {
                item("missing") {
                    MissingEpisodesSection(
                        episodes = state.missing,
                        busy = state.missingBusy,
                        requested = state.missingRequested,
                        onDownload = { eps -> vm.requestMissing(eps) { it.serverText } },
                        modifier = Modifier.padding(horizontal = Skj.gutter),
                    )
                }
            }

            if (detail.cast.isNotEmpty() || detail.crew.isNotEmpty()) {
                item("cast") {
                    Column {
                        SectionHeader(stringResource(R.string.cast_and_crew))
                        LazyRow(contentPadding = PaddingValues(horizontal = Skj.gutter), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            // Episodes: the show's regulars first, then the episode's guest stars («Tuco (gjest)»)
                            items(detail.cast + detail.crew) { credit ->
                                PersonCircle(credit.name, credit.displayRole(), Img.person(credit.profileUrl), onClick = { navigator.person(credit.personId) })
                            }
                        }
                    }
                }
            }

            item("info") { InfoSection(detail, Modifier.padding(horizontal = Skj.gutter)) }

            if (state.similar.isNotEmpty()) {
                item("similar") { Shelf(stringResource(R.string.more_like_this), state.similar, onClick = { navigator.detail(it.id) }) }
            }
        }
    }

    // ---- dialogs
    when (dialog) {
        DetailDialog.Quality, DetailDialog.QualitySeason -> QualityDialog(
            title = stringResource(R.string.download_quality),
            initial = session.user?.preferences?.qualityCellular ?: "720p-3",
            onDismiss = { dialog = DetailDialog.None },
            onPick = { q ->
                requestNotificationsIfNeeded()
                val target: BaseItem = if (dialog == DetailDialog.QualitySeason && detail.type == ItemType.SHOW) {
                    state.seasons.firstOrNull { it.id == state.selectedSeasonId } ?: detail
                } else detail
                vm.download(target, q) { n -> if (n > 1) texts.downloadQueuedMany.format(n) else texts.downloadQueued }
            },
        )
        DetailDialog.Identify -> IdentifyDialog(detail, onDismiss = { dialog = DetailDialog.None }) { r ->
            vm.identify(r.tmdbId, texts.matched)
        }
        DetailDialog.Segments -> SegmentsDialog(detail, onDismiss = { dialog = DetailDialog.None }) { msg -> vm.showMessage(msg) }
        DetailDialog.DeleteDownload -> ConfirmDialog(
            title = stringResource(R.string.delete_download),
            message = stringResource(R.string.delete_download_message),
            confirmText = stringResource(R.string.delete),
            onConfirm = { vm.deleteDownload(detail.id) },
            onDismiss = { dialog = DetailDialog.None },
        )
        DetailDialog.None -> Unit
    }
}

private data class DetailTexts(
    val refreshed: String,
    val matched: String,
    val detectQueued: String,
    val downloadQueued: String,
    val downloadQueuedMany: String,
)

@Composable
private fun MetaLine(detail: ItemDetail, modifier: Modifier) {
    val c = Skj.colors
    val source = detail.mediaSources.firstOrNull()
    FlowRow(modifier, horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        val isEpisode = detail.type == ItemType.EPISODE
        val line = listOfNotNull(
            if (isEpisode) detail.seasonEpisodeText() else null,
            // Episodes: air date «20. november 2026»; others: year
            if (isEpisode) formatDate(detail.premiereDate) ?: detail.year?.toString() else detail.year?.toString(),
            formatStars(detail.rating),
            formatRuntime(detail.runtime),
            if (detail.type == ItemType.SHOW) detail.childCount?.let { n -> if (n == 1) "1 sesong" else "$n sesonger" } else null,
        ).joinToString("  ·  ")
        if (line.isNotEmpty()) {
            Text(line, style = MaterialTheme.typography.bodyMedium, color = c.secondaryLabel, modifier = Modifier.align(Alignment.CenterVertically))
        }
        detail.officialRating?.let { Pill(it) }
        val video = source?.video
        if (video != null) {
            if (video.width >= 3200 || video.height >= 2000) Pill("4K", emphasized = true)
            else if (video.height >= 1000) Pill("HD")
            when (video.hdr) {
                "DV" -> Pill("Dolby Vision", emphasized = true)
                "HDR10", "HLG" -> Pill(video.hdr, emphasized = true)
                else -> Unit
            }
        }
        val audio = source?.audioTracks?.firstOrNull { it.default } ?: source?.audioTracks?.firstOrNull()
        if (audio != null) {
            val codec = audio.codec.lowercase()
            if (codec.contains("eac3") || codec.contains("ac3") || codec.contains("truehd")) Pill("Dolby")
            if (audio.channels >= 6) Pill(if (audio.channels >= 8) "7.1" else "5.1")
        }
        if (source?.subtitleTracks?.isNotEmpty() == true) Pill("CC")
    }
}

@Composable
private fun PlayButton(detail: ItemDetail, offline: OfflineItem?, navigator: Navigator) {
    val target: BaseItem? = when (detail.type) {
        ItemType.SHOW -> detail.nextUp
        ItemType.SEASON -> null
        else -> detail
    }
    if (target == null) return
    val ud = target.userData
    val resume = !ud.played && ud.position > 30
    val remaining = target.runtime?.let { (it - ud.position).coerceAtLeast(0.0) }
    val label = when {
        detail.type == ItemType.SHOW -> {
            val code = if (target.seasonNumber != null) "S${target.seasonNumber} E${target.episodeNumber}" else ""
            stringResource(if (resume) R.string.resume_episode else R.string.play_episode, code)
        }
        resume -> stringResource(R.string.resume_remaining, formatRuntime(remaining) ?: "")
        else -> stringResource(R.string.play)
    }
    val localCopy = (if (target.id == detail.id) offline else Skjold.graph.downloads.get(target.id))?.takeIf { it.isCompleted }
    AccentButton(
        text = label,
        icon = Icons.Rounded.PlayArrow,
        progress = if (resume) ud.progress.toFloat() else null,
        onClick = { navigator.play(target.id, if (resume) ud.position else null, offline = localCopy != null) },
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
private fun DownloadButton(offline: OfflineItem?, onClick: () -> Unit) {
    val c = Skj.colors
    when {
        offline == null || offline.status == "failed" ->
            GlassIconButton(Icons.Rounded.Download, stringResource(R.string.download), onClick = onClick)
        offline.isCompleted ->
            GlassIconButton(Icons.Rounded.DownloadDone, stringResource(R.string.downloaded), onClick = onClick, active = true)
        else -> Box(contentAlignment = Alignment.Center) {
            GlassIconButton(Icons.Rounded.Downloading, stringResource(R.string.downloading), onClick = onClick)
            CircularProgressIndicator(
                progress = { offline.progress.toFloat().coerceIn(0f, 1f) },
                color = c.accent,
                trackColor = Color.Transparent,
                strokeWidth = 2.dp,
                modifier = Modifier.size(44.dp),
            )
        }
    }
}

@Composable
private fun Overview(detail: ItemDetail, modifier: Modifier) {
    val c = Skj.colors
    var expanded by remember { mutableStateOf(false) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        detail.tagline?.takeIf { it.isNotBlank() }?.let {
            Text(it, style = MaterialTheme.typography.titleMedium, fontStyle = FontStyle.Italic, color = c.label)
        }
        detail.overview?.takeIf { it.isNotBlank() }?.let {
            Text(
                it,
                style = MaterialTheme.typography.bodyLarge,
                color = c.secondaryLabel,
                maxLines = if (expanded) Int.MAX_VALUE else 4,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.clickable { expanded = !expanded },
            )
        }
        // «Regi: …» / «Manus: …» / «Skapt av: …»
        detail.crewLines().forEach { (label, names) ->
            Text("$label: $names", style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel)
        }
        if (detail.genres.isNotEmpty()) {
            Text(detail.genres.joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel)
        }
    }
}

@Composable
private fun EpisodeRow(
    ep: ItemSummary,
    offline: OfflineItem?,
    onPlay: () -> Unit,
    onOpen: () -> Unit,
    onTogglePlayed: () -> Unit,
) {
    val c = Skj.colors
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onPlay)
            .padding(horizontal = Skj.gutter, vertical = 10.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Box(
            Modifier
                .width(150.dp)
                .aspectRatio(16f / 9f)
                .clip(RoundedCornerShape(10.dp)),
        ) {
            SkjoldImage(Img.thumb(ep, 400), ep.title, Modifier.fillMaxSize())
            if (ep.userData.played) PlayedBadge(Modifier.align(Alignment.TopEnd).padding(5.dp))
            if (!ep.userData.played && ep.userData.progress > 0.01) {
                ProgressLine(
                    ep.userData.progress.toFloat(),
                    Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(6.dp),
                )
            }
            if (offline?.isCompleted == true) {
                Icon(
                    Icons.Rounded.DownloadDone, null, tint = Color.White,
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .padding(5.dp)
                        .size(18.dp),
                )
            }
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                listOfNotNull(ep.episodeNumber?.let { "$it." }, ep.title).joinToString(" "),
                style = MaterialTheme.typography.titleSmall,
                color = c.label,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.clickable(onClick = onOpen),
            )
            // «17. januar 2025 · 53 min · ★ 7,6»
            listOfNotNull(formatDate(ep.premiereDate), formatRuntime(ep.runtime), formatStars(ep.rating)).joinToString(" · ").takeIf { it.isNotEmpty() }?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            ep.overview?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        IconButton(onClick = onTogglePlayed) {
            Icon(
                if (ep.userData.played) Icons.Rounded.CheckCircle else Icons.Rounded.Check,
                stringResource(if (ep.userData.played) R.string.mark_unwatched else R.string.mark_watched),
                tint = if (ep.userData.played) c.success else c.secondaryLabel,
            )
        }
    }
}

@Composable
private fun InfoSection(detail: ItemDetail, modifier: Modifier) {
    val c = Skj.colors
    val dateLabel = stringResource(
        when (detail.type) {
            ItemType.EPISODE -> R.string.info_aired
            ItemType.SHOW -> R.string.info_first_episode
            else -> R.string.info_premiere
        },
    )
    val rows = listOfNotNull(
        detail.originalTitle?.takeIf { it != detail.title }?.let { stringResource(R.string.info_original_title) to it },
        if (detail.type == ItemType.EPISODE) detail.seasonEpisodeText()?.let { stringResource(R.string.info_episode) to it } else null,
        formatDate(detail.premiereDate)?.let { dateLabel to it },
        detail.studios.takeIf { it.isNotEmpty() }?.let {
            stringResource(if (detail.type == ItemType.MOVIE) R.string.info_studio else R.string.info_network) to it.take(3).joinToString()
        },
        detail.status?.let { stringResource(R.string.info_status) to (if (it == "Ended") "Avsluttet" else if (it == "Returning Series") "Pågående" else it) },
        detail.mediaSources.firstOrNull()?.let { s ->
            stringResource(R.string.info_file) to listOfNotNull(
                s.container.uppercase(),
                s.video?.let { v -> "${v.codec.uppercase()} ${v.width}×${v.height}" },
                s.audioTracks.firstOrNull()?.codec?.uppercase(),
            ).joinToString(" · ")
        },
    )
    if (rows.isEmpty()) return
    Column(modifier.padding(top = 12.dp)) {
        SectionHeaderPlain(stringResource(R.string.information))
        rows.forEach { (k, v) ->
            Row(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                Text(k, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, modifier = Modifier.width(120.dp))
                Text(v, style = MaterialTheme.typography.bodySmall, color = c.label, fontWeight = FontWeight.Medium)
            }
            HorizontalDivider(color = c.separator)
        }
    }
}

@Composable
private fun SectionHeaderPlain(title: String) {
    Text(title, style = MaterialTheme.typography.titleLarge, color = Skj.colors.label, modifier = Modifier.padding(top = 12.dp, bottom = 8.dp))
}

