package org.baytrip.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.DirectionsBike
import androidx.compose.material.icons.automirrored.filled.DirectionsWalk
import androidx.compose.material.icons.filled.DirectionsBoat
import androidx.compose.material.icons.filled.DirectionsBus
import androidx.compose.material.icons.filled.DirectionsCar
import androidx.compose.material.icons.filled.DirectionsRailway
import androidx.compose.material.icons.filled.NearMe
import androidx.compose.material.icons.filled.Subway
import androidx.compose.material.icons.filled.Train
import androidx.compose.material.icons.filled.Tram
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.baytrip.core.Itinerary
import org.baytrip.core.Leg
import org.baytrip.core.LegKind
import org.baytrip.core.LegPresentation
import org.baytrip.core.ItineraryPresentation
import org.baytrip.core.MapContent
import org.baytrip.core.MapDock

private val LightColors = lightColorScheme(
    primary = Color(0xFF1B7F4B),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFCDEBD8),
    onPrimaryContainer = Color(0xFF00210F),
    secondary = Color(0xFF00629B),
    tertiary = Color(0xFFB3261E),
)

private val DarkColors = darkColorScheme(
    primary = Color(0xFF7FD9A4),
    onPrimary = Color(0xFF00391D),
    primaryContainer = Color(0xFF00522C),
    onPrimaryContainer = Color(0xFFCDEBD8),
    secondary = Color(0xFF94CCFF),
)

@Composable
fun BayTripTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (isSystemInDarkTheme()) DarkColors else LightColors, content = content)
}

/** `0xRRGGBB` from the core module to a Compose colour. */
fun rgb(value: Int): Color = Color(0xFF000000 or (value.toLong() and 0xFFFFFF))

fun legIcon(kind: LegKind): ImageVector = when (kind) {
    LegKind.WALK -> Icons.AutoMirrored.Filled.DirectionsWalk
    LegKind.BICYCLE -> Icons.AutoMirrored.Filled.DirectionsBike
    LegKind.CAR -> Icons.Filled.DirectionsCar
    LegKind.BUS -> Icons.Filled.DirectionsBus
    LegKind.TRAM -> Icons.Filled.Tram
    LegKind.RAIL -> Icons.Filled.Train
    LegKind.SUBWAY -> Icons.Filled.Subway
    LegKind.FERRY -> Icons.Filled.DirectionsBoat
    LegKind.CABLE_CAR -> Icons.Filled.DirectionsRailway
    LegKind.OTHER -> Icons.Filled.NearMe
}

/**
 * Draws the map. The real one is MapLibre; tests supply one that needs no
 * native library.
 */
fun interface TripMapRenderer {
    @Composable
    fun Render(content: MapContent, docks: List<MapDock>, tileUrlTemplate: String, modifier: Modifier)
}

val LocalTripMapRenderer = staticCompositionLocalOf<TripMapRenderer> {
    TripMapRenderer { _, _, _, modifier -> Box(modifier.background(Color(0xFFE8E6E1))) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ScreenBar(title: String, onBack: (() -> Unit)?, actions: @Composable () -> Unit = {}) {
    TopAppBar(
        title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        navigationIcon = {
            if (onBack != null) {
                IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                }
            }
        },
        actions = { actions() },
    )
}

/** Mode icon and, for transit, the route's short name in the route's colours. */
@Composable
fun LegBadge(leg: Leg, modifier: Modifier = Modifier) {
    val p = LegPresentation(leg)
    if (leg.isTransit) {
        Row(
            modifier
                .background(rgb(p.color), RoundedCornerShape(6.dp))
                .padding(horizontal = 6.dp, vertical = 3.dp)
                .semantics(mergeDescendants = true) { contentDescription = "${p.modeLabel} ${p.badgeText}" },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(legIcon(p.kind), contentDescription = null, tint = rgb(p.textColor), modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(4.dp))
            Text(p.badgeText, color = rgb(p.textColor), style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold, maxLines = 1)
        }
    } else {
        Icon(
            legIcon(p.kind),
            contentDescription = p.modeLabel,
            tint = if (leg.isRentedBike) rgb(p.color) else MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = modifier.size(22.dp),
        )
    }
}

/** "Live · 8 min late" in a warning colour when late, "Live · on time" otherwise. */
@Composable
fun LiveStatus(leg: Leg, modifier: Modifier = Modifier) {
    val p = LegPresentation(leg)
    val status = p.liveDepartureStatus ?: return
    Text(
        "Live · $status",
        modifier = modifier,
        style = MaterialTheme.typography.labelMedium,
        fontWeight = FontWeight.Medium,
        color = if (p.isDelayed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
    )
}

/** The compact strip of an itinerary: one badge per leg, in order. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun LegStrip(itinerary: Itinerary, modifier: Modifier = Modifier) {
    val legs = ItineraryPresentation(itinerary).stripLegs
    FlowRow(
        modifier,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        legs.forEachIndexed { index, leg ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (index > 0) {
                    Text("›", color = MaterialTheme.colorScheme.outline, modifier = Modifier.padding(end = 4.dp))
                }
                LegBadge(leg)
                if (leg.isLive) {
                    Spacer(Modifier.width(4.dp))
                    LiveStatus(leg)
                }
            }
        }
    }
}

/** The banner of an adjusted trip, with the way back. */
@Composable
fun LegSwapBanner(text: String, onUndo: () -> Unit, modifier: Modifier = Modifier) {
    androidx.compose.material3.Surface(
        color = MaterialTheme.colorScheme.primaryContainer,
        contentColor = MaterialTheme.colorScheme.onPrimaryContainer,
        shape = RoundedCornerShape(12.dp),
        modifier = modifier,
    ) {
        Row(Modifier.padding(start = 12.dp, end = 4.dp, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(text, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
            androidx.compose.material3.TextButton(onClick = onUndo) { Text(org.baytrip.core.LegSwap.UNDO_TITLE) }
        }
    }
}
