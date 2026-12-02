package org.baytrip.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** JSON settings for everything the backend sends: unknown fields are ignored. */
val BackendJson: Json = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    encodeDefaults = true
    isLenient = false
}

// ---------------------------------------------------------------------------
// GraphQL envelope
// ---------------------------------------------------------------------------

@Serializable
data class GraphQLError(val message: String? = null)

@Serializable
data class GraphQLResponse<T>(val data: T? = null, val errors: List<GraphQLError>? = null)

// ---------------------------------------------------------------------------
// Trip plan (docs/API.md, "Planning a trip")
// ---------------------------------------------------------------------------

@Serializable
data class PlanData(val plan: Plan? = null)

@Serializable
data class Plan(
    val routingErrors: List<RoutingError> = emptyList(),
    val itineraries: List<Itinerary> = emptyList(),
)

@Serializable
data class RoutingError(val code: String? = null, val description: String? = null)

@Serializable
data class Itinerary(
    /** Epoch milliseconds. */
    val startTime: Long,
    /** Epoch milliseconds. */
    val endTime: Long,
    /** Seconds. */
    val duration: Double,
    /** Metres. */
    val walkDistance: Double? = null,
    val elevationGained: Double? = null,
    val elevationLost: Double? = null,
    val legs: List<Leg> = emptyList(),
)

@Serializable
data class Leg(
    /** `WALK`, `BICYCLE`, `CAR`, `BUS`, `TRAM`, `RAIL`, `SUBWAY`, `FERRY`, `CABLE_CAR`, ... */
    val mode: String,
    /** Epoch milliseconds. */
    val startTime: Long,
    /** Epoch milliseconds. */
    val endTime: Long,
    /** Seconds. */
    val duration: Double? = null,
    /** Metres. */
    val distance: Double? = null,
    /** True when live data is applied to this leg. */
    val realTime: Boolean? = null,
    /** Seconds. */
    val departureDelay: Double? = null,
    /** Seconds. */
    val arrivalDelay: Double? = null,
    val transitLeg: Boolean? = null,
    val rentedBike: Boolean? = null,
    val headsign: String? = null,
    /** Filled in by the trip-proxy, see docs/API.md "Fares". */
    val fareProducts: List<FareProductUse>? = null,
    val from: Place,
    val to: Place,
    val route: Route? = null,
    val trip: Trip? = null,
    val intermediateStops: List<Place>? = null,
    val legGeometry: LegGeometry? = null,
    val steps: List<Step>? = null,
) {
    val isTransit: Boolean get() = transitLeg == true
    val isLive: Boolean get() = realTime == true
    val isRentedBike: Boolean get() = rentedBike == true
    val durationSeconds: Double get() = duration ?: ((endTime - startTime) / 1000.0)

    /** The decoded geometry. Empty when the leg has none. */
    val coordinates: List<LatLon> get() = Polyline.decode(legGeometry?.points)
}

@Serializable
data class Place(
    val name: String? = null,
    val lat: Double,
    val lon: Double,
    val stop: Stop? = null,
    val bikeRentalStation: BikeRentalStation? = null,
)

@Serializable
data class Stop(
    val gtfsId: String? = null,
    val code: String? = null,
    val platformCode: String? = null,
)

@Serializable
data class Route(
    val gtfsId: String? = null,
    val shortName: String? = null,
    val longName: String? = null,
    val mode: String? = null,
    /** Hex without `#`, e.g. `005B95`. */
    val color: String? = null,
    val textColor: String? = null,
    val agency: Agency? = null,
)

@Serializable
data class Agency(val gtfsId: String? = null, val name: String? = null)

@Serializable
data class Trip(val gtfsId: String? = null, val tripHeadsign: String? = null)

@Serializable
data class LegGeometry(
    val length: Int? = null,
    /** Google encoded polyline, precision 5. */
    val points: String? = null,
)

@Serializable
data class Step(
    val distance: Double? = null,
    val relativeDirection: String? = null,
    val absoluteDirection: String? = null,
    val streetName: String? = null,
    val lat: Double? = null,
    val lon: Double? = null,
)

// ---------------------------------------------------------------------------
// Fares (docs/API.md, "Fares")
// ---------------------------------------------------------------------------

/** One fare charged at a leg, for one way of paying. */
@Serializable
data class FareProductUse(val id: String? = null, val product: FareProduct? = null)

@Serializable
data class FareProduct(
    val id: String? = null,
    /** "single ride", or why the amount is 0 ("free transfer from Muni within 120 min"). */
    val name: String? = null,
    val price: Money? = null,
    /** `id` is `cash` (cash or paper ticket) or `clipper`. */
    val medium: NamedId? = null,
    val riderCategory: NamedId? = null,
)

@Serializable
data class Money(
    /** In major units (dollars). */
    val amount: Double,
    val currency: Currency? = null,
)

@Serializable
data class Currency(val code: String? = null, val digits: Int? = null)

@Serializable
data class NamedId(val id: String? = null, val name: String? = null)

// ---------------------------------------------------------------------------
// Bikeshare docks
// ---------------------------------------------------------------------------

@Serializable
data class BikeRentalStation(
    val stationId: String? = null,
    val name: String? = null,
    val lat: Double? = null,
    val lon: Double? = null,
    val bikesAvailable: Int? = null,
    val spacesAvailable: Int? = null,
    val capacity: Int? = null,
    val networks: List<String>? = null,
    val state: String? = null,
)

@Serializable
data class BikeRentalStationsData(val bikeRentalStations: List<BikeRentalStation>? = null)

// ---------------------------------------------------------------------------
// Departures of a stop
// ---------------------------------------------------------------------------

@Serializable
data class StopDeparturesData(val stop: StopDepartures? = null)

@Serializable
data class StopDepartures(
    val gtfsId: String? = null,
    val name: String? = null,
    val lat: Double? = null,
    val lon: Double? = null,
    val stoptimesWithoutPatterns: List<StopTime> = emptyList(),
)

@Serializable
data class StopTime(
    val realtime: Boolean? = null,
    val realtimeState: String? = null,
    /** Seconds after midnight of [serviceDay]. */
    val scheduledDeparture: Int? = null,
    /** Seconds after midnight of [serviceDay]. */
    val realtimeDeparture: Int? = null,
    /** Seconds. */
    val departureDelay: Int? = null,
    /** Epoch seconds of the midnight the departure times count from. */
    val serviceDay: Long? = null,
    val headsign: String? = null,
    val trip: DepartureTrip? = null,
) {
    /** When the vehicle is expected to leave (live if known, else scheduled), epoch milliseconds. */
    val departureEpochMillis: Long?
        get() {
            val day = serviceDay ?: return null
            val seconds = (if (realtime == true) realtimeDeparture else null) ?: scheduledDeparture ?: return null
            return (day + seconds) * 1000
        }

    val scheduledEpochMillis: Long?
        get() {
            val day = serviceDay ?: return null
            val seconds = scheduledDeparture ?: return null
            return (day + seconds) * 1000
        }
}

@Serializable
data class DepartureTrip(val gtfsId: String? = null, val route: Route? = null)

// ---------------------------------------------------------------------------
// Operators
// ---------------------------------------------------------------------------

@Serializable
data class AgenciesData(val agencies: List<Agency>? = null)

/** An operator that can be switched off (`OPERATOR_FILTERS` in `.env`). */
@Serializable
data class OperatorFilter(
    /** Feed scoped agency id, e.g. `1:BA`. */
    val id: String,
    val name: String,
)

// ---------------------------------------------------------------------------
// Geocoder (Pelias GeoJSON)
// ---------------------------------------------------------------------------

@Serializable
data class PeliasResponse(val features: List<PeliasFeature> = emptyList())

@Serializable
data class PeliasFeature(
    val geometry: PeliasGeometry? = null,
    val properties: PeliasProperties = PeliasProperties(),
) {
    /** `geometry.coordinates` is `[lon, lat]`. */
    val lat: Double? get() = geometry?.coordinates?.getOrNull(1)
    val lon: Double? get() = geometry?.coordinates?.getOrNull(0)

    /** True for transit stops and stations (source `gtfs1`, layers `stop` and `station`). */
    val isTransitStop: Boolean
        get() = properties.source?.startsWith("gtfs") == true &&
            (properties.layer == "stop" || properties.layer == "station")

    /** The stop's `gtfsId`: the `id` of a transit stop is `GTFS:` followed by it. */
    val stopGtfsId: String?
        get() = properties.id?.takeIf { isTransitStop && it.startsWith(GTFS_PREFIX) }?.removePrefix(GTFS_PREFIX)

}

private const val GTFS_PREFIX = "GTFS:"

@Serializable
data class PeliasGeometry(val type: String? = null, val coordinates: List<Double> = emptyList())

@Serializable
data class PeliasProperties(
    val id: String? = null,
    val gid: String? = null,
    val layer: String? = null,
    val source: String? = null,
    val name: String? = null,
    val label: String? = null,
    val locality: String? = null,
    @SerialName("region_a") val regionA: String? = null,
    /** Kilometres, in reverse geocoding results. */
    val distance: Double? = null,
)

// ---------------------------------------------------------------------------
// Coordinates
// ---------------------------------------------------------------------------

data class LatLon(val lat: Double, val lon: Double)

data class BoundingBox(val minLat: Double, val minLon: Double, val maxLat: Double, val maxLon: Double) {
    fun contains(lat: Double, lon: Double): Boolean = lat in minLat..maxLat && lon in minLon..maxLon

    companion object {
        /** The area the planner covers (`MIN_LON`, `MAX_LON`, `MIN_LAT`, `MAX_LAT` in `.env`). */
        val BAY_AREA = BoundingBox(minLat = 36.9, minLon = -123.1, maxLat = 38.6, maxLon = -121.5)

        fun enclosing(points: Iterable<LatLon>): BoundingBox? {
            val iterator = points.iterator()
            if (!iterator.hasNext()) return null
            val first = iterator.next()
            var minLat = first.lat
            var maxLat = first.lat
            var minLon = first.lon
            var maxLon = first.lon
            for (p in iterator) {
                if (p.lat < minLat) minLat = p.lat
                if (p.lat > maxLat) maxLat = p.lat
                if (p.lon < minLon) minLon = p.lon
                if (p.lon > maxLon) maxLon = p.lon
            }
            return BoundingBox(minLat, minLon, maxLat, maxLon)
        }
    }
}
