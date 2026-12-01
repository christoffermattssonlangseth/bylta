package se.bylta.app

import android.Manifest
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import se.bylta.app.data.ChildRecord
import se.bylta.app.data.Store
import se.bylta.app.data.WeatherRepository
import se.bylta.app.ui.ByltaTheme
import se.bylta.app.ui.ChildEditScreen
import se.bylta.app.ui.ModelScreen
import se.bylta.app.ui.SettingsScreen
import se.bylta.app.ui.TodayScreen

private sealed interface Route {
    data object Today : Route
    data object Settings : Route
    data object Model : Route
    data class Child(val child: ChildRecord?, val from: Route) : Route
}

class MainActivity : ComponentActivity() {
    private val askLocation = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) lifecycleScope.launch { WeatherRepository.refresh() }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (!WeatherRepository.hasLocationPermission()) askLocation.launch(Manifest.permission.ACCESS_COARSE_LOCATION)
        setContent {
            ByltaTheme {
                var route by remember { mutableStateOf<Route>(Route.Today) }
                fun back() {
                    // A child added but never named isn't kept.
                    if (Store.data.value.children.any { it.name.isBlank() }) Store.update { d -> d.copy(children = d.children.filter { it.name.isNotBlank() }) }
                    route = when (val r = route) { is Route.Child -> r.from; else -> Route.Today }
                }
                BackHandler(enabled = route != Route.Today) { back() }
                when (val r = route) {
                    Route.Today -> TodayScreen(onSettings = { route = Route.Settings }, onModel = { route = Route.Model },
                                               onAddChild = { route = Route.Child(null, Route.Today) })
                    Route.Settings -> SettingsScreen(onBack = ::back, onChild = { route = Route.Child(it, Route.Settings) })
                    Route.Model -> ModelScreen(onBack = ::back)
                    is Route.Child -> ChildEditScreen(r.child, onBack = ::back)
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        lifecycleScope.launch { WeatherRepository.refreshIfStale() }
    }
}
