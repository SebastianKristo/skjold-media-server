package no.skjold.core.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import no.skjold.core.Skjold
import no.skjold.core.api.isNetworkError
import no.skjold.core.api.userMessage
import no.skjold.core.model.CalendarItem
import no.skjold.core.model.CalendarScope
import no.skjold.core.model.Profile
import no.skjold.core.model.ProfilePinException
import no.skjold.core.util.CalendarDates
import java.time.LocalDate

// ViewModels shared by the phone and TV apps for the calendar and «Hvem ser på?».

/** One day of the calendar week with its (time-sorted) releases. */
data class CalendarDaySection(val date: LocalDate, val items: List<CalendarItem>)

data class CalendarUiState(
    val weekStart: LocalDate = CalendarDates.weekStart(CalendarDates.today()),
    val scope: String = CalendarScope.MINE,
    val loading: Boolean = true,
    val error: String? = null,
    val offline: Boolean = false,
    /** All seven days of the week, empty days included (the UI decides whether to show them). */
    val days: List<CalendarDaySection> = emptyList(),
) {
    val weekDays: List<LocalDate> get() = (0L..6L).map { weekStart.plusDays(it) }
    val isEmpty: Boolean get() = days.all { it.items.isEmpty() }
}

class CalendarViewModel(weeks: Int = 1) : ViewModel() {
    private val length = weeks.coerceAtLeast(1) * 7L
    private val _state = MutableStateFlow(CalendarUiState())
    val state: StateFlow<CalendarUiState> = _state.asStateFlow()
    private var job: Job? = null

    init {
        load()
    }

    fun setScope(scope: String) {
        if (scope == _state.value.scope) return
        _state.update { it.copy(scope = scope) }
        load()
    }

    fun shiftWeek(weeks: Long) {
        _state.update { it.copy(weekStart = it.weekStart.plusWeeks(weeks)) }
        load()
    }

    fun goToToday() {
        _state.update { it.copy(weekStart = CalendarDates.weekStart(CalendarDates.today())) }
        load()
    }

    fun load(silent: Boolean = false) {
        job?.cancel()
        val s = _state.value
        job = viewModelScope.launch {
            if (!silent) _state.update { it.copy(loading = true, error = null) }
            try {
                val from = s.weekStart
                val to = from.plusDays(length - 1)
                val response = Skjold.graph.repo.calendar(CalendarDates.iso(from), CalendarDates.iso(to), s.scope)
                // Re-bucket by local air date: `airDateUtc` 23:30Z can be tomorrow in Norway.
                val byDay = mutableMapOf<LocalDate, MutableList<CalendarItem>>()
                response.days.forEach { day ->
                    val fallback = CalendarDates.parse(day.date)
                    day.items.forEach { item ->
                        val date = item.airMillis?.takeIf { item.hasAirTime }?.let { CalendarDates.localDate(it) } ?: fallback
                        if (date != null) byDay.getOrPut(date) { mutableListOf() }.add(item)
                    }
                }
                val sections = (0 until length).map { offset ->
                    val date = from.plusDays(offset)
                    val items = byDay[date].orEmpty()
                        .distinctBy { it.id.ifBlank { "${it.showTitle}-${it.seasonNumber}-${it.episodeNumber}-${it.title}" } }
                        .sortedWith(compareBy({ if (it.hasAirTime) it.airMillis ?: Long.MAX_VALUE else Long.MAX_VALUE }, { it.showTitle ?: it.title }))
                    CalendarDaySection(date, items)
                }
                _state.update { it.copy(loading = false, error = null, offline = false, days = sections) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (silent && _state.value.days.isNotEmpty()) return@launch
                _state.update { it.copy(loading = false, error = e.userMessage(), offline = e.isNetworkError(), days = emptyList()) }
            }
        }
    }
}

data class ProfilesUiState(
    val loading: Boolean = true,
    val error: String? = null,
    val profiles: List<Profile> = emptyList(),
    /** Profile waiting for its PIN. */
    val pinFor: Profile? = null,
    val pinError: String? = null,
    val switching: String? = null,
    /** Set once a switch succeeded – the screen navigates on. */
    val switchedTo: Profile? = null,
)

class ProfilesViewModel : ViewModel() {
    private val repo get() = Skjold.graph.repo
    private val _state = MutableStateFlow(ProfilesUiState())
    val state: StateFlow<ProfilesUiState> = _state.asStateFlow()

    init {
        load()
    }

    fun load() {
        viewModelScope.launch {
            _state.update { it.copy(loading = it.profiles.isEmpty(), error = null) }
            try {
                val list = repo.profiles()
                _state.update { it.copy(loading = false, profiles = list) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                _state.update { it.copy(loading = false, error = e.userMessage()) }
            }
        }
    }

    /** Tapping a profile: asks for the PIN first when it has one (and isn't already active). */
    fun select(profile: Profile) {
        if (profile.active) {
            _state.update { it.copy(switchedTo = profile) }
            return
        }
        if (profile.hasPin) {
            _state.update { it.copy(pinFor = profile, pinError = null) }
        } else {
            switch(profile, null)
        }
    }

    fun submitPin(pin: String) {
        val profile = _state.value.pinFor ?: return
        switch(profile, pin)
    }

    fun cancelPin() = _state.update { it.copy(pinFor = null, pinError = null) }

    private fun switch(profile: Profile, pin: String?) {
        if (_state.value.switching != null) return
        viewModelScope.launch {
            _state.update { it.copy(switching = profile.id, pinError = null) }
            try {
                repo.switchProfile(profile.id, pin)
                _state.update { s ->
                    s.copy(
                        switching = null,
                        pinFor = null,
                        switchedTo = profile,
                        profiles = s.profiles.map { it.copy(active = it.id == profile.id) },
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: ProfilePinException) {
                _state.update { it.copy(switching = null, pinFor = profile, pinError = e.message) }
            } catch (e: Throwable) {
                _state.update { it.copy(switching = null, pinError = if (it.pinFor != null) e.userMessage() else null, error = if (it.pinFor == null) e.userMessage() else it.error) }
            }
        }
    }

    fun consumeSwitched() = _state.update { it.copy(switchedTo = null) }

    /** Admin: «Legg til profil». Calls [onDone] with an error message or null. */
    fun create(
        name: String,
        avatar: no.skjold.core.model.ProfileAvatar?,
        isKid: Boolean,
        maxRating: String?,
        pin: String?,
        onDone: (String?) -> Unit,
    ) {
        viewModelScope.launch {
            try {
                val created = repo.createProfile(name, avatar, isKid, maxRating, pin)
                _state.update { it.copy(profiles = it.profiles + created) }
                onDone(null)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                onDone(e.userMessage())
            }
        }
    }
}
