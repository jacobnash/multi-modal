package org.baytrip.core

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class BackendTest {
    private val config = BackendConfig("http://10.0.2.2:8085/", " http://10.0.2.2:4000", "http://10.0.2.2:7070")
    private val leaveAt = TripTime.LeaveAt(Fixtures.SAMPLE_TIME_MILLIS)

    private fun body(request: HttpRequest): JsonObject = BackendJson.parseToJsonElement(request.body!!).jsonObject

    @Test
    fun `plan posts the query and the variables to the trip-proxy`() = runTest {
        val transport = FakeTransport { HttpResponse(200, Fixtures.responseBody(Fixtures.WALK_TRANSIT)) }
        val client = GraphQLTripPlannerClient(transport) { config }
        val variables = PlanRequest.variables(
            Fixtures.STERN_GROVE, Fixtures.SAN_MATEO, leaveAt, RiderSettings(), Fixtures.OPERATORS, numItineraries = 3,
        )
        val plan = client.plan(variables)

        assertEquals(2, plan.itineraries.size)
        val request = transport.requests.single()
        assertEquals("POST", request.method)
        assertEquals("http://10.0.2.2:8085/otp/routers/default/index/graphql", request.url)
        assertEquals("application/json", request.headers["Content-Type"])
        assertEquals(setOf("query", "variables"), body(request).keys)
        assertEquals(PlanQuery.TEXT, (body(request).getValue("query") as JsonPrimitive).content)
        assertEquals(Fixtures.requestVariables(Fixtures.WALK_TRANSIT), body(request).getValue("variables"))
    }

    @Test
    fun `invalid leg swap answers HTTP 400 with a message`() = runTest {
        val transport = FakeTransport { HttpResponse(400, """{"errors": [{"message": "invalid legswap cursor"}]}""") }
        val client = GraphQLTripPlannerClient(transport) { config }
        try {
            client.plan(PlanRequest.variables(Fixtures.STERN_GROVE, Fixtures.SAN_MATEO, leaveAt, RiderSettings()))
            fail("expected an exception")
        } catch (e: BackendException) {
            assertEquals("invalid legswap cursor", e.message)
        }
    }

    @Test
    fun `errors and unreadable answers become messages`() = runTest {
        suspend fun messageFor(status: Int, text: String): String? = try {
            GraphQLTripPlannerClient(FakeTransport { HttpResponse(status, text) }) { config }
                .plan(PlanRequest.variables(Fixtures.STERN_GROVE, Fixtures.SAN_MATEO, leaveAt, RiderSettings()))
            null
        } catch (e: BackendException) {
            e.message
        }
        assertEquals("The trip planner answered with HTTP 502.", messageFor(502, "<html>Bad Gateway</html>"))
        assertEquals("The trip planner sent an answer this app does not understand.", messageFor(200, "not json"))
        assertEquals("Validation error", messageFor(200, """{"errors":[{"message":"Validation error"}],"data":null}"""))
        assertEquals("The trip planner sent no plan.", messageFor(200, """{"data":{"plan":null}}"""))
        // routing errors are not an exception: the plan says why it is empty
        assertNull(messageFor(200, """{"data":{"plan":{"routingErrors":[{"code":"OUTSIDE_BOUNDS","description":"x"}],"itineraries":[]}}}"""))
    }

    @Test
    fun `bikeshare stations, departures and agencies`() = runTest {
        val transport = FakeTransport { request ->
            val query = (body(request).getValue("query") as JsonPrimitive).content
            HttpResponse(
                200,
                when {
                    "bikeRentalStations" in query -> Fixtures.responseBody("bikeshare-stations.json")
                    "stoptimesWithoutPatterns" in query -> Fixtures.responseBody("stop-departures.json")
                    else -> Fixtures.responseBody("agencies.json")
                },
            )
        }
        val client = GraphQLTripPlannerClient(transport) { config }
        assertEquals(3, client.bikeRentalStations().size)
        assertFalse("variables" in body(transport.requests.last()))
        assertEquals("Daly City", client.stopDepartures("1:901901")?.name)
        assertEquals(
            """{"id":"1:901901","count":4}""",
            body(transport.requests.last()).getValue("variables").toString(),
        )
        assertTrue(client.agencies().any { it.gtfsId == "1:BA" })
        assertEquals(3, MapDock.of(client.bikeRentalStations()).size)
    }

    @Test
    fun `autocomplete asks Pelias within the covered area`() = runTest {
        val transport = FakeTransport { HttpResponse(200, Fixtures.responseBody("geocode-autocomplete-station.json")) }
        val geocoder = PeliasGeocoder(transport) { config }
        val results = geocoder.autocomplete(" Embarcadero & Market ", LatLon(37.7749, -122.4194), size = 3)

        val request = transport.requests.single()
        assertEquals("GET", request.method)
        assertEquals(
            "http://10.0.2.2:4000/v1/autocomplete?text=Embarcadero%20%26%20Market" +
                "&focus.point.lat=37.7749&focus.point.lon=-122.4194&size=3" +
                "&boundary.rect.min_lat=36.9&boundary.rect.max_lat=38.6" +
                "&boundary.rect.min_lon=-123.1&boundary.rect.max_lon=-121.5",
            request.url,
        )
        assertEquals(3, results.size)
        val station = results[0]
        assertEquals("Embarcadero BART", station.name)
        assertEquals("Embarcadero BART, San Francisco, CA, USA", station.label)
        assertEquals("San Francisco, CA, USA", station.detail)
        assertTrue(station.isTransitStop)
        assertEquals(TripPlace("Embarcadero BART", 37.79281, -122.39685), station.tripPlace)
        assertFalse(results[1].isTransitStop)
    }

    @Test
    fun `empty text asks nothing`() = runTest {
        val transport = FakeTransport { fail("no request expected"); HttpResponse(500, "") }
        assertEquals(emptyList<PlaceSuggestion>(), PeliasGeocoder(transport) { config }.autocomplete("   "))
    }

    @Test
    fun `reverse geocoding`() = runTest {
        val transport = FakeTransport { HttpResponse(200, Fixtures.responseBody("geocode-reverse.json")) }
        val place = PeliasGeocoder(transport) { config }.reverse(37.7955, -122.3937)
        assertEquals("http://10.0.2.2:4000/v1/reverse?point.lat=37.7955&point.lon=-122.3937&size=1", transport.requests.single().url)
        assertEquals("Ferry Building Bike Rentals", place?.name)
        assertNotNull(place?.tripPlace)
    }

    @Test
    fun `geocoder errors become messages`() = runTest {
        try {
            PeliasGeocoder(FakeTransport { HttpResponse(500, "oops") }) { config }.autocomplete("x")
            fail("expected an exception")
        } catch (e: BackendException) {
            assertEquals("The place search answered with HTTP 500.", e.message)
        }
    }

    @Test
    fun `service urls`() {
        assertEquals("http://10.0.2.2:7070/styles/bicycle/{z}/{x}/{y}.png", config.tileUrlTemplate(highDensity = false))
        assertEquals("http://10.0.2.2:7070/styles/bicycle/{z}/{x}/{y}@2x.png", config.tileUrlTemplate(highDensity = true))
        val style = MapStyle.rasterStyle(config.tileUrlTemplate(false)).toString()
        assertTrue("\"tiles\":[\"http://10.0.2.2:7070/styles/bicycle/{z}/{x}/{y}.png\"]" in style)
        assertTrue("\"tileSize\":512" in style)
        assertFalse("glyphs" in style)
    }

    @Test
    fun `plain http is only for the local network`() {
        for (host in listOf("localhost", "10.0.2.2", "127.0.0.1", "192.168.1.20", "172.16.0.5", "172.31.255.1", "10.1.2.3", "169.254.3.4", "mymac.local", "nas", "[::1]", "fd12:3456::1")) {
            assertTrue(host, BackendConfig.isLocalHost(host))
        }
        for (host in listOf("example.com", "8.8.8.8", "172.32.0.1", "172.15.0.1", "192.169.1.1", "11.0.0.1", "2001:db8::1", "")) {
            assertFalse(host, BackendConfig.isLocalHost(host))
        }
        assertNull(BackendConfig.problemWith("http://192.168.1.20:8085"))
        assertNull(BackendConfig.problemWith("http://10.0.2.2:8085/"))
        assertNull(BackendConfig.problemWith("https://trips.example.org"))
        assertNotNull(BackendConfig.problemWith("http://trips.example.org"))
        assertNotNull(BackendConfig.problemWith(""))
        assertNotNull(BackendConfig.problemWith("192.168.1.20:8085"))
        assertNotNull(BackendConfig.problemWith("ftp://192.168.1.20"))
        assertTrue(BackendConfig.isAllowed("http://10.0.2.2:7070/styles/bicycle/{z}/{x}/{y}.png"))
        assertTrue(BackendConfig.isAllowed("https://tiles.example.org/styles/bicycle/3/1/2.png"))
        assertFalse(BackendConfig.isAllowed("http://tiles.example.org/styles/bicycle/3/1/2.png"))
        assertFalse(BackendConfig.isAllowed("file:///etc/passwd"))
    }
}
