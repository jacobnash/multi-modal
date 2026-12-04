package org.baytrip.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.net.URI
import java.net.URLEncoder

// ---------------------------------------------------------------------------
// Transport: the one thing that touches the network, replaced by a fake in tests
// ---------------------------------------------------------------------------

data class HttpRequest(
    val method: String,
    val url: String,
    val headers: Map<String, String> = emptyMap(),
    val body: String? = null,
)

data class HttpResponse(val status: Int, val body: String) {
    val isSuccessful: Boolean get() = status in 200..299
}

fun interface HttpTransport {
    /** Performs the request. Throws [java.io.IOException] when the server can not be reached. */
    suspend fun execute(request: HttpRequest): HttpResponse
}

/** The backend answered, but not with something usable. [message] can be shown to the rider. */
class BackendException(message: String, cause: Throwable? = null) : Exception(message, cause)

// ---------------------------------------------------------------------------
// Where the services are
// ---------------------------------------------------------------------------

/**
 * Base URLs of the three services (docs/API.md, "Services"), without the paths.
 * A hosted backend serves all three from one host (`https://trip.nash.engineering`);
 * a local stack has one port each, see [LOCAL_EMULATOR].
 */
@Serializable
data class BackendConfig(
    val tripPlanningBaseUrl: String,
    val geocoderBaseUrl: String,
    val mapTilesBaseUrl: String,
) {
    val graphQLEndpoint: String get() = normalize(tripPlanningBaseUrl) + GRAPHQL_PATH

    fun geocoderUrl(endpoint: String, parameters: List<Pair<String, String>>): String =
        normalize(geocoderBaseUrl) + "/v1/" + endpoint + "?" +
            parameters.joinToString("&") { (key, value) -> "${encode(key)}=${encode(value)}" }

    /**
     * Raster tile template of the background map, 512 px tiles
     * (`/styles/bicycle/{z}/{x}/{y}.png`, `@2x.png` for high-density screens).
     */
    fun tileUrlTemplate(highDensity: Boolean): String =
        normalize(mapTilesBaseUrl) + "/styles/bicycle/{z}/{x}/{y}" + (if (highDensity) "@2x" else "") + ".png"

    companion object {
        const val GRAPHQL_PATH = "/otp/routers/default/index/graphql"

        /** A stack started with `make start` on the machine that runs the Android emulator. */
        val LOCAL_EMULATOR = BackendConfig("http://10.0.2.2:8085", "http://10.0.2.2:4000", "http://10.0.2.2:7070")

        /** Trims white space and trailing slashes. */
        fun normalize(baseUrl: String): String = baseUrl.trim().trimEnd('/')

        private fun encode(value: String): String = URLEncoder.encode(value, "UTF-8").replace("+", "%20")

        /**
         * Checks a base URL the rider typed. Returns what is wrong with it, or
         * `null` if it can be used. Unencrypted `http://` is only accepted for
         * addresses on the local network, see [isLocalHost].
         */
        fun problemWith(baseUrl: String): String? {
            val text = normalize(baseUrl)
            if (text.isEmpty()) return "Enter an address, for example http://192.168.1.20:8085"
            val uri = try {
                URI(text)
            } catch (e: Exception) {
                return "This is not a valid address."
            }
            val host = uri.host
            if (uri.scheme !in setOf("http", "https") || host.isNullOrEmpty()) {
                return "The address must start with http:// or https:// and name a host."
            }
            if (uri.scheme == "http" && !isLocalHost(host)) {
                return "Use https:// for servers that are not on your local network."
            }
            return null
        }

        /** True if a request to [url] may be sent: https anywhere, http only to local addresses. */
        fun isAllowed(url: String): Boolean {
            val uri = try {
                URI(url.substringBefore('{'))
            } catch (e: Exception) {
                return false
            }
            val host = uri.host ?: return false
            return when (uri.scheme) {
                "https" -> true
                "http" -> isLocalHost(host)
                else -> false
            }
        }

        /**
         * Hosts on the same machine or the local network: `localhost`, the
         * emulator's `10.0.2.2`, private IPv4 ranges (10/8, 172.16/12,
         * 192.168/16), link-local and loopback addresses, `*.local`, `*.lan`,
         * `*.home.arpa` and names without a dot.
         */
        fun isLocalHost(host: String): Boolean {
            val h = host.trim().trim('[', ']').lowercase()
            if (h.isEmpty()) return false
            val octets = h.split('.').map { it.toIntOrNull() }
            if (octets.size == 4 && octets.all { it != null && it in 0..255 }) {
                val (a, b) = octets.map { it!! }
                return a == 10 || a == 127 || (a == 172 && b in 16..31) || (a == 192 && b == 168) ||
                    (a == 169 && b == 254)
            }
            if (':' in h) { // IPv6: loopback, link-local, unique local
                return h == "::1" || h.startsWith("fe80:") || h.startsWith("fc") || h.startsWith("fd")
            }
            return h == "localhost" || h.endsWith(".local") || h.endsWith(".lan") ||
                h.endsWith(".home.arpa") || h.endsWith(".localhost") || '.' !in h
        }
    }
}

// ---------------------------------------------------------------------------
// Trip planning (GraphQL through the trip-proxy)
// ---------------------------------------------------------------------------

interface TripPlannerApi {
    suspend fun plan(variables: PlanVariables): Plan
    suspend fun bikeRentalStations(): List<BikeRentalStation>
    suspend fun stopDepartures(stopId: String, count: Int = 4): StopDepartures?
    suspend fun agencies(): List<Agency>
}

class GraphQLTripPlannerClient(
    private val transport: HttpTransport,
    private val config: () -> BackendConfig,
) : TripPlannerApi {

    override suspend fun plan(variables: PlanVariables): Plan =
        query(PlanQuery.textFor(variables), variables.toJson(), PlanData.serializer()).plan
            ?: throw BackendException("The trip planner sent no plan.")

    override suspend fun bikeRentalStations(): List<BikeRentalStation> =
        query(PlanQuery.BIKE_RENTAL_STATIONS, null, BikeRentalStationsData.serializer()).bikeRentalStations.orEmpty()

    override suspend fun stopDepartures(stopId: String, count: Int): StopDepartures? {
        val variables = buildJsonObject {
            put("id", stopId)
            put("count", count)
        }
        return query(PlanQuery.STOP_DEPARTURES, variables, StopDeparturesData.serializer()).stop
    }

    override suspend fun agencies(): List<Agency> =
        query(PlanQuery.AGENCIES, null, AgenciesData.serializer()).agencies.orEmpty()

    /** POSTs `{"query": ..., "variables": ...}` and returns `data`. */
    suspend fun <T> query(query: String, variables: JsonObject?, data: KSerializer<T>): T {
        val body = buildJsonObject {
            put("query", query)
            if (variables != null) put("variables", variables)
        }
        val response = transport.execute(
            HttpRequest(
                method = "POST",
                url = config().graphQLEndpoint,
                headers = mapOf("Content-Type" to "application/json", "Accept" to "application/json"),
                body = body.toString(),
            ),
        )
        val parsed = try {
            BackendJson.decodeFromString(GraphQLResponse.serializer(data), response.body)
        } catch (e: SerializationException) {
            if (!response.isSuccessful) throw BackendException("The trip planner answered with HTTP ${response.status}.", e)
            throw BackendException("The trip planner sent an answer this app does not understand.", e)
        } catch (e: IllegalArgumentException) {
            if (!response.isSuccessful) throw BackendException("The trip planner answered with HTTP ${response.status}.", e)
            throw BackendException("The trip planner sent an answer this app does not understand.", e)
        }
        val errorMessage = parsed.errors?.firstNotNullOfOrNull { it.message?.takeIf(String::isNotBlank) }
        if (!response.isSuccessful) {
            // For example an invalid leg swap: HTTP 400 with {"errors": [{"message": ...}]}
            throw BackendException(errorMessage ?: "The trip planner answered with HTTP ${response.status}.")
        }
        return parsed.data ?: throw BackendException(errorMessage ?: "The trip planner sent an empty answer.")
    }
}

// ---------------------------------------------------------------------------
// Geocoder (Pelias)
// ---------------------------------------------------------------------------

/** A place found by the geocoder. */
data class PlaceSuggestion(
    /** Short name: "Embarcadero BART". */
    val name: String,
    /** Full label: "Embarcadero BART, San Francisco, CA, USA". */
    val label: String,
    val lat: Double,
    val lon: Double,
    val layer: String? = null,
    /** The stop's `gtfsId` if this is a transit stop or station. */
    val stopGtfsId: String? = null,
) {
    val isTransitStop: Boolean get() = stopGtfsId != null
    val tripPlace: TripPlace get() = TripPlace(name, lat, lon)

    /** What follows the name in the label: "San Francisco, CA, USA". */
    val detail: String
        get() = label.removePrefix(name).trimStart(',', ' ')

    companion object {
        fun of(feature: PeliasFeature): PlaceSuggestion? {
            val lat = feature.lat ?: return null
            val lon = feature.lon ?: return null
            val label = feature.properties.label ?: feature.properties.name ?: return null
            return PlaceSuggestion(
                name = feature.properties.name ?: label,
                label = label,
                lat = lat,
                lon = lon,
                layer = feature.properties.layer,
                stopGtfsId = feature.stopGtfsId,
            )
        }
    }
}

interface Geocoder {
    /** Suggestions while typing. [focus] ranks nearby places first. */
    suspend fun autocomplete(text: String, focus: LatLon? = null, size: Int = 8): List<PlaceSuggestion>

    /** "What is here": the nearest known place, or `null`. */
    suspend fun reverse(lat: Double, lon: Double): PlaceSuggestion?
}

class PeliasGeocoder(
    private val transport: HttpTransport,
    private val bounds: BoundingBox = BoundingBox.BAY_AREA,
    private val config: () -> BackendConfig,
) : Geocoder {

    override suspend fun autocomplete(text: String, focus: LatLon?, size: Int): List<PlaceSuggestion> {
        val query = text.trim()
        if (query.isEmpty()) return emptyList()
        val parameters = buildList {
            add("text" to query)
            if (focus != null) {
                add("focus.point.lat" to TripPlace.plain(focus.lat))
                add("focus.point.lon" to TripPlace.plain(focus.lon))
            }
            add("size" to size.toString())
            add("boundary.rect.min_lat" to TripPlace.plain(bounds.minLat))
            add("boundary.rect.max_lat" to TripPlace.plain(bounds.maxLat))
            add("boundary.rect.min_lon" to TripPlace.plain(bounds.minLon))
            add("boundary.rect.max_lon" to TripPlace.plain(bounds.maxLon))
        }
        return get("autocomplete", parameters).features.mapNotNull(PlaceSuggestion::of)
    }

    override suspend fun reverse(lat: Double, lon: Double): PlaceSuggestion? {
        val parameters = listOf(
            "point.lat" to TripPlace.plain(lat),
            "point.lon" to TripPlace.plain(lon),
            "size" to "1",
        )
        return get("reverse", parameters).features.firstNotNullOfOrNull(PlaceSuggestion::of)
    }

    private suspend fun get(endpoint: String, parameters: List<Pair<String, String>>): PeliasResponse {
        val response = transport.execute(
            HttpRequest("GET", config().geocoderUrl(endpoint, parameters), mapOf("Accept" to "application/json")),
        )
        if (!response.isSuccessful) throw BackendException("The place search answered with HTTP ${response.status}.")
        return try {
            BackendJson.decodeFromString(PeliasResponse.serializer(), response.body)
        } catch (e: SerializationException) {
            throw BackendException("The place search sent an answer this app does not understand.", e)
        }
    }
}
