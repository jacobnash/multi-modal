package org.baytrip.core

import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The request variables must be exactly those of the captured samples. */
class PlanRequestTest {
    private val leaveAt = TripTime.LeaveAt(Fixtures.SAMPLE_TIME_MILLIS)

    private fun variables(
        settings: RiderSettings,
        origin: TripPlace = Fixtures.STERN_GROVE,
        destination: TripPlace = Fixtures.SAN_MATEO,
        legSwap: LegSwap? = null,
    ): JsonObject = PlanRequest.variables(
        origin, destination, leaveAt, settings, Fixtures.OPERATORS, numItineraries = 3, legSwap = legSwap,
    ).toJson()

    @Test
    fun `walk and transit`() {
        assertEquals(Fixtures.requestVariables(Fixtures.WALK_TRANSIT), variables(RiderSettings()))
    }

    @Test
    fun `own regular bike and transit`() {
        assertEquals(Fixtures.requestVariables(Fixtures.BIKE_TRANSIT), variables(RiderSettings(ownBike = true)))
    }

    @Test
    fun `e-bike only`() {
        val settings = RiderSettings(ownBike = true, transitModes = emptySet()).withBikeType(BikeType.EBIKE)
        assertEquals(6.94, settings.bikeSpeed, 0.0)
        assertEquals(Fixtures.requestVariables(Fixtures.EBIKE_ONLY), variables(settings))
    }

    @Test
    fun `Bay Wheels and transit`() {
        assertEquals(
            Fixtures.requestVariables(Fixtures.BIKESHARE),
            variables(RiderSettings(bayWheels = true), Fixtures.POTRERO_HILL, Fixtures.FERRY_BUILDING),
        )
    }

    @Test
    fun `without Muni`() {
        val settings = RiderSettings().withOperator("1:SF", enabled = false)
        assertEquals(Fixtures.requestVariables(Fixtures.WITHOUT_MUNI), variables(settings))
    }

    @Test
    fun `leg swap adds the page cursor and nothing else`() {
        val expected = Fixtures.requestVariables(Fixtures.LEG_SWAP)
        val swap = LegSwap.parse(Fixtures.requestVariables(Fixtures.LEG_SWAP).getValue("pageCursor").toString().trim('"'))!!
        val actual = variables(RiderSettings(), legSwap = swap)
        assertEquals(expected.keys, actual.keys)
        assertEquals(expected - "pageCursor", actual - "pageCursor")
        assertEquals(swap, LegSwap.parse(actual.getValue("pageCursor").toString().trim('"')))
    }

    @Test
    fun `several banned operators keep the order of the operator list`() {
        val settings = RiderSettings(bannedOperatorIds = setOf("1:ZZ", "1:SF", "1:BA", "1:AA"))
        assertEquals("1:BA,1:SF,1:AA,1:ZZ", PlanRequest.bannedAgencies(settings, Fixtures.OPERATORS))
        assertNull(PlanRequest.bannedAgencies(RiderSettings(), Fixtures.OPERATORS))
    }

    @Test
    fun `transit modes are sent in a fixed order and only when switched on`() {
        val settings = RiderSettings(transitModes = setOf(TransitMode.CABLE_CAR, TransitMode.BUS))
        assertEquals(
            listOf(TransportModeInput("WALK"), TransportModeInput("BUS"), TransportModeInput("CABLE_CAR")),
            PlanRequest.modes(settings),
        )
        assertEquals(listOf(TransportModeInput("WALK")), PlanRequest.modes(RiderSettings(transitModes = emptySet())))
    }

    @Test
    fun `own bike wins over Bay Wheels`() {
        val v = PlanRequest.variables(
            Fixtures.STERN_GROVE, Fixtures.SAN_MATEO, leaveAt, RiderSettings(ownBike = true, bayWheels = true),
        )
        assertEquals(TransportModeInput("BICYCLE"), v.modes.first())
        assertNull(v.allowedVehicleRentalNetworks)
        assertEquals("GREENWAYS", v.optimize)
    }

    @Test
    fun `bike values are not sent without an own bike`() {
        val v = PlanRequest.variables(
            Fixtures.STERN_GROVE, Fixtures.SAN_MATEO, leaveAt, RiderSettings(bikeType = BikeType.EBIKE, bikeSpeed = 6.94),
        )
        assertNull(v.bikeSpeed)
        assertNull(v.optimize)
        assertNull(v.triangle)
    }

    @Test
    fun `leave now, leave at and arrive by`() {
        val now = PlanRequest.variables(
            Fixtures.STERN_GROVE, Fixtures.SAN_MATEO, TripTime.LeaveNow, RiderSettings(),
            nowEpochMillis = Fixtures.SAMPLE_TIME_MILLIS + 61_000,
        )
        assertEquals("2026-12-03", now.date)
        assertEquals("08:31:01", now.time)
        assertFalse(now.arriveBy)
        assertEquals(PlanRequest.DEFAULT_NUM_ITINERARIES, now.numItineraries)

        val arrive = PlanRequest.variables(
            Fixtures.STERN_GROVE, Fixtures.SAN_MATEO, TripTime.ArriveBy(Fixtures.SAMPLE_TIME_MILLIS), RiderSettings(),
        )
        assertEquals("08:30:00", arrive.time)
        assertTrue(arrive.arriveBy)
    }

    @Test
    fun `date and time are in the planner's time zone, across midnight and daylight saving`() {
        // 2026-12-04 07:59:59 UTC is still Dec 3 in California (UTC-8)
        assertEquals("2026-12-03" to "23:59:59", PlanRequest.dateAndTime(1796371199000L))
        // 2026-07-01 19:00:00 UTC is noon in summer (UTC-7)
        assertEquals("2026-07-01" to "12:00:00", PlanRequest.dateAndTime(1782932400000L))
    }

    @Test
    fun `walk options are only sent when chosen`() {
        val plain = PlanRequest.variables(Fixtures.STERN_GROVE, Fixtures.SAN_MATEO, leaveAt, RiderSettings())
        assertFalse(plain.usesWalkOptions)
        assertEquals(PlanQuery.TEXT, PlanQuery.textFor(plain))

        val chosen = PlanRequest.variables(
            Fixtures.STERN_GROVE, Fixtures.SAN_MATEO, leaveAt,
            RiderSettings(walkSpeed = 1.67, avoidWalking = true, wheelchair = true),
        )
        val json = chosen.toJson()
        assertEquals("1.67", json.getValue("walkSpeed").toString())
        assertEquals("5.0", json.getValue("walkReluctance").toString())
        assertEquals("true", json.getValue("wheelchair").toString())
        assertEquals(PlanQuery.TEXT_WITH_WALK_OPTIONS, PlanQuery.textFor(chosen))
    }

    @Test
    fun `place strings`() {
        assertEquals("Stern Grove::37.7362,-122.4788", Fixtures.STERN_GROVE.placeString)
        assertEquals("A B::37.0,-122.0", TripPlace(" A::B ", 37.0, -122.0).placeString)
        assertEquals("Place::0.00001,-122.5", TripPlace("", 0.00001, -122.5).placeString)
    }
}
