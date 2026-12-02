package org.baytrip.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** A place to plan from or to. */
@Serializable
data class TripPlace(val name: String, val lat: Double, val lon: Double) {
    /**
     * `"Name::lat,lon"`, the form the router expects. The name is echoed back
     * as the name of the first or last place of the trip.
     */
    val placeString: String get() = "${sanitizedName(name)}::${plain(lat)},${plain(lon)}"

    companion object {
        /** `::` separates the name from the coordinates, so it must not be part of a name. */
        fun sanitizedName(name: String): String =
            name.replace("::", " ").trim().ifEmpty { "Place" }

        /** A number without exponent, as short as it round-trips. */
        internal fun plain(value: Double): String {
            val text = value.toString()
            return if ('E' in text) BigDecimal(text).stripTrailingZeros().toPlainString() else text
        }
    }
}

/** When to travel. Moments are epoch milliseconds. */
sealed interface TripTime {
    data object LeaveNow : TripTime
    data class LeaveAt(val epochMillis: Long) : TripTime
    data class ArriveBy(val epochMillis: Long) : TripTime
}

@Serializable
data class TransportModeInput(val mode: String, val qualifier: String? = null)

@Serializable
data class TriangleInput(val safetyFactor: Double, val slopeFactor: Double, val timeFactor: Double) {
    companion object {
        /** The triangle for an e-bike in docs/API.md: safety still matters, hills barely. */
        val EBIKE = TriangleInput(safetyFactor = 0.5, slopeFactor = 0.1, timeFactor = 0.4)
    }
}

@Serializable
data class BannedInput(
    /** Comma separated agency ids. */
    val agencies: String,
)

/** The variables of the plan query. Values that are `null` are left out of the request. */
@Serializable
data class PlanVariables(
    val fromPlace: String,
    val toPlace: String,
    /** `yyyy-MM-dd` in the planner's time zone. */
    val date: String,
    /** `HH:mm:ss` in the planner's time zone. */
    val time: String,
    val arriveBy: Boolean,
    val numItineraries: Int,
    val modes: List<TransportModeInput>,
    val bikeSpeed: Double? = null,
    val optimize: String? = null,
    val triangle: TriangleInput? = null,
    val banned: BannedInput? = null,
    val allowedVehicleRentalNetworks: List<String>? = null,
    val walkSpeed: Double? = null,
    val walkReluctance: Double? = null,
    val wheelchair: Boolean? = null,
    val pageCursor: String? = null,
) {
    /** True if the request needs plan arguments the sample query does not declare. */
    val usesWalkOptions: Boolean get() = walkSpeed != null || walkReluctance != null || wheelchair != null

    /** The JSON object that is sent as `variables`. */
    fun toJson(): JsonObject = BackendJson.encodeToJsonElement(serializer(), this).jsonObject
}

/** Turns the rider's choices into the request described in docs/API.md. */
object PlanRequest {
    /** The planner's time zone (`TIMEZONE` in `.env`). */
    val TIME_ZONE: ZoneId = ZoneId.of("America/Los_Angeles")

    /** docs/API.md: "The UI asks for 3 to 5". */
    const val DEFAULT_NUM_ITINERARIES = 5

    private val DATE = DateTimeFormatter.ofPattern("yyyy-MM-dd", Locale.ROOT)
    private val TIME = DateTimeFormatter.ofPattern("HH:mm:ss", Locale.ROOT)

    /** `transportModes` for the rider's settings, see "Mode combinations" in docs/API.md. */
    fun modes(settings: RiderSettings): List<TransportModeInput> {
        val transit = TransitMode.entries
            .filter { it in settings.transitModes }
            .map { TransportModeInput(it.name) }
        return when {
            settings.ownBike -> listOf(TransportModeInput("BICYCLE")) + transit
            settings.usesBayWheels ->
                listOf(TransportModeInput("BICYCLE", "RENT"), TransportModeInput("WALK")) + transit
            else -> listOf(TransportModeInput("WALK")) + transit
        }
    }

    /**
     * Comma separated ids of the switched-off operators, in the order of
     * [operators]; ids that are not in that list follow in alphabetical order.
     * `null` when nothing is switched off.
     */
    fun bannedAgencies(settings: RiderSettings, operators: List<OperatorFilter>): String? {
        val known = operators.map { it.id }.filter { it in settings.bannedOperatorIds }
        val unknown = (settings.bannedOperatorIds - known.toSet()).sorted()
        return (known + unknown).takeIf { it.isNotEmpty() }?.joinToString(",")
    }

    /** `("2026-12-03", "08:30:00")` for a moment, in the planner's time zone. */
    fun dateAndTime(epochMillis: Long, zone: ZoneId = TIME_ZONE): Pair<String, String> {
        val local = Instant.ofEpochMilli(epochMillis).atZone(zone)
        return DATE.format(local) to TIME.format(local)
    }

    /**
     * The variables of the plan query for a trip.
     *
     * @param operators the operators that can be switched off, to keep the banned ids in a stable order.
     * @param nowEpochMillis the current time, used for "leave now".
     * @param legSwap set to re-plan with one part of the trip changed.
     */
    fun variables(
        origin: TripPlace,
        destination: TripPlace,
        time: TripTime,
        settings: RiderSettings,
        operators: List<OperatorFilter> = emptyList(),
        nowEpochMillis: Long = System.currentTimeMillis(),
        numItineraries: Int = DEFAULT_NUM_ITINERARIES,
        legSwap: LegSwap? = null,
    ): PlanVariables {
        val (moment, arriveBy) = when (time) {
            TripTime.LeaveNow -> nowEpochMillis to false
            is TripTime.LeaveAt -> time.epochMillis to false
            is TripTime.ArriveBy -> time.epochMillis to true
        }
        val (date, clock) = dateAndTime(moment)
        // Speed and routing preference apply to the rider's own bike only.
        val ownBike = settings.ownBike
        val ebike = ownBike && settings.bikeType == BikeType.EBIKE
        return PlanVariables(
            fromPlace = origin.placeString,
            toPlace = destination.placeString,
            date = date,
            time = clock,
            arriveBy = arriveBy,
            numItineraries = numItineraries,
            modes = modes(settings),
            bikeSpeed = if (ownBike) settings.bikeSpeed else null,
            optimize = when {
                !ownBike -> null
                ebike -> "TRIANGLE"
                else -> "GREENWAYS"
            },
            triangle = if (ebike) TriangleInput.EBIKE else null,
            banned = bannedAgencies(settings, operators)?.let { BannedInput(it) },
            allowedVehicleRentalNetworks =
                if (settings.usesBayWheels) listOf(RiderSettings.BAY_WHEELS_NETWORK) else null,
            walkSpeed = settings.walkSpeed,
            walkReluctance = if (settings.avoidWalking) RiderSettings.AVOID_WALKING_RELUCTANCE else null,
            wheelchair = if (settings.wheelchair) true else null,
            pageCursor = legSwap?.pageCursor,
        )
    }
}
