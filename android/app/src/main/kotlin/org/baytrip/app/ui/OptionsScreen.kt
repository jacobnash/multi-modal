package org.baytrip.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import org.baytrip.app.TripUiState
import org.baytrip.app.TripViewModel
import org.baytrip.core.BikeType
import org.baytrip.core.DistanceUnits
import org.baytrip.core.Formatting
import org.baytrip.core.RiderSettings
import org.baytrip.core.TransitMode

/** The rider settings the web UI offers (docs/API.md). Every change is stored at once. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun OptionsScreen(state: TripUiState, viewModel: TripViewModel) {
    val settings = state.settings
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 8.dp)) {
        Section("Transit")
        for (mode in TransitMode.entries) {
            SwitchRow(mode.label, mode in settings.transitModes, "mode-${mode.name}") { on ->
                viewModel.updateSettings { it.withTransitMode(mode, on) }
            }
        }

        Section("Operators")
        for (operator in state.operators) {
            SwitchRow(operator.name, operator.id !in settings.bannedOperatorIds, "operator-${operator.id}") { on ->
                viewModel.updateSettings { it.withOperator(operator.id, on) }
            }
        }

        Section("Bike")
        SwitchRow("Bring my own bike", settings.ownBike, "ownBike",
            hint = "Not allowed on Muni light rail, streetcars and cable cars; the planner leaves them out.") { on ->
            viewModel.updateSettings { it.copy(ownBike = on) }
        }
        if (settings.ownBike) {
            ChipRow {
                for (type in BikeType.entries) {
                    FilterChip(
                        selected = settings.bikeType == type,
                        onClick = { viewModel.updateSettings { it.withBikeType(type) } },
                        label = { Text(type.label) },
                        modifier = Modifier.testTag("bikeType-${type.name}"),
                    )
                }
            }
            Label("Biking speed")
            ChipRow {
                for (speed in RiderSettings.BIKE_SPEED_OPTIONS) {
                    FilterChip(
                        selected = settings.bikeSpeed == speed,
                        onClick = { viewModel.updateSettings { it.copy(bikeSpeed = speed) } },
                        label = { Text(Formatting.speed(speed, settings.units)) },
                        modifier = Modifier.testTag("bikeSpeed-$speed"),
                    )
                }
            }
        }
        SwitchRow("Use Bay Wheels bikeshare", settings.bayWheels, "bayWheels",
            hint = if (settings.ownBike && settings.bayWheels) "Not used while you bring your own bike." else null) { on ->
            viewModel.updateSettings { it.copy(bayWheels = on) }
        }

        Section("Walking")
        Label("Walking speed")
        ChipRow {
            FilterChip(
                selected = settings.walkSpeed == null,
                onClick = { viewModel.updateSettings { it.copy(walkSpeed = null) } },
                label = { Text("Default") },
                modifier = Modifier.testTag("walkSpeed-default"),
            )
            for (speed in RiderSettings.WALK_SPEED_OPTIONS) {
                FilterChip(
                    selected = settings.walkSpeed == speed,
                    onClick = { viewModel.updateSettings { it.copy(walkSpeed = speed) } },
                    label = { Text(Formatting.speed(speed, settings.units)) },
                    modifier = Modifier.testTag("walkSpeed-$speed"),
                )
            }
        }
        SwitchRow("Avoid walking", settings.avoidWalking, "avoidWalking") { on ->
            viewModel.updateSettings { it.copy(avoidWalking = on) }
        }
        SwitchRow("Wheelchair accessible trips", settings.wheelchair, "wheelchair") { on ->
            viewModel.updateSettings { it.copy(wheelchair = on) }
        }

        Section("Units")
        ChipRow {
            for (units in DistanceUnits.entries) {
                FilterChip(
                    selected = settings.units == units,
                    onClick = { viewModel.updateSettings { it.copy(units = units) } },
                    label = { Text(units.label) },
                    modifier = Modifier.testTag("units-${units.name}"),
                )
            }
        }
    }
}

@Composable
private fun Section(title: String) {
    HorizontalDivider(Modifier.padding(top = 8.dp))
    Text(
        title,
        style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp),
    )
}

@Composable
private fun Label(text: String) {
    Text(text, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp))
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChipRow(content: @Composable () -> Unit) {
    FlowRow(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) { content() }
}

@Composable
private fun SwitchRow(label: String, checked: Boolean, tag: String, hint: String? = null, onChange: (Boolean) -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .toggleable(value = checked, role = Role.Switch, onValueChange = onChange)
            .padding(horizontal = 16.dp, vertical = 6.dp)
            .testTag(tag),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f).padding(end = 12.dp)) {
            Text(label, style = MaterialTheme.typography.bodyLarge)
            if (hint != null) {
                Text(hint, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        Switch(checked = checked, onCheckedChange = null)
    }
}
