package org.baytrip.app.ui

import android.Manifest
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.DirectionsBus
import androidx.compose.material.icons.filled.Map
import androidx.compose.material.icons.filled.MyLocation
import androidx.compose.material.icons.filled.Place
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SwapVert
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import org.baytrip.app.LocationProvider
import org.baytrip.app.PlaceField
import org.baytrip.app.PlaceInput
import org.baytrip.app.PlannerClock
import org.baytrip.app.R
import org.baytrip.app.Screen
import org.baytrip.app.TimeMode
import org.baytrip.app.TripUiState
import org.baytrip.app.TripViewModel
import org.baytrip.core.BikeType
import org.baytrip.core.Formatting
import org.baytrip.core.PlaceSuggestion
import org.baytrip.core.RiderSettings
import org.baytrip.core.TransitMode

@Composable
fun SearchBar(viewModel: TripViewModel) {
    ScreenBar(stringResource(R.string.app_name), onBack = null) {
        IconButton(onClick = { viewModel.open(Screen.MAP) }) { Icon(Icons.Filled.Map, contentDescription = "Map") }
        IconButton(onClick = { viewModel.open(Screen.BACKEND) }) { Icon(Icons.Filled.Settings, contentDescription = "Settings") }
    }
}

@Composable
fun SearchScreen(state: TripUiState, viewModel: TripViewModel, location: LocationProvider) {
    val permissionRequest = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { granted ->
        if (granted.values.any { it }) viewModel.useCurrentLocation() else viewModel.locationPermissionDenied()
    }
    val useLocation = {
        if (location.hasPermission()) {
            viewModel.useCurrentLocation()
        } else {
            permissionRequest.launch(
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
            )
        }
    }

    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                PlaceTextField(
                    label = "From",
                    tag = "originField",
                    input = state.origin,
                    onChange = { viewModel.onPlaceTextChanged(PlaceField.ORIGIN, it) },
                    trailing = {
                        if (state.locating) {
                            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                        } else {
                            IconButton(onClick = useLocation, modifier = Modifier.testTag("currentLocation")) {
                                Icon(Icons.Filled.MyLocation, contentDescription = "Use current location")
                            }
                        }
                    },
                )
                PlaceTextField(
                    label = "To",
                    tag = "destinationField",
                    input = state.destination,
                    onChange = { viewModel.onPlaceTextChanged(PlaceField.DESTINATION, it) },
                    trailing = {
                        if (state.destination.text.isNotEmpty()) {
                            IconButton(onClick = { viewModel.onPlaceTextChanged(PlaceField.DESTINATION, "") }) {
                                Icon(Icons.Filled.Clear, contentDescription = "Clear destination")
                            }
                        }
                    },
                )
            }
            IconButton(onClick = viewModel::swapPlaces, modifier = Modifier.testTag("swapPlaces")) {
                Icon(Icons.Filled.SwapVert, contentDescription = "Swap start and destination")
            }
        }

        if (state.activeField != null && state.suggestions.isNotEmpty()) {
            SuggestionList(state.suggestions, viewModel::onSuggestionChosen)
        }

        TimeChooser(state, viewModel)

        OutlinedCard(onClick = { viewModel.open(Screen.OPTIONS) }, modifier = Modifier.fillMaxWidth().testTag("optionsButton")) {
            Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Tune, contentDescription = null)
                Column(Modifier.padding(start = 12.dp).weight(1f)) {
                    Text("Options", style = MaterialTheme.typography.titleSmall)
                    Text(
                        optionsSummary(state),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.testTag("optionsSummary"),
                    )
                }
            }
        }

        Button(
            onClick = viewModel::search,
            enabled = state.canSearch,
            modifier = Modifier.fillMaxWidth().height(52.dp).testTag("searchButton"),
        ) { Text("Find trips") }
    }
}

/** "Walk + transit · without Muni" */
fun optionsSummary(state: TripUiState): String {
    val s: RiderSettings = state.settings
    val parts = ArrayList<String>()
    parts += when {
        s.ownBike && s.bikeType == BikeType.EBIKE -> "Own e-bike"
        s.ownBike -> "Own bike"
        s.usesBayWheels -> "Bay Wheels"
        else -> "Walk"
    }
    parts += when (s.transitModes.size) {
        TransitMode.entries.size -> "all transit"
        0 -> "no transit"
        else -> TransitMode.entries.filter { it in s.transitModes }.joinToString(", ") { it.label }
    }
    val banned = state.operators.filter { it.id in s.bannedOperatorIds }.map { it.name }
    if (banned.isNotEmpty()) parts += "without " + banned.joinToString(", ")
    if (s.wheelchair) parts += "wheelchair accessible"
    return parts.joinToString(" · ")
}

@Composable
private fun PlaceTextField(
    label: String,
    tag: String,
    input: PlaceInput,
    onChange: (String) -> Unit,
    trailing: @Composable () -> Unit,
) {
    OutlinedTextField(
        value = input.text,
        onValueChange = onChange,
        label = { Text(label) },
        singleLine = true,
        leadingIcon = {
            Icon(if (input.isCurrentLocation) Icons.Filled.MyLocation else Icons.Filled.Place, contentDescription = null)
        },
        trailingIcon = trailing,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions.Default,
        modifier = Modifier.fillMaxWidth().testTag(tag),
    )
}

@Composable
private fun SuggestionList(suggestions: List<PlaceSuggestion>, onChosen: (PlaceSuggestion) -> Unit) {
    OutlinedCard(Modifier.fillMaxWidth().testTag("suggestions")) {
        suggestions.forEachIndexed { index, suggestion ->
            if (index > 0) HorizontalDivider()
            Row(
                Modifier
                    .fillMaxWidth()
                    .clickable { onChosen(suggestion) }
                    .padding(horizontal = 12.dp, vertical = 10.dp)
                    .testTag("suggestion-$index"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    if (suggestion.isTransitStop) Icons.Filled.DirectionsBus else Icons.Filled.Place,
                    contentDescription = if (suggestion.isTransitStop) "Stop" else "Place",
                )
                Column(Modifier.padding(start = 12.dp)) {
                    Text(suggestion.name, style = MaterialTheme.typography.bodyLarge)
                    if (suggestion.detail.isNotEmpty()) {
                        Text(
                            suggestion.detail,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TimeChooser(state: TripUiState, viewModel: TripViewModel) {
    var pickingDate by remember { mutableStateOf(false) }
    var pickingTime by remember { mutableStateOf(false) }

    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        TimeMode.entries.forEachIndexed { index, mode ->
            SegmentedButton(
                selected = state.timeMode == mode,
                onClick = { viewModel.setTimeMode(mode) },
                shape = SegmentedButtonDefaults.itemShape(index, TimeMode.entries.size),
                modifier = Modifier.testTag("time-${mode.name}"),
            ) { Text(mode.label, maxLines = 1) }
        }
    }
    if (state.timeMode != TimeMode.NOW) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { pickingDate = true }, modifier = Modifier.weight(1f).testTag("pickDate")) {
                Text(Formatting.shortDate(state.chosenTimeMillis))
            }
            OutlinedButton(onClick = { pickingTime = true }, modifier = Modifier.weight(1f).testTag("pickTime")) {
                Text(Formatting.clockTime(state.chosenTimeMillis))
            }
        }
        Text(
            "Times are Pacific Time.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }

    if (pickingDate) {
        val dateState = rememberDatePickerState(initialSelectedDateMillis = PlannerClock.dayAsUtcMillis(state.chosenTimeMillis))
        DatePickerDialog(
            onDismissRequest = { pickingDate = false },
            confirmButton = {
                TextButton(onClick = {
                    dateState.selectedDateMillis?.let { day ->
                        viewModel.setChosenTime(
                            PlannerClock.combine(day, PlannerClock.hour(state.chosenTimeMillis), PlannerClock.minute(state.chosenTimeMillis)),
                        )
                    }
                    pickingDate = false
                }) { Text("OK") }
            },
            dismissButton = { TextButton(onClick = { pickingDate = false }) { Text("Cancel") } },
        ) { DatePicker(dateState) }
    }
    if (pickingTime) {
        val timeState = rememberTimePickerState(
            initialHour = PlannerClock.hour(state.chosenTimeMillis),
            initialMinute = PlannerClock.minute(state.chosenTimeMillis),
            is24Hour = false,
        )
        AlertDialog(
            onDismissRequest = { pickingTime = false },
            confirmButton = {
                TextButton(onClick = {
                    viewModel.setChosenTime(
                        PlannerClock.combine(PlannerClock.dayAsUtcMillis(state.chosenTimeMillis), timeState.hour, timeState.minute),
                    )
                    pickingTime = false
                }) { Text("OK") }
            },
            dismissButton = { TextButton(onClick = { pickingTime = false }) { Text("Cancel") } },
            text = { TimePicker(timeState) },
        )
    }
    Spacer(Modifier.height(0.dp))
}
