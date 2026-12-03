package org.baytrip.app

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.baytrip.app.ui.TripMapRenderer
import org.baytrip.core.BackendConfig
import org.baytrip.core.BackendJson
import org.baytrip.core.Geocoder
import org.baytrip.core.GraphQLTripPlannerClient
import org.baytrip.core.HttpRequest
import org.baytrip.core.HttpResponse
import org.baytrip.core.HttpTransport
import org.baytrip.core.LatLon
import org.baytrip.core.LegSwap
import org.baytrip.core.MapContent
import org.baytrip.core.MapDock
import org.baytrip.core.OperatorFilter
import org.baytrip.core.PeliasGeocoder
import org.baytrip.core.RiderSettings
import org.baytrip.core.TripPlannerApi
import java.io.File
import java.io.IOException
import java.net.URLDecoder

/** The captured samples in docs/api-samples, read from the repository (not copied). */
object Samples {
    val dir: File by lazy {
        val candidates = listOfNotNull(
            System.getProperty("baytrip.apiSamplesDir")?.let(::File),
            File("../../docs/api-samples"),
            File("../docs/api-samples"),
        )
        candidates.firstOrNull { it.isDirectory }?.canonicalFile ?: error(
            "docs/api-samples was not found (looked in ${candidates.joinToString { it.absolutePath }}). " +
                "The tests read the API samples from the repository; run them from a full checkout.",
        )
    }

    private val envFile: File by lazy {
        val candidates = listOfNotNull(System.getProperty("baytrip.envFile")?.let(::File), File(dir, "../../.env"))
        candidates.firstOrNull { it.isFile }?.canonicalFile
            ?: error(".env was not found (looked in ${candidates.joinToString { it.absolutePath }}).")
    }

    fun json(name: String): JsonObject {
        val file = File(dir, name)
        check(file.isFile) { "API sample ${file.absolutePath} is missing." }
        return Json.parseToJsonElement(file.readText()).jsonObject
    }

    fun responseBody(name: String): String = json(name).getValue("response").toString()

    fun env(key: String): String {
        val line = envFile.readLines().firstOrNull { it.startsWith("$key=") } ?: error("$key is not set in .env")
        return line.substringAfter('=').trim().removeSurrounding("'").removeSurrounding("\"")
    }

    val operators: List<OperatorFilter> by lazy {
        BackendJson.decodeFromString(ListSerializer(OperatorFilter.serializer()), env("OPERATOR_FILTERS"))
    }

    /** 2026-12-03 08:30:00 in America/Los_Angeles, the time of the plan samples. */
    const val TIME_MILLIS = 1796315400000L
}

/**
 * Stands in for the three services: records every request and answers with
 * the captured sample that matches it.
 */
class FakeBackend : HttpTransport {
    val requests = ArrayList<HttpRequest>()

    /** When set, every request fails as if the server could not be reached. */
    var unreachable = false

    /** When set, plan requests with a leg swap are answered with HTTP 400. */
    var rejectLegSwap = false

    /** `variables` of every plan request, in order. */
    val planVariables: List<JsonObject>
        get() = requests.filter { it.method == "POST" }.map { body(it) }
            .filter { "plan(" in (it.getValue("query") as JsonPrimitive).content }
            .map { it.getValue("variables").jsonObject }

    val geocoderUrls: List<String> get() = requests.filter { it.method == "GET" }.map { it.url }

    override suspend fun execute(request: HttpRequest): HttpResponse {
        requests += request
        if (unreachable) throw IOException("failed to connect")
        return when {
            request.url.endsWith(BackendConfig.GRAPHQL_PATH) -> graphQL(body(request))
            "/v1/autocomplete" in request.url -> {
                val text = URLDecoder.decode(request.url.substringAfter("text=").substringBefore('&'), "UTF-8")
                val sample = if (text.startsWith("Emb", ignoreCase = true)) "geocode-autocomplete-station.json" else "geocode-autocomplete.json"
                HttpResponse(200, Samples.responseBody(sample))
            }
            "/v1/reverse" in request.url -> HttpResponse(200, Samples.responseBody("geocode-reverse.json"))
            else -> HttpResponse(404, "not found")
        }
    }

    private fun graphQL(body: JsonObject): HttpResponse {
        val query = (body.getValue("query") as JsonPrimitive).content
        return when {
            "bikeRentalStations" in query -> HttpResponse(200, Samples.responseBody("bikeshare-stations.json"))
            "stoptimesWithoutPatterns" in query -> HttpResponse(200, Samples.responseBody("stop-departures.json"))
            "agencies" in query && "plan(" !in query -> HttpResponse(200, Samples.responseBody("agencies.json"))
            else -> plan(body.getValue("variables").jsonObject)
        }
    }

    private fun plan(variables: JsonObject): HttpResponse {
        val modes = variables.getValue("modes").jsonArray.map { it.jsonObject }
        val first = (modes.first().getValue("mode") as JsonPrimitive).content
        val cursor = (variables["pageCursor"] as? JsonPrimitive)?.content
        val sample = when {
            cursor != null && (rejectLegSwap || LegSwap.parse(cursor) == null) ->
                return HttpResponse(400, """{"errors": [{"message": "invalid legswap cursor"}]}""")
            cursor != null -> "plan-leg-swap-drive-to-millbrae.json"
            variables["banned"] != null -> "plan-without-muni.json"
            first == "BICYCLE" && modes.first()["qualifier"] != null -> "plan-bikeshare.json"
            first == "BICYCLE" && modes.size == 1 -> "plan-ebike-only.json"
            first == "BICYCLE" -> "plan-bike-transit.json"
            else -> "plan-walk-transit.json"
        }
        return HttpResponse(200, Samples.responseBody(sample))
    }

    private fun body(request: HttpRequest): JsonObject = Json.parseToJsonElement(request.body!!).jsonObject
}

class InMemorySettingsStore(
    override val defaultBackendConfig: BackendConfig = TEST_BACKEND,
) : SettingsStore {
    override var riderSettings: RiderSettings = RiderSettings()
    override var backendConfig: BackendConfig = defaultBackendConfig
}

val TEST_BACKEND = BackendConfig("http://10.0.2.2:8085", "http://10.0.2.2:4000", "http://10.0.2.2:7070")

class FakeLocation(var position: LatLon? = LatLon(37.7605, -122.4009), var granted: Boolean = true) : LocationProvider {
    override fun hasPermission(): Boolean = granted
    override suspend fun currentLocation(): LatLon? = position
}

/** A map that needs no native library and remembers what it was asked to draw. */
class RecordingMap : TripMapRenderer {
    var content: MapContent? = null
    var docks: List<MapDock> = emptyList()
    var tileUrlTemplate: String? = null

    @Composable
    override fun Render(content: MapContent, docks: List<MapDock>, tileUrlTemplate: String, modifier: Modifier) {
        this.content = content
        this.docks = docks
        this.tileUrlTemplate = tileUrlTemplate
        Box(modifier)
    }
}

/** The app with the backend, the location and the map replaced; everything else is real. */
class TestContainer(
    val backend: FakeBackend = FakeBackend(),
    override val settings: InMemorySettingsStore = InMemorySettingsStore(),
    override val operators: List<OperatorFilter> = Samples.operators,
    override val location: FakeLocation = FakeLocation(),
    val map: RecordingMap = RecordingMap(),
    var now: Long = Samples.TIME_MILLIS,
) : AppContainer {
    override val api: TripPlannerApi = GraphQLTripPlannerClient(backend) { settings.backendConfig }
    override val geocoder: Geocoder = PeliasGeocoder(backend) { settings.backendConfig }
    override val mapRenderer: TripMapRenderer get() = map
    override val autocompleteDebounceMillis: Long = 0
    override val clock: () -> Long = { now }
}

fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.content
