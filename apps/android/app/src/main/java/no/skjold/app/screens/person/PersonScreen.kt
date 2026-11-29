package no.skjold.app.screens.person

import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import no.skjold.app.R
import no.skjold.app.nav.Navigator
import no.skjold.app.ui.components.ErrorBox
import no.skjold.app.ui.components.GlassIconButton
import no.skjold.app.ui.components.Img
import no.skjold.app.ui.components.LoadingBox
import no.skjold.app.ui.components.PosterCard
import no.skjold.app.ui.components.SkjoldImage
import no.skjold.app.ui.rememberAsync
import no.skjold.app.ui.theme.Skj
import no.skjold.core.Skjold
import no.skjold.core.model.PersonDetail
import no.skjold.core.ui.Async

@Composable
fun PersonScreen(id: String, navigator: Navigator) {
    val vm = rememberAsync("person-$id") { Skjold.graph.repo.person(id) }
    val state by vm.state.collectAsStateWithLifecycle()
    Box(Modifier.fillMaxSize()) {
        when (val s = state) {
            is Async.Loading -> LoadingBox()
            is Async.Failure -> ErrorBox(s.message, offline = s.offline, onRetry = { vm.reload() })
            is Async.Success -> PersonContent(s.value, navigator)
        }
        GlassIconButton(
            Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back), onClick = { navigator.back() },
            modifier = Modifier.statusBarsPadding().padding(start = Skj.gutter, top = 8.dp),
        )
    }
}

@Composable
private fun PersonContent(person: PersonDetail, navigator: Navigator) {
    val c = Skj.colors
    var bioExpanded by remember { mutableStateOf(false) }
    LazyVerticalGrid(
        columns = GridCells.Adaptive(108.dp),
        contentPadding = PaddingValues(start = Skj.gutter, end = Skj.gutter, bottom = 32.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .padding(top = 56.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SkjoldImage(
                    Img.person(person.profileUrl, 400), person.name,
                    Modifier
                        .size(140.dp)
                        .clip(CircleShape)
                        .border(0.5.dp, c.separator, CircleShape),
                )
                Text(person.name, style = MaterialTheme.typography.headlineMedium, color = c.label, textAlign = TextAlign.Center)
                val facts = listOfNotNull(
                    person.knownFor,
                    person.birthday?.take(10)?.let { b ->
                        stringResource(R.string.born, b) + (person.placeOfBirth?.let { ", $it" } ?: "")
                    },
                    person.deathday?.take(10)?.let { stringResource(R.string.died, it) },
                )
                facts.forEach { Text(it, style = MaterialTheme.typography.bodySmall, color = c.secondaryLabel, textAlign = TextAlign.Center) }
                person.biography?.takeIf { it.isNotBlank() }?.let { bio ->
                    Text(
                        bio,
                        style = MaterialTheme.typography.bodyMedium,
                        color = c.secondaryLabel,
                        maxLines = if (bioExpanded) Int.MAX_VALUE else 5,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.clickable { bioExpanded = !bioExpanded },
                    )
                }
                Spacer(Modifier.height(8.dp))
                if (person.items.isNotEmpty()) {
                    Text(
                        stringResource(R.string.in_your_library),
                        style = MaterialTheme.typography.titleLarge,
                        color = c.label,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }
        items(person.items) { item ->
            PosterCard(item, onClick = { navigator.detail(item.id) }, caption = item.role ?: item.year?.toString(), modifier = Modifier.fillMaxWidth())
        }
    }
}
