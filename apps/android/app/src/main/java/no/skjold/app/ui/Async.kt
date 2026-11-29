package no.skjold.app.ui

import androidx.compose.runtime.Composable
import androidx.lifecycle.viewmodel.compose.viewModel
import no.skjold.core.ui.AsyncViewModel

/** Screen-scoped (navigation back stack entry) loader, survives navigation. */
@Composable
inline fun <reified T> rememberAsync(key: String, noinline loader: suspend () -> T): AsyncViewModel<T> =
    viewModel(key = key) { AsyncViewModel(loader) }
