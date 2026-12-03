package org.baytrip.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ElevatedCard
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import org.baytrip.app.ResultsState
import org.baytrip.app.TripUiState
import org.baytrip.app.TripViewModel
import org.baytrip.core.DistanceUnits
import org.baytrip.core.Fares
import org.baytrip.core.Itinerary
import org.baytrip.core.ItineraryPresentation
import org.baytrip.core.emptyResultMessage

@Composable
fun ResultsScreen(state: TripUiState, viewModel: TripViewModel) {
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        state.query?.let { query ->
            Text(
                "${query.origin.name} → ${query.destination.name}",
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.testTag("tripTitle"),
            )
        }
        state.legSwap?.let { swap ->
            LegSwapBanner(swap.bannerText, viewModel::backToOriginal, Modifier.fillMaxWidth().testTag("legSwapBanner"))
        }

        when (val results = state.results) {
            ResultsState.Idle -> Unit
            ResultsState.Loading -> Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.testTag("loading"))
            }
            is ResultsState.Failed -> {
                Text(results.message, color = MaterialTheme.colorScheme.error, modifier = Modifier.testTag("error"))
                Button(onClick = viewModel::retry) { Text("Try again") }
            }
            is ResultsState.Loaded -> {
                if (results.plan.itineraries.isEmpty()) {
                    Text(results.plan.emptyResultMessage, modifier = Modifier.testTag("empty"))
                }
                results.plan.itineraries.forEachIndexed { index, itinerary ->
                    ItineraryCard(itinerary, state.settings.units, Modifier.testTag("itinerary-$index")) {
                        viewModel.openItinerary(index)
                    }
                }
                if (results.plan.itineraries.any { ItineraryPresentation(it).fare != null }) {
                    Text(
                        Fares.DISCLAIMER,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
    }
}

@Composable
private fun ItineraryCard(itinerary: Itinerary, units: DistanceUnits, modifier: Modifier, onClick: () -> Unit) {
    val p = ItineraryPresentation(itinerary)
    ElevatedCard(onClick = onClick, modifier = modifier.fillMaxWidth()) {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(p.timeRange, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                Text(p.duration, style = MaterialTheme.typography.titleMedium)
            }
            LegStrip(itinerary)
            p.firstDeparture?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    p.summary(units),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.weight(1f),
                )
                p.fare?.let { Text(it, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium) }
            }
        }
    }
}
