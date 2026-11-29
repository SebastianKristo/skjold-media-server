package no.skjold.tv

import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import kotlinx.coroutines.launch
import no.skjold.core.Skjold
import no.skjold.core.model.BaseItem
import no.skjold.core.model.ItemType
import no.skjold.tv.screens.TvConnectScreen
import no.skjold.tv.screens.TvDetailScreen
import no.skjold.tv.screens.TvLoginScreen
import no.skjold.tv.screens.TvMainScreen
import no.skjold.tv.screens.TvPersonScreen
import no.skjold.tv.screens.TvPlayerScreen
import no.skjold.tv.screens.TvProfilesScreen
import no.skjold.tv.screens.TvSetupScreen
import no.skjold.tv.ui.TvColors

object TvRoutes {
    const val CONNECT = "connect"
    const val LOGIN = "login"
    const val SETUP = "setup"
    const val MAIN = "main"
    const val DETAIL = "detail/{id}"
    const val PERSON = "person/{id}"
    const val PLAYER = "player/{id}?start={start}"
    /** «Hvem ser på?» from the avatar / settings. */
    const val PROFILES = "profiles"
    /** «Hvem ser på?» after sign-in / at start of a household device (continues on when there is nothing to pick). */
    const val PROFILES_START = "profiles-start"
}

class TvNavigator(private val nav: NavHostController) {
    fun back() { nav.popBackStack() }
    fun detail(id: String) = nav.navigate("detail/${Uri.encode(id)}")
    fun person(id: String) = nav.navigate("person/${Uri.encode(id)}")
    fun play(id: String, start: Double? = null) = nav.navigate("player/${Uri.encode(id)}?start=${start ?: ""}")
    fun toMain() = nav.navigate(TvRoutes.MAIN) { popUpTo(nav.graph.id) { inclusive = true } }
    fun toLogin() = nav.navigate(TvRoutes.LOGIN) { popUpTo(nav.graph.id) { inclusive = true } }
    fun toConnect() = nav.navigate(TvRoutes.CONNECT) { popUpTo(nav.graph.id) { inclusive = true } }
    fun toSetup() = nav.navigate(TvRoutes.SETUP)
    fun switchProfile() = nav.navigate(TvRoutes.PROFILES) { launchSingleTop = true }

    /** After sign-in: «Hvem ser på?» on a household device (docs/PROFILES.md – on by default for Android TV). */
    fun afterSignIn() {
        val s = Skjold.graph.session.current
        if (s.profilesEnabled && s.householdDevice != false) {
            nav.navigate(TvRoutes.PROFILES_START) { popUpTo(nav.graph.id) { inclusive = true } }
        } else {
            toMain()
        }
    }
    fun toLoginFromConnect() = nav.navigate(TvRoutes.LOGIN)

    /** Movies/episodes with [playDirectly] start playback (resuming), everything else opens detail. */
    fun open(item: BaseItem, playDirectly: Boolean = false) {
        if (playDirectly && (item.type == ItemType.MOVIE || item.type == ItemType.EPISODE)) {
            val ud = item.userData
            play(item.id, ud.position.takeIf { !ud.played && it > 0 })
        } else {
            detail(item.id)
        }
    }
}

@Composable
fun TvApp() {
    val nav = rememberNavController()
    val navigator = remember(nav) { TvNavigator(nav) }
    val graph = Skjold.graph
    val start = remember {
        val s = graph.session.current
        when {
            !s.hasServer -> TvRoutes.CONNECT
            !s.isLoggedIn -> TvRoutes.LOGIN
            s.profilesEnabled && s.householdDevice != false -> TvRoutes.PROFILES_START
            else -> TvRoutes.MAIN
        }
    }
    LaunchedEffect(Unit) {
        graph.session.unauthorized.collect {
            launch { graph.session.clearAuth() }
            navigator.toLogin()
        }
    }
    Box(Modifier.fillMaxSize().background(TvColors.background)) {
        NavHost(nav, startDestination = start, modifier = Modifier.fillMaxSize()) {
            composable(TvRoutes.CONNECT) { TvConnectScreen(navigator) }
            composable(TvRoutes.LOGIN) { TvLoginScreen(navigator) }
            composable(TvRoutes.SETUP) { TvSetupScreen(navigator) }
            composable(TvRoutes.MAIN) { TvMainScreen(navigator) }
            composable(TvRoutes.PROFILES) { TvProfilesScreen(atStart = false, navigator = navigator) }
            composable(TvRoutes.PROFILES_START) { TvProfilesScreen(atStart = true, navigator = navigator) }
            composable(TvRoutes.DETAIL, arguments = listOf(navArgument("id") { type = NavType.StringType })) {
                TvDetailScreen(it.arguments?.getString("id").orEmpty(), navigator)
            }
            composable(TvRoutes.PERSON, arguments = listOf(navArgument("id") { type = NavType.StringType })) {
                TvPersonScreen(it.arguments?.getString("id").orEmpty(), navigator)
            }
            composable(
                TvRoutes.PLAYER,
                arguments = listOf(
                    navArgument("id") { type = NavType.StringType },
                    navArgument("start") {
                        type = NavType.StringType
                        nullable = true
                        defaultValue = null
                    },
                ),
            ) {
                TvPlayerScreen(
                    it.arguments?.getString("id").orEmpty(),
                    it.arguments?.getString("start")?.toDoubleOrNull(),
                    navigator,
                )
            }
        }
    }
}
