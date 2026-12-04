package org.baytrip.app

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.baytrip.app.ui.AppRoot
import org.baytrip.core.LegSwap
import org.baytrip.core.MapStop
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * The main flows through the real screens, on the JVM (Robolectric), with the
 * backend replaced by one that answers from docs/api-samples.
 */
@RunWith(RobolectricTestRunner::class)
class AppFlowTest {
    @get:Rule
    val compose = createComposeRule()

    private val container = TestContainer()
    private val backend get() = container.backend
    private lateinit var viewModel: TripViewModel

    @Before
    fun setUp() {
        viewModel = TripViewModel(container)
        compose.setContent { AppRoot(viewModel, container.location, container.mapRenderer) }
    }

    private fun choosePlaces() {
        compose.onNodeWithTag("originField").performTextInput("Embarcadero")
        compose.onNodeWithText("Embarcadero BART").assertIsDisplayed()
        compose.onNodeWithTag("suggestion-0").performClick()
        compose.onNodeWithTag("destinationField").performTextInput("1825 s grant")
        compose.onNodeWithTag("suggestion-0").performClick()
    }

    private fun search() {
        compose.onNodeWithTag("searchButton").performScrollTo().performClick()
        compose.waitForIdle()
    }

    @Test
    fun `search shows the itineraries of the sample with times, lines and fares`() {
        compose.onNodeWithTag("searchButton").assertIsNotEnabled()
        choosePlaces()
        compose.onNodeWithTag("originField").assertTextContains("Embarcadero BART")
        compose.onNodeWithTag("destinationField").assertTextContains("1825 South Grant Street")
        compose.onNodeWithTag("searchButton").assertIsEnabled()
        search()

        compose.onNodeWithTag("tripTitle").assertTextContains("Embarcadero BART → 1825 South Grant Street")
        compose.onAllNodesWithTag("itinerary-0").assertCountEquals(1)
        compose.onAllNodesWithTag("itinerary-1").assertCountEquals(1)
        compose.onAllNodesWithTag("itinerary-2").assertCountEquals(0)
        compose.onNodeWithText("8:40 AM – 10:09 AM").assertIsDisplayed()
        compose.onNodeWithText("1 h 29 min").assertIsDisplayed()
        compose.onNodeWithText("1 h 23 min").assertExists()
        // both trips cost the same
        compose.onAllNodesWithText("$12.20 · Clipper $12.05").assertCountEquals(2)
        // the leg strip: Muni 28, BART Red-S, Caltrain, in the routes' colours
        compose.onAllNodesWithContentDescription("Bus 28").assertCountEquals(2)
        compose.onAllNodesWithContentDescription("BART Red-S").assertCountEquals(2)
        compose.onAllNodesWithContentDescription("Train Local Weekday").assertCountEquals(2)
        compose.onAllNodesWithText("Leaves 19th Ave & Sloat Blvd at 8:49 AM").assertCountEquals(1)
        compose.onNodeWithText("Regular adult single-ride fares. Passes and discounts are not included.").assertExists()
        // nothing in the sample is live
        compose.onAllNodesWithText("Live", substring = true).assertCountEquals(0)

        val variables = backend.planVariables.single()
        assertEquals("Embarcadero BART::37.79281,-122.39685", variables.string("fromPlace"))
        assertEquals("2026-12-03", variables.string("date"))
        assertEquals("08:30:00", variables.string("time"))
        assertEquals("false", variables.string("arriveBy"))
    }

    @Test
    fun `detail shows the map, the legs, the per-leg fares and the disclaimer`() {
        choosePlaces()
        search()
        compose.onNodeWithTag("itinerary-0").performClick()

        compose.onNodeWithText("Trip details").assertIsDisplayed()
        compose.onNodeWithTag("map").assertExists()
        compose.onNodeWithTag("totalFare").assertTextContains("Fare: $12.20 · Clipper $12.05")
        for (index in 0..6) compose.onNodeWithTag("leg-$index").assertExists()
        compose.onAllNodesWithTag("leg-7").assertCountEquals(0)

        compose.onNodeWithText("28 to Daly City BART").assertExists()
        compose.onNodeWithText("Bus · Muni · 3 stops · 11 min").assertExists()
        compose.onNodeWithText("Red-S to SFO Airport / Millbrae").assertExists()
        compose.onNodeWithText("BART · 3 stops · 21 min").assertExists()
        compose.onNodeWithText("From Embarcadero BART").assertExists() // the name the rider searched for
        compose.onNodeWithText("From 19th Ave & Sloat Blvd · Stop 13390").assertExists()
        compose.onNodeWithText("0.3 mi · 9 min").assertExists()
        compose.onNodeWithTag("leg-1-fare", useUnmergedTree = true).assertTextContains("Fare: $3.00 Cash or ticket · $2.85 Clipper")
        compose.onNodeWithTag("leg-3-fare", useUnmergedTree = true).assertTextContains("Fare: $5.20")
        compose.onNodeWithTag("leg-5-fare", useUnmergedTree = true).assertTextContains("Fare: $4.00")
        compose.onAllNodesWithTag("leg-0-fare", useUnmergedTree = true).assertCountEquals(0)
        compose.onNodeWithText("Arrive at 1825 South Grant Street").assertExists()
        compose.onNodeWithTag("fareDisclaimer")
            .assertTextContains("Regular adult single-ride fares. Passes and discounts are not included.")

        // The map got the seven legs, the stops and the Bay Wheels docks.
        val map = container.map
        assertEquals(7, map.content!!.lines.size)
        assertEquals(MapStop.Kind.ORIGIN, map.content!!.stops.first().kind)
        assertEquals(3, map.docks.size)
        assertEquals("http://10.0.2.2:7070/styles/bicycle/{z}/{x}/{y}@2x.png", map.tileUrlTemplate)
    }

    @Test
    fun `change this part offers exactly what the web UI offers`() {
        choosePlaces()
        search()
        compose.onNodeWithTag("itinerary-0").performClick()

        // First leg, a walk: no "walk this part", no "to here".
        compose.onNodeWithTag("leg-0-change").performScrollTo().performClick()
        compose.onNodeWithText("Bike this part instead").assertIsDisplayed()
        compose.onNodeWithText("Drive this part instead").assertIsDisplayed()
        compose.onAllNodesWithText("Walk this part instead").assertCountEquals(0)
        compose.onAllNodesWithText("Drive to here").assertCountEquals(0)
        compose.onAllNodesWithText("Bike to here").assertCountEquals(0)
        compose.onNodeWithText("Bike this part instead").performClick()
        // That re-planned; go back to the original and open the trip again.
        compose.onNodeWithText("Back to original").performScrollTo().performClick()
        compose.onNodeWithTag("itinerary-0").performClick()

        // A bus leg in the middle: all five.
        compose.onNodeWithTag("leg-1-change").performScrollTo().performClick()
        for (title in listOf("Bike this part instead", "Drive this part instead", "Walk this part instead", "Drive to here", "Bike to here")) {
            compose.onNodeWithText(title).assertIsDisplayed()
        }
    }

    @Test
    fun `choosing drive to here sends the leg swap cursor and shows the adjusted trip`() {
        choosePlaces()
        search()
        compose.onNodeWithTag("itinerary-0").performClick()
        compose.onNodeWithTag("leg-5-change").performScrollTo().performClick()
        compose.onNodeWithText("Drive to here").performClick()
        compose.waitForIdle()

        val (first, second) = backend.planVariables
        assertNull(first["pageCursor"])
        assertEquals(first, second - "pageCursor")
        val cursor = second.string("pageCursor")!!
        assertTrue(cursor.startsWith("legswap:"))
        assertFalse(cursor.endsWith("="))
        assertEquals(
            LegSwap(
                a = LegSwap.SwapPlace("Embarcadero BART", 37.79281, -122.39685),
                b = LegSwap.SwapPlace("Millbrae Caltrain Station Southbound", 37.5998, -122.38683, stop = "1:70062"),
                mode = LegSwap.Mode.CAR,
            ),
            LegSwap.parse(cursor),
        )

        compose.onNodeWithText("Trips").assertIsDisplayed()
        compose.onNodeWithText("Adjusted trip: drive from Embarcadero BART to Millbrae Caltrain Station Southbound.").assertIsDisplayed()
        compose.onNodeWithText("45 min").assertIsDisplayed()
        compose.onAllNodesWithContentDescription("Drive").assertCountEquals(2)
        compose.onNodeWithText("$4.00").assertExists()
        compose.onNodeWithText("$2.25 · Clipper $2.05").assertExists()

        // The banner is on the detail of an adjusted trip too.
        compose.onNodeWithTag("itinerary-0").performClick()
        compose.onNodeWithTag("legSwapBanner").assertExists()
        compose.onNodeWithText("Drive to Millbrae Caltrain Station Southbound").assertExists()

        compose.onNodeWithText("Back to original").performScrollTo().performClick()
        compose.onAllNodesWithTag("legSwapBanner").assertCountEquals(0)
        compose.onNodeWithText("1 h 29 min").assertIsDisplayed()
        assertEquals(2, backend.planVariables.size) // no new request
    }

    @Test
    fun `switching Muni off changes the request and the result`() {
        choosePlaces()
        compose.onNodeWithTag("optionsButton").performScrollTo().performClick()
        compose.onNodeWithTag("operator-1:SF").performScrollTo().assertIsOn().performClick().assertIsOff()
        compose.onNodeWithTag("operator-1:BA").assertIsOn()
        compose.onNodeWithContentDescription("Back").performClick()
        compose.onNodeWithTag("optionsSummary", useUnmergedTree = true).assertTextContains("Walk · all transit · without Muni")
        search()

        val variables = backend.planVariables.single()
        assertEquals("""{"agencies":"1:SF"}""", variables.getValue("banned").toString())
        compose.onAllNodesWithText("$11.15 · Clipper $10.95").assertCountEquals(2)
        compose.onAllNodesWithContentDescription("Bus 122").assertCountEquals(2)
        compose.onAllNodesWithContentDescription("Bus 28").assertCountEquals(0)
        assertEquals(setOf("1:SF"), container.settings.riderSettings.bannedOperatorIds)
    }

    @Test
    fun `own bike and e-bike change the request variables`() {
        choosePlaces()
        compose.onNodeWithTag("optionsButton").performScrollTo().performClick()
        compose.onAllNodesWithTag("bikeType-EBIKE").assertCountEquals(0)
        compose.onNodeWithTag("ownBike").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Back").performClick()
        search()

        var variables = backend.planVariables.last()
        assertEquals("BICYCLE", variables.getValue("modes").jsonArray[0].jsonObject.string("mode"))
        assertEquals("5.55", variables.string("bikeSpeed"))
        assertEquals("GREENWAYS", variables.string("optimize"))
        assertNull(variables["triangle"])
        compose.onNodeWithText("$13.50 · Clipper $13.35").assertExists()

        compose.onNodeWithContentDescription("Back").performClick()
        compose.onNodeWithTag("optionsButton").performScrollTo().performClick()
        compose.onNodeWithTag("bikeType-EBIKE").performScrollTo().performClick()
        compose.onNodeWithText("15.5 mph").assertExists()
        compose.onNodeWithContentDescription("Back").performClick()
        compose.onNodeWithTag("optionsSummary", useUnmergedTree = true).assertTextContains("Own e-bike · all transit")
        search()

        variables = backend.planVariables.last()
        assertEquals("6.94", variables.string("bikeSpeed"))
        assertEquals("TRIANGLE", variables.string("optimize"))
        assertEquals("""{"safetyFactor":0.5,"slopeFactor":0.1,"timeFactor":0.4}""", variables.getValue("triangle").toString())
    }

    @Test
    fun `Bay Wheels and transit modes change the request`() {
        choosePlaces()
        compose.onNodeWithTag("optionsButton").performScrollTo().performClick()
        compose.onNodeWithTag("bayWheels").performScrollTo().performClick()
        compose.onNodeWithTag("mode-CABLE_CAR").performScrollTo().performClick()
        compose.onNodeWithTag("mode-FERRY").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Back").performClick()
        search()

        val variables = backend.planVariables.single()
        assertEquals(
            """[{"mode":"BICYCLE","qualifier":"RENT"},{"mode":"WALK"},{"mode":"BUS"},{"mode":"TRAM"},{"mode":"RAIL"},{"mode":"SUBWAY"}]""",
            variables.getValue("modes").toString(),
        )
        assertEquals("""["lyft_bay"]""", variables.getValue("allowedVehicleRentalNetworks").toString())
        // The Bay Wheels trip of the sample has no fare, the transit one has a free transfer.
        compose.onAllNodesWithContentDescription("Bay Wheels").assertCountEquals(1)
        compose.onNodeWithText("$3.00 · Clipper $2.85").assertExists()
        compose.onNodeWithTag("itinerary-1").performClick()
        compose.onNodeWithText("Free transfer from Muni within 120 min").assertExists()
        compose.onNodeWithText("N to Caltrain/Ballpark").assertExists()
    }

    @Test
    fun `leave at and arrive by`() {
        choosePlaces()
        compose.onAllNodesWithTag("pickTime").assertCountEquals(0)
        compose.onNodeWithTag("time-ARRIVE_BY").performScrollTo().performClick()
        compose.onNodeWithTag("pickDate").assertTextContains("Thu, Dec 3")
        compose.onNodeWithTag("pickTime").assertTextContains("8:30 AM")
        search()
        assertEquals("true", backend.planVariables.last().string("arriveBy"))
        assertEquals("08:30:00", backend.planVariables.last().string("time"))
    }

    @Test
    fun `swap and current location`() {
        choosePlaces()
        compose.onNodeWithTag("swapPlaces").performClick()
        compose.onNodeWithTag("originField").assertTextContains("1825 South Grant Street")
        compose.onNodeWithTag("destinationField").assertTextContains("Embarcadero BART")

        compose.onNodeWithTag("currentLocation").performClick()
        compose.onNodeWithTag("originField").assertTextContains("Current location")
        search()
        assertEquals("Current location::37.7605,-122.4009", backend.planVariables.single().string("fromPlace"))
    }

    @Test
    fun `an unreachable backend shows an explanation and try again works`() {
        choosePlaces()
        backend.unreachable = true
        search()
        compose.onNodeWithTag("error").assertTextContains("Could not reach the trip planner at http://10.0.2.2:8085.", substring = true)
        backend.unreachable = false
        compose.onNodeWithText("Try again").performClick()
        compose.onNodeWithTag("itinerary-0").assertExists()
    }

    @Test
    fun `backend addresses can be changed and are checked`() {
        compose.onNodeWithContentDescription("Settings").performClick()
        compose.onNodeWithTag("backend-trip").assertTextContains("http://10.0.2.2:8085")
        compose.onNodeWithTag("backend-trip").performTextReplacement("http://example.com:8085")
        compose.onNodeWithText("Use https:// for servers that are not on your local network.").assertExists()
        compose.onNodeWithTag("backend-save").performScrollTo().assertIsNotEnabled()

        compose.onNodeWithTag("backend-trip").performTextReplacement("http://192.168.1.20:8085")
        compose.onNodeWithTag("backend-save").performScrollTo().assertIsEnabled().performClick()
        compose.onNodeWithTag("backend-saved").assertExists()
        assertEquals("http://192.168.1.20:8085", container.settings.backendConfig.tripPlanningBaseUrl)

        compose.onNodeWithTag("backend-trip").performTextReplacement("https://example.org")
        compose.onNodeWithTag("backend-local").performScrollTo().performClick()
        compose.onNodeWithTag("backend-trip").assertTextContains("http://10.0.2.2:8085")
        compose.onNodeWithTag("backend-geocoder").assertTextContains("http://10.0.2.2:4000")
        compose.onNodeWithTag("backend-tiles").assertTextContains("http://10.0.2.2:7070")
        compose.onNodeWithTag("backend-defaults").performScrollTo().performClick()
        compose.onNodeWithTag("backend-trip").assertTextContains(TEST_BACKEND.tripPlanningBaseUrl)
    }

    @Test
    fun `units switch changes distances`() {
        choosePlaces()
        compose.onNodeWithTag("optionsButton").performScrollTo().performClick()
        compose.onNodeWithTag("units-METRIC").performScrollTo().performClick()
        compose.onNodeWithContentDescription("Back").performClick()
        search()
        compose.onNodeWithTag("itinerary-0").performClick()
        compose.onNodeWithText("450 m · 9 min").assertExists()
    }
}
