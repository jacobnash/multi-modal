package org.baytrip.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.baytrip.core.BackendConfig
import org.baytrip.core.BikeType
import org.baytrip.core.LatLon
import org.baytrip.core.LegSwap
import org.baytrip.core.LegSwapOption
import org.baytrip.core.TransitMode
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The view model against the fake backend; plain JVM, no Android. */
@OptIn(ExperimentalCoroutinesApi::class)
class TripViewModelTest {
    private val container = TestContainer()
    private val backend get() = container.backend
    private lateinit var viewModel: TripViewModel
    private val state get() = viewModel.state.value

    @Before
    fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        viewModel = TripViewModel(container)
    }

    @After
    fun tearDown() = Dispatchers.resetMain()

    private fun choosePlaces() {
        viewModel.onPlaceTextChanged(PlaceField.ORIGIN, "Embarcadero")
        viewModel.onSuggestionChosen(state.suggestions[0])
        viewModel.onPlaceTextChanged(PlaceField.DESTINATION, "1825 s grant")
        viewModel.onSuggestionChosen(state.suggestions[0])
    }

    @Test
    fun `typing asks the geocoder and choosing a suggestion fills the field`() {
        assertFalse(state.canSearch)
        viewModel.onPlaceTextChanged(PlaceField.ORIGIN, "Embarcadero")
        assertEquals(PlaceField.ORIGIN, state.activeField)
        assertEquals(listOf("Embarcadero BART", "Embarcadero", "Embarcadero Center West"), state.suggestions.map { it.name })
        assertTrue(backend.geocoderUrls.single().startsWith("http://10.0.2.2:4000/v1/autocomplete?text=Embarcadero&size=8&boundary.rect.min_lat=36.9"))
        assertNull(state.origin.place)

        viewModel.onSuggestionChosen(state.suggestions[0])
        assertEquals("Embarcadero BART", state.origin.text)
        assertEquals(37.79281, state.origin.place!!.lat, 0.0)
        assertTrue(state.suggestions.isEmpty())
        assertNull(state.activeField)

        // The second field's search is focused on the first place.
        viewModel.onPlaceTextChanged(PlaceField.DESTINATION, "1825 s grant")
        assertTrue("focus.point.lat=37.79281&focus.point.lon=-122.39685" in backend.geocoderUrls.last())
        assertTrue("text=1825%20s%20grant" in backend.geocoderUrls.last())
        viewModel.onSuggestionChosen(state.suggestions[0])
        assertEquals("1825 South Grant Street", state.destination.place!!.name)
        assertTrue(state.canSearch)

        // Editing the text again forgets the chosen place.
        viewModel.onPlaceTextChanged(PlaceField.DESTINATION, "1825 s gran")
        assertNull(state.destination.place)
        viewModel.onPlaceTextChanged(PlaceField.DESTINATION, "")
        assertTrue(state.suggestions.isEmpty())
    }

    @Test
    fun `swap exchanges start and destination`() {
        choosePlaces()
        viewModel.swapPlaces()
        assertEquals("1825 South Grant Street", state.origin.text)
        assertEquals("Embarcadero BART", state.destination.place!!.name)
    }

    @Test
    fun `current location becomes the start`() {
        viewModel.useCurrentLocation()
        assertTrue(state.origin.isCurrentLocation)
        assertEquals("Current location", state.origin.place!!.name)
        assertEquals(37.7605, state.origin.place!!.lat, 0.0)

        container.location.position = null
        viewModel.onPlaceTextChanged(PlaceField.ORIGIN, "")
        viewModel.useCurrentLocation()
        assertNull(state.origin.place)
        assertTrue(state.message!!.startsWith("Your location could not be found"))

        container.location.position = LatLon(34.05, -118.24) // Los Angeles
        viewModel.useCurrentLocation()
        assertNull(state.origin.place)
        assertTrue(state.message!!.startsWith("You are outside the area"))
    }

    @Test
    fun `search sends the documented request and shows the trips`() {
        choosePlaces()
        viewModel.search()

        val variables = backend.planVariables.single()
        assertEquals("Embarcadero BART::37.79281,-122.39685", variables.string("fromPlace"))
        assertEquals("1825 South Grant Street::37.553964,-122.30018", variables.string("toPlace"))
        assertEquals("2026-12-03", variables.string("date"))
        assertEquals("08:30:00", variables.string("time"))
        assertEquals("false", variables.string("arriveBy"))
        assertEquals("5", variables.string("numItineraries"))
        assertEquals(
            listOf("WALK", "BUS", "TRAM", "RAIL", "SUBWAY", "FERRY", "CABLE_CAR"),
            variables.getValue("modes").jsonArray.map { it.jsonObject.string("mode") },
        )
        assertEquals(
            setOf("fromPlace", "toPlace", "date", "time", "arriveBy", "numItineraries", "modes"),
            variables.keys,
        )
        assertEquals(Screen.RESULTS, state.screen)
        assertEquals(2, state.itineraries.size)
    }

    @Test
    fun `arrive by and leave at use the chosen time`() {
        choosePlaces()
        viewModel.setTimeMode(TimeMode.ARRIVE_BY)
        viewModel.setChosenTime(PlannerClock.combine(PlannerClock.dayAsUtcMillis(Samples.TIME_MILLIS), 17, 5))
        viewModel.search()
        assertEquals("17:05:00", backend.planVariables.last().string("time"))
        assertEquals("2026-12-03", backend.planVariables.last().string("date"))
        assertEquals("true", backend.planVariables.last().string("arriveBy"))

        viewModel.setTimeMode(TimeMode.LEAVE_AT)
        viewModel.search()
        assertEquals("17:05:00", backend.planVariables.last().string("time"))
        assertEquals("false", backend.planVariables.last().string("arriveBy"))
    }

    @Test
    fun `switching an operator off bans it`() {
        choosePlaces()
        viewModel.updateSettings { it.withOperator("1:SF", enabled = false) }
        viewModel.search()
        assertEquals("""{"agencies":"1:SF"}""", backend.planVariables.last().getValue("banned").toString())
        assertEquals(setOf("1:SF"), container.settings.riderSettings.bannedOperatorIds)

        viewModel.updateSettings { it.withOperator("1:BA", enabled = false) }
        viewModel.search()
        assertEquals("""{"agencies":"1:BA,1:SF"}""", backend.planVariables.last().getValue("banned").toString())

        viewModel.updateSettings { it.withOperator("1:SF", enabled = true).withOperator("1:BA", enabled = true) }
        viewModel.search()
        assertFalse("banned" in backend.planVariables.last())
    }

    @Test
    fun `bike type changes speed and routing preference`() {
        choosePlaces()
        viewModel.updateSettings { it.copy(ownBike = true) }
        viewModel.search()
        var v = backend.planVariables.last()
        assertEquals("BICYCLE", v.getValue("modes").jsonArray[0].jsonObject.string("mode"))
        assertEquals("5.55", v.string("bikeSpeed"))
        assertEquals("GREENWAYS", v.string("optimize"))
        assertFalse("triangle" in v)

        viewModel.updateSettings { it.withBikeType(BikeType.EBIKE) }
        viewModel.search()
        v = backend.planVariables.last()
        assertEquals("6.94", v.string("bikeSpeed"))
        assertEquals("TRIANGLE", v.string("optimize"))
        assertEquals("""{"safetyFactor":0.5,"slopeFactor":0.1,"timeFactor":0.4}""", v.getValue("triangle").toString())

        viewModel.updateSettings { it.copy(ownBike = false, bayWheels = true, transitModes = setOf(TransitMode.SUBWAY)) }
        viewModel.search()
        v = backend.planVariables.last()
        assertEquals("""[{"mode":"BICYCLE","qualifier":"RENT"},{"mode":"WALK"},{"mode":"SUBWAY"}]""", v.getValue("modes").toString())
        assertEquals("""["lyft_bay"]""", v.getValue("allowedVehicleRentalNetworks").toString())
        assertFalse("bikeSpeed" in v)
    }

    @Test
    fun `leg swap re-plans the same trip with the cursor and can be undone`() {
        choosePlaces()
        container.now = Samples.TIME_MILLIS
        viewModel.search()
        val original = state.itineraries
        viewModel.openItinerary(0)
        assertEquals(Screen.DETAIL, state.screen)

        container.now += 10 * 60_000 // the rider looked at the trip for ten minutes
        val query = state.query!!
        val option = LegSwap.options(5, state.selected!!, query.origin, query.destination)
            .single { it.kind == LegSwapOption.Kind.DRIVE_TO_HERE }
        viewModel.applyLegSwap(option.swap)

        val (first, second) = backend.planVariables
        assertEquals(first, second - "pageCursor")
        val sent = LegSwap.parse(second.string("pageCursor"))!!
        assertEquals(LegSwap.Mode.CAR, sent.mode)
        assertEquals(LegSwap.SwapPlace("Embarcadero BART", 37.79281, -122.39685), sent.a)
        assertEquals("Millbrae Caltrain Station Southbound", sent.b.name)
        assertEquals("1:70062", sent.b.stop)
        assertTrue(second.string("pageCursor")!!.startsWith("legswap:"))

        assertEquals(Screen.RESULTS, state.screen)
        assertEquals("Adjusted trip: drive from Embarcadero BART to Millbrae Caltrain Station Southbound.", state.legSwap!!.bannerText)
        assertEquals("CAR", state.itineraries[0].legs[0].mode)

        viewModel.backToOriginal()
        assertNull(state.legSwap)
        assertEquals(original, state.itineraries)
        assertEquals(2, backend.planVariables.size)
    }

    @Test
    fun `a rejected leg swap shows the server's message and the way back`() {
        choosePlaces()
        viewModel.search()
        val original = state.itineraries
        backend.rejectLegSwap = true
        val query = state.query!!
        viewModel.applyLegSwap(LegSwap.options(1, original[0], query.origin, query.destination)[0].swap)
        assertEquals(ResultsState.Failed("invalid legswap cursor"), state.results)
        assertNotNull(state.legSwap)
        viewModel.backToOriginal()
        assertEquals(original, state.itineraries)
    }

    @Test
    fun `an unreachable backend is explained`() {
        choosePlaces()
        backend.unreachable = true
        viewModel.search()
        val failed = state.results as ResultsState.Failed
        assertTrue(failed.message.startsWith("Could not reach the trip planner at http://10.0.2.2:8085."))
        backend.unreachable = false
        viewModel.retry()
        assertEquals(2, state.itineraries.size)
    }

    @Test
    fun `search without places asks for them`() {
        viewModel.search()
        assertEquals("Choose a start from the suggestions.", state.message)
        assertTrue(backend.planVariables.isEmpty())
    }

    @Test
    fun `backend addresses are validated, stored and used`() {
        assertFalse(viewModel.saveBackend(BackendConfig("http://example.com:8085", "http://10.0.2.2:4000", "http://10.0.2.2:7070")))
        assertEquals(TEST_BACKEND, container.settings.backendConfig)

        assertTrue(viewModel.saveBackend(BackendConfig(" http://192.168.1.20:8085/ ", "http://192.168.1.20:4000", "https://tiles.example.org")))
        assertEquals("http://192.168.1.20:8085", state.backend.tripPlanningBaseUrl)
        assertEquals(state.backend, container.settings.backendConfig)
        choosePlaces()
        viewModel.search()
        assertTrue(backend.requests.any { it.url == "http://192.168.1.20:8085/otp/routers/default/index/graphql" })
        assertTrue(backend.geocoderUrls.all { it.startsWith("http://192.168.1.20:4000/v1/") })
    }

    @Test
    fun `docks are loaded for the map, at most once a minute`() {
        viewModel.open(Screen.MAP)
        assertEquals(3, state.docks.size)
        assertEquals(4, state.docks[0].bikesAvailable)
        viewModel.back()
        viewModel.open(Screen.MAP)
        assertEquals(1, backend.requests.size)
        container.now += 61_000
        viewModel.loadDocks()
        assertEquals(2, backend.requests.size)
    }

    @Test
    fun `back stack`() {
        assertFalse(viewModel.back())
        viewModel.open(Screen.OPTIONS)
        assertEquals(Screen.OPTIONS, state.screen)
        assertTrue(viewModel.back())
        assertEquals(Screen.SEARCH, state.screen)
    }

    @Test
    fun `picked day and time are Pacific time`() {
        val day = PlannerClock.dayAsUtcMillis(Samples.TIME_MILLIS)
        assertEquals(1796256000000L, day) // 2026-12-03T00:00Z
        assertEquals(8, PlannerClock.hour(Samples.TIME_MILLIS))
        assertEquals(30, PlannerClock.minute(Samples.TIME_MILLIS))
        assertEquals(Samples.TIME_MILLIS, PlannerClock.combine(day, 8, 30))
    }
}
