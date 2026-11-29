package no.skjold.app.nav

import android.net.Uri
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Movie
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.NavigationRailItemDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfo
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteDefaults
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffold
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffoldDefaults
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteType
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import kotlinx.coroutines.launch
import no.skjold.app.R
import no.skjold.app.cast.CastController
import no.skjold.app.cast.CastExpandedSheet
import no.skjold.app.cast.CastMiniController
import no.skjold.app.screens.arr.ArrSearchScreen
import no.skjold.app.screens.arr.RequestsScreen
import no.skjold.app.screens.auth.ConnectScreen
import no.skjold.app.screens.calendar.CalendarScreen
import no.skjold.app.screens.profiles.ProfilesScreen
import no.skjold.app.screens.auth.LoginScreen
import no.skjold.app.screens.auth.SetupScreen
import no.skjold.app.screens.detail.DetailScreen
import no.skjold.app.screens.downloads.DownloadsScreen
import no.skjold.app.screens.home.HomeScreen
import no.skjold.app.screens.library.LibraryScreen
import no.skjold.app.screens.link.LinkDeviceScreen
import no.skjold.app.screens.person.PersonScreen
import no.skjold.app.screens.player.PlayerScreen
import no.skjold.app.screens.search.SearchScreen
import no.skjold.app.screens.settings.SettingsScreen
import no.skjold.app.ui.theme.Skj
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import no.skjold.core.Skjold
import no.skjold.core.SkjoldGraph
import no.skjold.core.model.ItemType

object Routes {
    const val CONNECT = "connect"
    const val LOGIN = "login"
    const val SETUP = "setup"
    const val HOME = "home"
    const val MOVIES = "movies"
    const val SHOWS = "shows"
    const val SEARCH = "search"
    const val DOWNLOADS = "downloads"
    const val SETTINGS = "settings"
    const val DETAIL = "detail/{id}"
    const val PERSON = "person/{id}"
    const val GENRE = "genre/{type}/{name}"
    const val PLAYER = "player/{id}?start={start}&offline={offline}"
    const val LINK = "link?code={code}"
    const val CALENDAR = "calendar"
    const val ARR_SEARCH = "arr-search?q={q}"
    const val REQUESTS = "requests"
    /** «Hvem ser på?» from the profile menu. */
    const val PROFILES = "profiles"
    /** «Hvem ser på?» as the start screen of a household device (no args: safe as start destination). */
    const val PROFILES_START = "profiles-start"

    fun detail(id: String) = "detail/${Uri.encode(id)}"
    fun person(id: String) = "person/${Uri.encode(id)}"
    fun genre(type: String, name: String) = "genre/${Uri.encode(type)}/${Uri.encode(name)}"
    fun link(code: String?) = "link?code=${Uri.encode(code.orEmpty())}"
    fun player(id: String, start: Double? = null, offline: Boolean = false) =
        "player/${Uri.encode(id)}?start=${start ?: ""}&offline=$offline"
    fun arrSearch(query: String?) = "arr-search?q=${Uri.encode(query.orEmpty())}"

    val fullscreen = setOf(CONNECT, LOGIN, SETUP, PLAYER, PROFILES, PROFILES_START)
}

/** Navigation actions passed to screens. */
class Navigator(private val nav: NavHostController) {
    fun back() { nav.popBackStack() }
    fun detail(id: String) = nav.navigate(Routes.detail(id))
    fun person(id: String) = nav.navigate(Routes.person(id))
    fun genre(type: String, name: String) = nav.navigate(Routes.genre(type, name))
    fun play(id: String, start: Double? = null, offline: Boolean = false) {
        // A Chromecast is connected: play on the TV, the phone is the remote (the series continues as a queue).
        val cast = CastController.current
        if (!offline && cast != null && cast.isConnected) {
            cast.cast(id, start)
            return
        }
        nav.navigate(Routes.player(id, start, offline))
    }

    /** Local playback even while casting (e.g. «Fortsett på telefonen»). */
    fun playLocally(id: String, start: Double? = null) = nav.navigate(Routes.player(id, start, false))
    fun settings() = nav.navigate(Routes.SETTINGS) { launchSingleTop = true }
    /** «Koble til en enhet» (approve a device that shows «Logg inn med kode»). */
    fun linkDevice(code: String? = null) = nav.navigate(Routes.link(code)) { launchSingleTop = true }
    fun downloads() = tab(Routes.DOWNLOADS)
    fun calendar() = nav.navigate(Routes.CALENDAR) { launchSingleTop = true }
    /** «Søk og last ned» (Sonarr/Radarr through Skjold). */
    fun arrSearch(query: String? = null) = nav.navigate(Routes.arrSearch(query)) { launchSingleTop = true }
    /** Admin «Forespørsler». */
    fun requests() = nav.navigate(Routes.REQUESTS) { launchSingleTop = true }
    /** «Bytt profil» from the profile menu. */
    fun switchProfile() = nav.navigate(Routes.PROFILES) { launchSingleTop = true }

    fun tab(route: String) = nav.navigate(route) {
        popUpTo(Routes.HOME) { saveState = true }
        launchSingleTop = true
        restoreState = true
    }

    fun toLogin() = nav.navigate(Routes.LOGIN) { popUpTo(nav.graph.id) { inclusive = true } }
    fun toConnect() = nav.navigate(Routes.CONNECT) { popUpTo(nav.graph.id) { inclusive = true } }
    fun toSetup() = nav.navigate(Routes.SETUP)
    fun toLoginFromConnect() = nav.navigate(Routes.LOGIN)
    fun toHome() = nav.navigate(Routes.HOME) { popUpTo(nav.graph.id) { inclusive = true } }

    /** Movies & episodes play, shows/seasons open detail. */
    fun open(item: no.skjold.core.model.BaseItem, playDirectly: Boolean = false) {
        if (playDirectly && (item.type == ItemType.MOVIE || item.type == ItemType.EPISODE)) {
            val ud = item.userData
            play(item.id, ud.position.takeIf { !ud.played && it > 0 })
        } else {
            detail(item.id)
        }
    }
}

private data class Tab(val route: String, val label: Int, val icon: ImageVector)

private val tabs = listOf(
    Tab(Routes.HOME, R.string.tab_home, Icons.Rounded.Home),
    Tab(Routes.MOVIES, R.string.tab_movies, Icons.Rounded.Movie),
    Tab(Routes.SHOWS, R.string.tab_shows, Icons.Rounded.Tv),
    Tab(Routes.SEARCH, R.string.tab_search, Icons.Rounded.Search),
    Tab(Routes.DOWNLOADS, R.string.tab_downloads, Icons.Rounded.Download),
)

@Composable
fun SkjoldApp() {
    val nav = rememberNavController()
    val navigator = remember(nav) { Navigator(nav) }
    val graph = Skjold.graph
    val session = graph.session.current
    val start = remember {
        when {
            !session.hasServer -> Routes.CONNECT
            !session.isLoggedIn -> Routes.LOGIN
            // Household device: «Hvem ser på?» first (docs/PROFILES.md).
            session.profilesEnabled && session.householdDevice == true -> Routes.PROFILES_START
            else -> Routes.HOME
        }
    }

    // Learn whether this is a household device (the server only lists profiles on one) for the next start.
    val loggedIn by remember { derivedLoggedIn(graph) }.collectAsStateWithLifecycle(initialValue = session.isLoggedIn)
    LaunchedEffect(loggedIn) {
        val s = graph.session.current
        if (loggedIn && s.profilesEnabled && s.householdDevice == null) runCatching { graph.repo.profiles() }
    }

    // Token rejected → back to login.
    LaunchedEffect(Unit) {
        graph.session.unauthorized.collect {
            launch { graph.session.clearAuth() }
            navigator.toLogin()
        }
    }

    val backStack by nav.currentBackStackEntryAsState()
    val route = backStack?.destination?.route

    // skjold://link?code=… → «Koble til en enhet» once signed in.
    val pendingLink by graph.deepLinks.linkCode.collectAsStateWithLifecycle()
    val sessionState by graph.session.state.collectAsStateWithLifecycle()
    LaunchedEffect(pendingLink, sessionState.isLoggedIn, route) {
        if (pendingLink != null && sessionState.isLoggedIn && route != null && route !in Routes.fullscreen) {
            val code = graph.deepLinks.consumeLinkCode()
            navigator.linkDevice(code?.takeIf { it.isNotBlank() })
        }
    }
    var selectedTab by rememberSaveable { mutableStateOf(Routes.HOME) }
    LaunchedEffect(route) {
        if (route != null && tabs.any { it.route == route }) selectedTab = route
    }

    val c = Skj.colors
    val adaptive = NavigationSuiteScaffoldDefaults.calculateFromAdaptiveInfo(currentWindowAdaptiveInfo())
    val layoutType = if (route == null || route in Routes.fullscreen) NavigationSuiteType.None else adaptive

    NavigationSuiteScaffold(
        layoutType = layoutType,
        containerColor = c.background,
        contentColor = c.label,
        navigationSuiteColors = NavigationSuiteDefaults.colors(
            navigationBarContainerColor = c.glassStrong,
            navigationBarContentColor = c.label,
            navigationRailContainerColor = c.background,
            navigationRailContentColor = c.label,
        ),
        navigationSuiteItems = {
            tabs.forEach { tab ->
                item(
                    selected = selectedTab == tab.route,
                    onClick = { navigator.tab(tab.route) },
                    icon = { Icon(tab.icon, contentDescription = null) },
                    label = { Text(stringResource(tab.label)) },
                    colors = NavigationSuiteDefaults.itemColors(
                        navigationBarItemColors = NavigationBarItemDefaults.colors(
                            selectedIconColor = c.accent,
                            selectedTextColor = c.accent,
                            indicatorColor = Color.Transparent,
                            unselectedIconColor = c.secondaryLabel,
                            unselectedTextColor = c.secondaryLabel,
                        ),
                        navigationRailItemColors = NavigationRailItemDefaults.colors(
                            selectedIconColor = c.accent,
                            selectedTextColor = c.accent,
                            indicatorColor = c.accent.copy(alpha = 0.16f),
                            unselectedIconColor = c.secondaryLabel,
                            unselectedTextColor = c.secondaryLabel,
                        ),
                    ),
                )
            }
        },
    ) {
        Box(Modifier.fillMaxSize()) {
            NavHost(navController = nav, startDestination = start, modifier = Modifier.fillMaxSize()) {
                composable(Routes.CONNECT) { ConnectScreen(navigator) }
                composable(Routes.LOGIN) { LoginScreen(navigator) }
                composable(Routes.SETUP) { SetupScreen(navigator) }
                composable(Routes.HOME) { HomeScreen(navigator) }
                composable(Routes.MOVIES) { LibraryScreen(type = ItemType.MOVIE, initialGenre = null, navigator = navigator) }
                composable(Routes.SHOWS) { LibraryScreen(type = ItemType.SHOW, initialGenre = null, navigator = navigator) }
                composable(Routes.SEARCH) { SearchScreen(navigator) }
                composable(Routes.DOWNLOADS) { DownloadsScreen(navigator) }
                composable(Routes.CALENDAR) { CalendarScreen(navigator) }
                composable(Routes.REQUESTS) { RequestsScreen(navigator) }
                composable(
                    Routes.ARR_SEARCH,
                    arguments = listOf(
                        navArgument("q") {
                            type = NavType.StringType
                            nullable = true
                            defaultValue = null
                        },
                    ),
                ) { entry ->
                    ArrSearchScreen(entry.arguments?.getString("q")?.takeIf { it.isNotBlank() }, navigator)
                }
                composable(Routes.PROFILES) { ProfilesScreen(atStart = false, navigator = navigator) }
                composable(Routes.PROFILES_START) { ProfilesScreen(atStart = true, navigator = navigator) }
                composable(Routes.SETTINGS) { SettingsScreen(navigator) }
                composable(
                    Routes.LINK,
                    arguments = listOf(
                        navArgument("code") {
                            type = NavType.StringType
                            nullable = true
                            defaultValue = null
                        },
                    ),
                ) { entry ->
                    LinkDeviceScreen(entry.arguments?.getString("code")?.takeIf { it.isNotBlank() }, navigator)
                }
                composable(
                    Routes.GENRE,
                    arguments = listOf(
                        navArgument("type") { type = NavType.StringType },
                        navArgument("name") { type = NavType.StringType },
                    ),
                ) { entry ->
                    val type = entry.arguments?.getString("type") ?: ItemType.MOVIE
                    val name = entry.arguments?.getString("name")
                    LibraryScreen(type = type, initialGenre = name, navigator = navigator, showBack = true)
                }
                composable(Routes.DETAIL, arguments = listOf(navArgument("id") { type = NavType.StringType })) { entry ->
                    DetailScreen(entry.arguments?.getString("id").orEmpty(), navigator)
                }
                composable(Routes.PERSON, arguments = listOf(navArgument("id") { type = NavType.StringType })) { entry ->
                    PersonScreen(entry.arguments?.getString("id").orEmpty(), navigator)
                }
                composable(
                    Routes.PLAYER,
                    arguments = listOf(
                        navArgument("id") { type = NavType.StringType },
                        navArgument("start") {
                            type = NavType.StringType
                            nullable = true
                            defaultValue = null
                        },
                        navArgument("offline") {
                            type = NavType.BoolType
                            defaultValue = false
                        },
                    ),
                ) { entry ->
                    PlayerScreen(
                        itemId = entry.arguments?.getString("id").orEmpty(),
                        startPosition = entry.arguments?.getString("start")?.toDoubleOrNull(),
                        offline = entry.arguments?.getBoolean("offline") ?: false,
                        navigator = navigator,
                    )
                }
            }
            // Chromecast mini-controller above the navigation bar (or «Fortsett på telefonen» after casting).
            if (route != null && route !in Routes.fullscreen) {
                CastMiniController(
                    onResumeOnPhone = { offer -> navigator.playLocally(offer.itemId, offer.positionSec) },
                    modifier = Modifier.align(Alignment.BottomCenter),
                )
            }
            CastExpandedSheet()
        }
    }
}

private fun derivedLoggedIn(graph: SkjoldGraph): Flow<Boolean> =
    graph.session.state.map { it.isLoggedIn }.distinctUntilChanged()
