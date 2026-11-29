package no.skjold.app.screens.detail

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import no.skjold.core.Skjold
import no.skjold.core.api.userMessage
import no.skjold.core.model.ArrEpisode
import no.skjold.core.model.BaseItem
import no.skjold.core.model.EpisodeRef
import no.skjold.core.model.ItemDetail
import no.skjold.core.model.ItemSummary
import no.skjold.core.model.ItemType
import no.skjold.core.model.Quality

data class DetailUiState(
    val loading: Boolean = true,
    val error: String? = null,
    val offline: Boolean = false,
    val detail: ItemDetail? = null,
    val seasons: List<ItemSummary> = emptyList(),
    val selectedSeasonId: String? = null,
    val episodes: List<ItemSummary> = emptyList(),
    val episodesLoading: Boolean = false,
    val similar: List<ItemSummary> = emptyList(),
    val busy: Boolean = false,
    val message: String? = null,
    /** «Manglende episoder» from Sonarr (docs/ARR.md) – only for shows with a tvdb id when Sonarr is set up. */
    val missing: List<ArrEpisode> = emptyList(),
    val missingTvdbId: Long? = null,
    val missingBusy: Set<String> = emptySet(),
    val missingRequested: Set<String> = emptySet(),
)

class DetailViewModel(private val id: String) : ViewModel() {
    private val graph = Skjold.graph
    private val repo = graph.repo
    private val _state = MutableStateFlow(DetailUiState())
    val state: StateFlow<DetailUiState> = _state.asStateFlow()
    private var episodesJob: Job? = null

    init {
        load()
    }

    fun load(silent: Boolean = false) {
        viewModelScope.launch {
            if (!silent) _state.update { it.copy(loading = true, error = null) }
            try {
                val similarAsync = async { repo.similar(id) }
                val detail = repo.item(id)
                applyDetail(detail)
                _state.update { it.copy(similar = similarAsync.await()) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                val offlineDetail = graph.downloads.readDetail(id)
                if (offlineDetail != null) {
                    applyDetail(offlineDetail)
                    _state.update { it.copy(offline = true) }
                } else if (!silent) {
                    _state.update { it.copy(loading = false, error = e.userMessage(), offline = e is java.io.IOException) }
                }
            }
        }
    }

    private suspend fun applyDetail(detail: ItemDetail) {
        _state.update { it.copy(loading = false, error = null, detail = detail) }
        when (detail.type) {
            ItemType.SHOW -> {
                val seasons = detail.seasons ?: runCatching { repo.children(detail.id) }.getOrDefault(emptyList())
                val keep = _state.value.selectedSeasonId?.takeIf { sel -> seasons.any { it.id == sel } }
                // Default: season of the next-up episode, else the first season.
                val initial = keep ?: detail.nextUp?.seasonId?.takeIf { sid -> seasons.any { it.id == sid } } ?: seasons.firstOrNull()?.id
                _state.update { it.copy(seasons = seasons) }
                if (initial != null) selectSeason(initial)
                loadMissing(detail)
            }
            ItemType.SEASON -> {
                _state.update { it.copy(selectedSeasonId = detail.id) }
                loadEpisodes(detail.id)
            }
            else -> Unit
        }
    }

    fun selectSeason(seasonId: String) {
        _state.update { it.copy(selectedSeasonId = seasonId) }
        loadEpisodes(seasonId)
    }

    private fun loadEpisodes(seasonId: String) {
        episodesJob?.cancel()
        episodesJob = viewModelScope.launch {
            _state.update { it.copy(episodesLoading = it.episodes.isEmpty()) }
            val episodes = runCatching { repo.children(seasonId) }.getOrNull()
            _state.update { it.copy(episodes = episodes ?: it.episodes, episodesLoading = false) }
        }
    }

    private fun loadMissing(detail: ItemDetail) {
        val tvdb = detail.externalIds.tvdb ?: return
        if (graph.session.current.arr?.sonarr != true) return
        viewModelScope.launch {
            val show = runCatching { repo.arrShow(tvdb) }.getOrNull() ?: return@launch
            _state.update { it.copy(missing = show.missingEpisodes(), missingTvdbId = tvdb) }
        }
    }

    /** «Last ned» for one or all missing episodes. */
    fun requestMissing(episodes: List<ArrEpisode>, done: (ArrRequestText) -> String) {
        val tvdb = _state.value.missingTvdbId ?: return
        val keys = episodes.map { it.code }.toSet()
        if (keys.isEmpty()) return
        _state.update { it.copy(missingBusy = it.missingBusy + keys) }
        viewModelScope.launch {
            try {
                val request = repo.requestEpisodes(tvdb, episodes.map { EpisodeRef(it.seasonNumber, it.episodeNumber) })
                _state.update {
                    it.copy(
                        missingRequested = it.missingRequested + keys,
                        message = done(ArrRequestText(no.skjold.core.util.ArrLabels.requestCreated(request), keys.size)),
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                _state.update { it.copy(message = e.userMessage()) }
            } finally {
                _state.update { it.copy(missingBusy = it.missingBusy - keys) }
            }
        }
    }

    fun togglePlayed() {
        val d = _state.value.detail ?: return
        launchAction {
            val ud = repo.setPlayed(d.id, !d.userData.played)
            _state.update { s -> s.copy(detail = s.detail?.copy(userData = ud)) }
            if (d.type == ItemType.SHOW || d.type == ItemType.SEASON) load(silent = true)
        }
    }

    fun toggleFavorite() {
        val d = _state.value.detail ?: return
        launchAction {
            val ud = repo.setFavorite(d.id, !d.userData.favorite)
            _state.update { s -> s.copy(detail = s.detail?.copy(userData = ud)) }
        }
    }

    fun toggleEpisodePlayed(episode: ItemSummary) {
        launchAction {
            val ud = repo.setPlayed(episode.id, !episode.userData.played)
            _state.update { s -> s.copy(episodes = s.episodes.map { if (it.id == episode.id) it.copy(userData = ud) else it }) }
        }
    }

    fun refreshMetadata(done: String) {
        launchAction {
            val d = repo.refreshMetadata(id)
            _state.update { it.copy(detail = d, message = done) }
        }
    }

    fun identify(tmdbId: Long, done: String) {
        launchAction {
            val d = repo.identify(id, tmdbId)
            _state.update { it.copy(detail = d, message = done) }
            load(silent = true)
        }
    }

    fun detectSegments(done: String) {
        launchAction {
            repo.detectSegments(id)
            _state.update { it.copy(message = done) }
        }
    }

    fun download(item: BaseItem, quality: Quality, done: (Int) -> String) {
        launchAction {
            val count = graph.downloadManager.download(item, quality.id)
            _state.update { it.copy(message = done(count)) }
        }
    }

    fun deleteDownload(itemId: String) {
        viewModelScope.launch { graph.downloadManager.delete(itemId) }
    }

    fun consumeMessage() = _state.update { it.copy(message = null) }

    fun showMessage(message: String) = _state.update { it.copy(message = message) }

    private fun launchAction(block: suspend () -> Unit) {
        viewModelScope.launch {
            _state.update { it.copy(busy = true) }
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                _state.update { it.copy(message = e.userMessage()) }
            } finally {
                _state.update { it.copy(busy = false) }
            }
        }
    }
}

/** Server text for a created request + how many episodes it covered. */
data class ArrRequestText(val serverText: String, val count: Int)
