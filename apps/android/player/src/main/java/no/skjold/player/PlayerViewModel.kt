package no.skjold.player

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope

/** Owns the [PlayerController] (and thus the ExoPlayer) for the lifetime of a player screen. */
class PlayerViewModel(application: Application) : AndroidViewModel(application) {
    val controller = PlayerController(application, viewModelScope)

    private var loadedKey: String? = null

    /** Loads once per (item, start, offline) – safe to call from composition effects. */
    fun loadOnce(itemId: String, startPosition: Double?, offline: Boolean) {
        val key = "$itemId|$startPosition|$offline"
        if (loadedKey == key) return
        loadedKey = key
        controller.load(itemId, startPosition, offline)
    }

    override fun onCleared() {
        controller.release()
    }
}
