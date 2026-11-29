package no.skjold.core.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import no.skjold.core.api.isNetworkError
import no.skjold.core.api.userMessage

sealed interface Async<out T> {
    data object Loading : Async<Nothing>
    data class Success<T>(val value: T) : Async<T>
    data class Failure(val message: String, val offline: Boolean) : Async<Nothing>
}

/** Generic "load something and keep it across navigation" ViewModel used by simple screens. */
class AsyncViewModel<T>(private val loader: suspend () -> T) : ViewModel() {
    private val _state = MutableStateFlow<Async<T>>(Async.Loading)
    val state: StateFlow<Async<T>> = _state.asStateFlow()
    private var job: Job? = null
    private var loadedAt = 0L

    init {
        reload()
    }

    /** @param silent keep showing the old value while reloading. */
    fun reload(silent: Boolean = false) {
        job?.cancel()
        job = viewModelScope.launch {
            if (!silent || _state.value !is Async.Success) _state.value = Async.Loading
            _state.value = try {
                Async.Success(loader()).also { loadedAt = System.currentTimeMillis() }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (silent && _state.value is Async.Success) return@launch
                Async.Failure(e.userMessage(), e.isNetworkError())
            }
        }
    }

    fun refreshIfOlderThan(ms: Long) {
        if (loadedAt != 0L && System.currentTimeMillis() - loadedAt > ms) reload(silent = true)
    }

    fun update(transform: (T) -> T) {
        val s = _state.value
        if (s is Async.Success) _state.value = Async.Success(transform(s.value))
    }
}
