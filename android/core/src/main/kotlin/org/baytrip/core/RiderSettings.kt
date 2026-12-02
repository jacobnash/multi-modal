package org.baytrip.core

import kotlinx.serialization.Serializable

/** Transit vehicle types the rider can switch on and off, in the order the router is asked for them. */
enum class TransitMode(val label: String) {
    BUS("Bus"),
    TRAM("Light rail & streetcar"),
    RAIL("Train"),
    SUBWAY("BART"),
    FERRY("Ferry"),
    CABLE_CAR("Cable car");

    companion object {
        fun of(mode: String?): TransitMode? = entries.firstOrNull { it.name == mode }
    }
}

enum class BikeType(val label: String, /** m/s */ val defaultSpeed: Double) {
    REGULAR("Regular bike", RiderSettings.REGULAR_BIKE_SPEED),
    EBIKE("E-bike", RiderSettings.EBIKE_SPEED),
}

enum class DistanceUnits(val label: String) {
    IMPERIAL("Miles"),
    METRIC("Kilometres"),
}

/** The rider's choices, as offered by the web UI (docs/API.md, "Rider settings the web UI offers"). */
@Serializable
data class RiderSettings(
    val transitModes: Set<TransitMode> = TransitMode.entries.toSet(),
    /** Agency ids of the operators the rider switched off. */
    val bannedOperatorIds: Set<String> = emptySet(),
    val ownBike: Boolean = false,
    val bikeType: BikeType = BikeType.REGULAR,
    /** m/s */
    val bikeSpeed: Double = REGULAR_BIKE_SPEED,
    val bayWheels: Boolean = false,
    /** m/s, `null` for the router's default. */
    val walkSpeed: Double? = null,
    val avoidWalking: Boolean = false,
    val wheelchair: Boolean = false,
    val units: DistanceUnits = DistanceUnits.IMPERIAL,
) {
    /** Bay Wheels is only used when the rider does not bring an own bike. */
    val usesBayWheels: Boolean get() = bayWheels && !ownBike

    /** Choosing a bike type also selects its usual speed, as in the web UI. */
    fun withBikeType(type: BikeType): RiderSettings = copy(bikeType = type, bikeSpeed = type.defaultSpeed)

    fun withTransitMode(mode: TransitMode, enabled: Boolean): RiderSettings =
        copy(transitModes = if (enabled) transitModes + mode else transitModes - mode)

    /** [enabled] = the operator may be used. */
    fun withOperator(id: String, enabled: Boolean): RiderSettings =
        copy(bannedOperatorIds = if (enabled) bannedOperatorIds - id else bannedOperatorIds + id)

    companion object {
        /** m/s (20 km/h), `bikeSpeed` for a regular bike in docs/API.md. */
        const val REGULAR_BIKE_SPEED = 5.55

        /** m/s (25 km/h), `bikeSpeed` for an e-bike in docs/API.md. */
        const val EBIKE_SPEED = 6.94

        /** m/s. The five steps of the web UI. */
        val BIKE_SPEED_OPTIONS: List<Double> = listOf(2.77, 4.15, 5.55, 6.94, 8.33)

        /** m/s. Slower and faster than the router's default, which is used when nothing is chosen. */
        val WALK_SPEED_OPTIONS: List<Double> = listOf(0.69, 0.97, 1.67, 2.22)

        /** Sent as `walkReluctance` when the rider wants to avoid walking. */
        const val AVOID_WALKING_RELUCTANCE = 5.0

        /** Bay Wheels in `BIKESHARE_NETWORKS` of `.env`. */
        const val BAY_WHEELS_NETWORK = "lyft_bay"
        const val BAY_WHEELS_NAME = "Bay Wheels"
    }
}
