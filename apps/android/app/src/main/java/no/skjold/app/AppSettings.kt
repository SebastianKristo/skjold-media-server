package no.skjold.app

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Device-local UI settings (not synced to the server). */
object AppSettings {
    private const val FILE = "skjold_ui"
    private val _theme = MutableStateFlow("dark")
    val theme: StateFlow<String> = _theme.asStateFlow()

    fun init(context: Context) {
        _theme.value = context.getSharedPreferences(FILE, Context.MODE_PRIVATE).getString("theme", "dark") ?: "dark"
    }

    fun setTheme(context: Context, value: String) {
        _theme.value = value
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit().putString("theme", value).apply()
    }
}
