package org.baytrip.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import org.baytrip.app.TripUiState
import org.baytrip.app.TripViewModel
import org.baytrip.core.BackendConfig

/** Where the backend is: three base addresses, with the bundled defaults one tap away. */
@Composable
fun BackendScreen(state: TripUiState, viewModel: TripViewModel) {
    var trip by rememberSaveable { mutableStateOf(state.backend.tripPlanningBaseUrl) }
    var geocoder by rememberSaveable { mutableStateOf(state.backend.geocoderBaseUrl) }
    var tiles by rememberSaveable { mutableStateOf(state.backend.mapTilesBaseUrl) }
    var saved by rememberSaveable { mutableStateOf(false) }
    val problems = listOf(trip, geocoder, tiles).map { BackendConfig.problemWith(it) }

    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text("Backend", style = MaterialTheme.typography.titleMedium)
        Text(
            "The app uses the trip planner at ${state.defaultBackend.tripPlanningBaseUrl} unless you enter other " +
                "addresses here. Defaults, then Save, goes back to it. To use your own stack: on the Android " +
                "emulator, Local stack fills in the computer the emulator runs on (10.0.2.2); on a phone, use the " +
                "computer's address on your Wi-Fi, for example http://192.168.1.20:8085. Plain http:// only works " +
                "for addresses on your local network.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        UrlField("Trip planning (local port 8085)", trip, problems[0], "backend-trip") { trip = it; saved = false }
        UrlField("Place search (local port 4000)", geocoder, problems[1], "backend-geocoder") { geocoder = it; saved = false }
        UrlField("Map tiles (local port 7070)", tiles, problems[2], "backend-tiles") { tiles = it; saved = false }

        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(
                onClick = { saved = viewModel.saveBackend(BackendConfig(trip, geocoder, tiles)) },
                enabled = problems.all { it == null },
                modifier = Modifier.testTag("backend-save"),
            ) { Text("Save") }
            OutlinedButton(
                onClick = {
                    trip = state.defaultBackend.tripPlanningBaseUrl
                    geocoder = state.defaultBackend.geocoderBaseUrl
                    tiles = state.defaultBackend.mapTilesBaseUrl
                    saved = false
                },
                modifier = Modifier.testTag("backend-defaults"),
            ) { Text("Defaults") }
            OutlinedButton(
                onClick = {
                    trip = BackendConfig.LOCAL_EMULATOR.tripPlanningBaseUrl
                    geocoder = BackendConfig.LOCAL_EMULATOR.geocoderBaseUrl
                    tiles = BackendConfig.LOCAL_EMULATOR.mapTilesBaseUrl
                    saved = false
                },
                modifier = Modifier.testTag("backend-local"),
            ) { Text("Local stack") }
        }
        if (saved) Text("Saved.", color = MaterialTheme.colorScheme.primary, modifier = Modifier.testTag("backend-saved"))

        Text(
            "Map data © OpenStreetMap contributors. Transit data: 511 SF Bay. Bikeshare: Bay Wheels.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

@Composable
private fun UrlField(label: String, value: String, problem: String?, tag: String, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        singleLine = true,
        isError = problem != null,
        supportingText = { if (problem != null) Text(problem) },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
        modifier = Modifier.fillMaxWidth().testTag(tag),
    )
}
