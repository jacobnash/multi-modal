package org.baytrip.app.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import org.baytrip.app.LocationProvider
import org.baytrip.app.Screen
import org.baytrip.app.TripViewModel
import org.baytrip.core.MapContent

/** The whole app: one screen at a time, chosen by the view model's back stack. */
@Composable
fun AppRoot(viewModel: TripViewModel, location: LocationProvider, mapRenderer: TripMapRenderer) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }

    LaunchedEffect(state.message) {
        state.message?.let {
            viewModel.messageShown()
            snackbar.showSnackbar(it)
        }
    }
    BackHandler(enabled = state.backStack.size > 1) { viewModel.back() }

    BayTripTheme {
        CompositionLocalProvider(LocalTripMapRenderer provides mapRenderer) {
            Scaffold(
                snackbarHost = { SnackbarHost(snackbar) },
                topBar = {
                    when (state.screen) {
                        Screen.SEARCH -> SearchBar(viewModel)
                        Screen.OPTIONS -> ScreenBar("Options", onBack = { viewModel.back() })
                        Screen.RESULTS -> ScreenBar("Trips", onBack = { viewModel.back() })
                        Screen.DETAIL -> ScreenBar("Trip details", onBack = { viewModel.back() })
                        Screen.MAP -> ScreenBar("Map", onBack = { viewModel.back() })
                        Screen.BACKEND -> ScreenBar("Settings", onBack = { viewModel.back() })
                    }
                },
            ) { padding ->
                Box(Modifier.padding(padding).fillMaxSize()) {
                    when (state.screen) {
                        Screen.SEARCH -> SearchScreen(state, viewModel, location)
                        Screen.OPTIONS -> OptionsScreen(state, viewModel)
                        Screen.RESULTS -> ResultsScreen(state, viewModel)
                        Screen.DETAIL -> DetailScreen(state, viewModel)
                        Screen.MAP -> LocalTripMapRenderer.current.Render(
                            MapContent.EMPTY,
                            state.docks,
                            state.backend.tileUrlTemplate(highDensity = true),
                            Modifier.fillMaxSize(),
                        )
                        Screen.BACKEND -> BackendScreen(state, viewModel)
                    }
                }
            }
        }
    }
}
