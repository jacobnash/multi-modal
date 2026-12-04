package org.baytrip.core

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import java.net.ProxySelector
import java.net.URI
import java.net.http.HttpClient
import java.time.Duration
import java.time.LocalDate
import java.time.LocalTime
import java.net.http.HttpRequest as JavaRequest
import java.net.http.HttpResponse as JavaResponse

/**
 * Talks to a real backend with the app's own clients, requests and models.
 * Skipped unless a base address is given:
 *
 *     ./gradlew :core:test --tests '*LiveBackendTest*' -Dbaytrip.liveBackend=https://trip.nash.engineering
 *
 * All three services are expected on that one host, as on the hosted backend.
 */
class LiveBackendTest {
    private val base: String? = System.getProperty("baytrip.liveBackend")?.takeIf { it.isNotBlank() }
    private lateinit var config: BackendConfig

    private val transport = HttpTransport { request ->
        val http = HttpClient.newBuilder().proxy(ProxySelector.getDefault()).connectTimeout(Duration.ofSeconds(20)).build()
        val builder = JavaRequest.newBuilder(URI(request.url)).timeout(Duration.ofSeconds(120))
        request.headers.forEach { (name, value) -> builder.header(name, value) }
        builder.method(
            request.method,
            request.body?.let { JavaRequest.BodyPublishers.ofString(it) } ?: JavaRequest.BodyPublishers.noBody(),
        )
        val response = http.send(builder.build(), JavaResponse.BodyHandlers.ofString())
        HttpResponse(response.statusCode(), response.body())
    }

    /** 08:30 on the next Monday, so that the timetable has ordinary weekday service. */
    private val time: TripTime
        get() {
            var day = LocalDate.now(PlanRequest.TIME_ZONE).plusDays(1)
            while (day.dayOfWeek != java.time.DayOfWeek.MONDAY) day = day.plusDays(1)
            return TripTime.LeaveAt(day.atTime(LocalTime.of(8, 30)).atZone(PlanRequest.TIME_ZONE).toInstant().toEpochMilli())
        }

    @Before
    fun setUp() {
        assumeTrue("set -Dbaytrip.liveBackend=<base address> to run", base != null)
        config = BackendConfig(base!!, base, base)
    }

    private fun plan(settings: RiderSettings, origin: TripPlace = Fixtures.STERN_GROVE, destination: TripPlace = Fixtures.SAN_MATEO, legSwap: LegSwap? = null): Plan =
        runBlocking {
            GraphQLTripPlannerClient(transport) { config }
                .plan(PlanRequest.variables(origin, destination, time, settings, Fixtures.OPERATORS, legSwap = legSwap))
        }

    @Test
    fun `walk and transit plan decodes, with fares`() {
        val plan = plan(RiderSettings())
        assertTrue(plan.itineraries.isNotEmpty())
        val itinerary = plan.itineraries[0]
        assertEquals("Stern Grove", itinerary.legs.first().from.name)
        assertTrue(itinerary.legs.any { it.isTransit })
        assertTrue(itinerary.legs.all { it.coordinates.size >= 2 })
        assertNotNull("priced by the trip-proxy", Fares.summary(itinerary).text)
        println("live walk+transit: ${ItineraryPresentation(itinerary).timeRange}, ${ItineraryPresentation(itinerary).duration}, ${Fares.summary(itinerary).text}, " +
            itinerary.legs.joinToString(" > ") { LegPresentation(it).badgeText })
    }

    @Test
    fun `without Muni has no Muni leg`() {
        val plan = plan(RiderSettings().withOperator("1:SF", enabled = false))
        assertTrue(plan.itineraries.isNotEmpty())
        assertTrue(plan.itineraries.flatMap { it.legs }.none { it.route?.agency?.gtfsId == "1:SF" })
    }

    @Test
    fun `own e-bike, Bay Wheels and walk options are accepted`() {
        val ebike = plan(RiderSettings(ownBike = true).withBikeType(BikeType.EBIKE))
        assertTrue(ebike.itineraries.flatMap { it.legs }.any { it.mode == "BICYCLE" })
        val bayWheels = plan(RiderSettings(bayWheels = true), Fixtures.POTRERO_HILL, Fixtures.FERRY_BUILDING)
        assertTrue(bayWheels.itineraries.isNotEmpty())
        println("live Bay Wheels: " + bayWheels.itineraries.joinToString(" | ") { it.legs.joinToString(">") { l -> LegPresentation(l).modeLabel } })
        // walkSpeed, walkReluctance and wheelchair are in docs/API.md but in no sample
        val walk = plan(RiderSettings(walkSpeed = 1.67, avoidWalking = true))
        assertTrue(walk.itineraries.isNotEmpty())
        // Whether accessible trips exist depends on the feed; the request itself must be accepted.
        val wheelchair = plan(RiderSettings(wheelchair = true))
        assertTrue(wheelchair.routingErrors.isNotEmpty() || wheelchair.itineraries.isNotEmpty())
        println("live walk speed + avoid walking: ${walk.itineraries.size} itineraries; " +
            "wheelchair: ${wheelchair.itineraries.size} itineraries, errors ${wheelchair.routingErrors.map { it.code }}")
    }

    @Test
    fun `leg swap re-plans with a drive to the Caltrain leg`() {
        val original = plan(RiderSettings()).itineraries[0]
        val index = original.legs.indexOfLast { it.isTransit }
        val option = LegSwap.options(index, original, Fixtures.STERN_GROVE, Fixtures.SAN_MATEO)
            .single { it.kind == LegSwapOption.Kind.DRIVE_TO_HERE }
        val swapped = plan(RiderSettings(), legSwap = option.swap)
        assertTrue(swapped.itineraries.isNotEmpty())
        assertEquals("CAR", swapped.itineraries[0].legs.first().mode)
        println("live leg swap: ${option.swap.bannerText} -> ${ItineraryPresentation(swapped.itineraries[0]).duration} instead of ${ItineraryPresentation(original).duration}")
    }

    @Test
    fun `docks, departures and agencies`() = runBlocking {
        val client = GraphQLTripPlannerClient(transport) { config }
        val docks = MapDock.of(client.bikeRentalStations())
        assertTrue(docks.size > 100)
        val departures = client.stopDepartures("1:901901")
        assertEquals("Daly City", departures?.name)
        val ids = client.agencies().map { it.gtfsId }
        assertTrue(Fixtures.OPERATORS.all { it.id in ids })
        println("live: ${docks.size} docks, ${departures?.stoptimesWithoutPatterns?.size} departures, ${ids.size} agencies")
    }

    @Test
    fun `geocoder autocomplete and reverse`() = runBlocking {
        val geocoder = PeliasGeocoder(transport) { config }
        val found = geocoder.autocomplete("Embarcadero", LatLon(37.7749, -122.4194))
        assertTrue(found.isNotEmpty())
        assertTrue(found.all { BoundingBox.BAY_AREA.contains(it.lat, it.lon) })
        assertTrue(found.any { it.isTransitStop })
        assertNotNull(geocoder.reverse(37.7955, -122.3937))
        println("live autocomplete: " + found.joinToString { it.name })
    }

    @Test
    fun `map tiles are PNG images`() {
        for (highDensity in listOf(false, true)) {
            val url = config.tileUrlTemplate(highDensity).replace("{z}", "12").replace("{x}", "655").replace("{y}", "1583")
            val http = HttpClient.newBuilder().proxy(ProxySelector.getDefault()).build()
            val response = http.send(JavaRequest.newBuilder(URI(url)).build(), JavaResponse.BodyHandlers.ofByteArray())
            assertEquals(url, 200, response.statusCode())
            assertEquals(0x89.toByte(), response.body()[0])
            assertEquals('P'.code.toByte(), response.body()[1])
        }
    }
}
