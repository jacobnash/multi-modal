package org.baytrip.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import java.io.File

/**
 * The captured requests and responses in docs/api-samples, the single source
 * of truth for these tests. They are read from the repository, not copied.
 */
object Fixtures {
    val dir: File by lazy {
        val candidates = listOfNotNull(
            System.getProperty("baytrip.apiSamplesDir")?.let(::File),
            File("../../docs/api-samples"),
            File("../docs/api-samples"),
            File("docs/api-samples"),
        )
        candidates.firstOrNull { it.isDirectory }?.canonicalFile ?: error(
            "docs/api-samples was not found (looked in ${candidates.joinToString { it.absolutePath }}). " +
                "The tests read the API samples from the repository; run them from a full checkout.",
        )
    }

    val envFile: File by lazy {
        val candidates = listOfNotNull(System.getProperty("baytrip.envFile")?.let(::File), File(dir, "../../.env"))
        candidates.firstOrNull { it.isFile }?.canonicalFile
            ?: error(".env was not found (looked in ${candidates.joinToString { it.absolutePath }}).")
    }

    fun text(name: String): String {
        val file = File(dir, name)
        check(file.isFile) { "API sample ${file.absolutePath} is missing." }
        return file.readText()
    }

    fun json(name: String): JsonObject = Json.parseToJsonElement(text(name)).jsonObject

    /** The `response` part of a sample, as the server sent it. */
    fun responseBody(name: String): String = json(name).getValue("response").toString()

    /** The variables of a plan sample: `request.variables`, or `request` itself. */
    fun requestVariables(name: String): JsonObject {
        val request = json(name).getValue("request").jsonObject
        return request["variables"]?.jsonObject ?: request
    }

    fun plan(name: String): Plan =
        BackendJson.decodeFromString(GraphQLResponse.serializer(PlanData.serializer()), responseBody(name)).data!!.plan!!

    /** The value of a `KEY='...'` or `KEY=...` line of `.env`. */
    fun env(key: String): String {
        val line = envFile.readLines().firstOrNull { it.startsWith("$key=") }
            ?: error("$key is not set in ${envFile.absolutePath}")
        return line.substringAfter('=').trim().removeSurrounding("'").removeSurrounding("\"")
    }

    const val WALK_TRANSIT = "plan-walk-transit.json"
    const val BIKE_TRANSIT = "plan-bike-transit.json"
    const val EBIKE_ONLY = "plan-ebike-only.json"
    const val BIKESHARE = "plan-bikeshare.json"
    const val WITHOUT_MUNI = "plan-without-muni.json"
    const val LEG_SWAP = "plan-leg-swap-drive-to-millbrae.json"

    val STERN_GROVE = TripPlace("Stern Grove", 37.7362, -122.4788)
    val SAN_MATEO = TripPlace("1825 South Grant Street, San Mateo", 37.553958, -122.30001)
    val POTRERO_HILL = TripPlace("Potrero Hill", 37.7605, -122.4009)
    val FERRY_BUILDING = TripPlace("Ferry Building", 37.7955, -122.3937)

    /** 2026-12-03 08:30:00 in America/Los_Angeles, the time of the plan samples. */
    const val SAMPLE_TIME_MILLIS = 1796315400000L

    val OPERATORS: List<OperatorFilter> by lazy {
        BackendJson.decodeFromString(
            kotlinx.serialization.builtins.ListSerializer(OperatorFilter.serializer()),
            env("OPERATOR_FILTERS"),
        )
    }
}

/** A transport that records requests and answers from a function. */
class FakeTransport(private val answer: (HttpRequest) -> HttpResponse) : HttpTransport {
    val requests = ArrayList<HttpRequest>()

    override suspend fun execute(request: HttpRequest): HttpResponse {
        requests += request
        return answer(request)
    }
}
