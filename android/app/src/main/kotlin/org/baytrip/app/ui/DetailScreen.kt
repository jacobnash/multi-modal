package org.baytrip.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import org.baytrip.app.TripUiState
import org.baytrip.app.TripViewModel
import org.baytrip.core.DistanceUnits
import org.baytrip.core.Fares
import org.baytrip.core.Formatting
import org.baytrip.core.ItineraryPresentation
import org.baytrip.core.Leg
import org.baytrip.core.LegPresentation
import org.baytrip.core.LegSwap
import org.baytrip.core.LegSwapOption
import org.baytrip.core.MapContent
import org.baytrip.core.OperatorFilter
import org.baytrip.core.PlacePresentation

@Composable
fun DetailScreen(state: TripUiState, viewModel: TripViewModel) {
    val itinerary = state.selected ?: return
    val query = state.query ?: return
    val presentation = ItineraryPresentation(itinerary)
    val mapContent = remember(itinerary) { MapContent.of(itinerary) }

    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
        LocalTripMapRenderer.current.Render(
            mapContent,
            state.docks,
            state.backend.tileUrlTemplate(highDensity = true),
            Modifier.fillMaxWidth().height(260.dp).testTag("map"),
        )
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(presentation.timeRange, style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
                Text(presentation.duration, style = MaterialTheme.typography.titleMedium)
            }
            val summary = presentation.summary(state.settings.units)
            if (summary.isNotEmpty()) {
                Text(summary, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            presentation.fare?.let {
                Text("Fare: $it", style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium, modifier = Modifier.testTag("totalFare"))
            }
            state.legSwap?.let { swap ->
                LegSwapBanner(swap.bannerText, viewModel::backToOriginal, Modifier.fillMaxWidth().testTag("legSwapBanner"))
            }
        }

        itinerary.legs.forEachIndexed { index, leg ->
            HorizontalDivider()
            LegRow(
                index = index,
                leg = leg,
                isLast = index == itinerary.legs.lastIndex,
                originName = query.origin.name.takeIf { index == 0 },
                destinationName = query.destination.name.takeIf { index == itinerary.legs.lastIndex },
                operators = state.operators,
                units = state.settings.units,
                options = LegSwap.options(index, itinerary, query.origin, query.destination),
                onSwap = viewModel::applyLegSwap,
            )
        }
        HorizontalDivider()
        Row(Modifier.padding(16.dp)) {
            Text(Formatting.clockTime(itinerary.endTime), Modifier.width(76.dp), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            Text("Arrive at ${query.destination.name}", style = MaterialTheme.typography.bodyLarge)
        }
        if (presentation.fare != null) {
            Text(
                Fares.DISCLAIMER,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 24.dp).testTag("fareDisclaimer"),
            )
        }
    }
}

@Composable
private fun LegRow(
    index: Int,
    leg: Leg,
    isLast: Boolean,
    originName: String?,
    destinationName: String?,
    operators: List<OperatorFilter>,
    units: DistanceUnits,
    options: List<LegSwapOption>,
    onSwap: (LegSwap) -> Unit,
) {
    val p = LegPresentation(leg)
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 12.dp, bottom = 4.dp).testTag("leg-$index")) {
        Column(Modifier.width(76.dp)) {
            Text(Formatting.clockTime(leg.startTime), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            LiveStatus(leg)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                LegBadge(leg)
                Text(
                    p.title(if (isLast) destinationName else null),
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier.padding(start = 8.dp),
                )
            }
            Text(p.subtitle(operators, units), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            val from = originName ?: PlacePresentation.name(leg.from)
            Text(
                listOfNotNull("From $from", PlacePresentation.detail(leg.from)).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
            )
            if (leg.isTransit) {
                Text(
                    listOfNotNull(
                        "Get off at ${PlacePresentation.name(leg.to)} at ${Formatting.clockTime(leg.endTime)}",
                        PlacePresentation.detail(leg.to),
                    ).joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                )
            } else {
                PlacePresentation.detail(leg.to)?.let {
                    Text("${PlacePresentation.name(leg.to)} · $it", style = MaterialTheme.typography.bodySmall)
                }
            }
            Fares.legText(leg)?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium, modifier = Modifier.testTag("leg-$index-fare"))
            }
            if (options.isNotEmpty()) ChangeMenu(index, options, onSwap)
        }
    }
}

/** "Change this part": what the web UI offers for the leg. */
@Composable
private fun ChangeMenu(index: Int, options: List<LegSwapOption>, onSwap: (LegSwap) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        TextButton(onClick = { open = true }, modifier = Modifier.testTag("leg-$index-change")) {
            Text(LegSwap.MENU_TITLE)
            Icon(Icons.Filled.ArrowDropDown, contentDescription = null)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for (option in options) {
                DropdownMenuItem(
                    text = { Text(option.title) },
                    onClick = {
                        open = false
                        onSwap(option.swap)
                    },
                    modifier = Modifier.testTag("leg-$index-${option.kind.name}"),
                )
            }
        }
    }
}
