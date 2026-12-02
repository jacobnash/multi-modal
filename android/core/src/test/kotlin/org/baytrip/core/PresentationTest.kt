package org.baytrip.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PresentationTest {
    private val itinerary = Fixtures.plan(Fixtures.WALK_TRANSIT).itineraries[0]
    private val legs = itinerary.legs

    @Test
    fun `mode labels are those of the web UI`() {
        assertEquals(
            listOf("Bus", "Light rail & streetcar", "Train", "BART", "Ferry", "Cable car"),
            TransitMode.entries.map { it.label },
        )
        assertEquals("Walk", LegPresentation(legs[0]).modeLabel)
        assertEquals("Bus", LegPresentation(legs[1]).modeLabel)
        assertEquals("BART", LegPresentation(legs[3]).modeLabel)
        assertEquals("Train", LegPresentation(legs[5]).modeLabel)
        val bayWheels = Fixtures.plan(Fixtures.BIKESHARE).itineraries
        assertEquals("Bay Wheels", LegPresentation(bayWheels[0].legs[1]).modeLabel)
        assertEquals("Light rail & streetcar", LegPresentation(bayWheels[1].legs.last { it.isTransit }).modeLabel)
        assertEquals("Drive", LegPresentation(Fixtures.plan(Fixtures.LEG_SWAP).itineraries[0].legs[0]).modeLabel)
        assertEquals("Bike", LegPresentation(Fixtures.plan(Fixtures.EBIKE_ONLY).itineraries[0].legs[0]).modeLabel)
        assertEquals("Gondola", LegPresentation(legs[1].copy(mode = "GONDOLA", transitLeg = false)).modeLabel)
    }

    @Test
    fun `operator short names come from the operator list`() {
        assertEquals("Muni", LegPresentation(legs[1]).operatorName(Fixtures.OPERATORS))
        assertEquals("BART", LegPresentation(legs[3]).operatorName(Fixtures.OPERATORS))
        assertEquals("Caltrain", LegPresentation(legs[5]).operatorName(Fixtures.OPERATORS))
        assertEquals(legs[3].route!!.agency!!.name, LegPresentation(legs[3]).operatorName(emptyList()))
        assertNull(LegPresentation(legs[0]).operatorName(Fixtures.OPERATORS))
    }

    @Test
    fun `route badges`() {
        val bus = LegPresentation(legs[1])
        assertEquals("28", bus.routeName)
        assertEquals("28", bus.badgeText)
        assertEquals(0x005B95, bus.color)
        val bart = LegPresentation(legs[3])
        assertEquals("Red-S", bart.badgeText)
        assertEquals(0xFF0000, bart.color)
        val caltrain = LegPresentation(legs[5])
        assertEquals(0xDCDDDE, caltrain.color)
        // a light line colour needs dark text, whatever else the feed says
        assertTrue(RouteColors.luminance(caltrain.textColor) < 0.5)
        assertNull(LegPresentation(legs[0]).routeName)
        assertEquals("Walk", LegPresentation(legs[0]).badgeText)
        // SamTrans 122 has no colour in the feed
        val samTrans = Fixtures.plan(Fixtures.WITHOUT_MUNI).itineraries[0].legs[1]
        assertNull(samTrans.route!!.color)
        assertEquals(RouteColors.defaultFor(LegKind.BUS), LegPresentation(samTrans).color)
        assertEquals(RouteColors.WHITE, LegPresentation(samTrans).textColor)
    }

    @Test
    fun `colour parsing`() {
        assertEquals(0x005B95, RouteColors.parseHex("005B95"))
        assertEquals(0xDCDDDE, RouteColors.parseHex("#dcddde"))
        assertNull(RouteColors.parseHex(null))
        assertNull(RouteColors.parseHex(""))
        assertNull(RouteColors.parseHex("12345"))
        assertNull(RouteColors.parseHex("GGGGGG"))
        assertNull(RouteColors.parseHex("-12345"))
        assertEquals("#005B95", RouteColors.toHex(0x005B95))
    }

    @Test
    fun `titles and subtitles`() {
        assertEquals("Walk to 19th Ave & Sloat Blvd", LegPresentation(legs[0]).title())
        assertEquals("28 to Daly City BART", LegPresentation(legs[1]).title())
        assertEquals("Red-S to SFO Airport / Millbrae", LegPresentation(legs[3]).title())
        assertEquals("0.3 mi · 9 min", LegPresentation(legs[0]).subtitle(Fixtures.OPERATORS, DistanceUnits.IMPERIAL))
        assertEquals("450 m · 9 min", LegPresentation(legs[0]).subtitle(Fixtures.OPERATORS, DistanceUnits.METRIC))
        assertEquals("Bus · Muni · 3 stops · 11 min", LegPresentation(legs[1]).subtitle(Fixtures.OPERATORS, DistanceUnits.IMPERIAL))
        // "BART" is both the mode's and the operator's name: said once
        assertEquals("BART · 3 stops · 21 min", LegPresentation(legs[3]).subtitle(Fixtures.OPERATORS, DistanceUnits.IMPERIAL))
        val ride = Fixtures.plan(Fixtures.BIKESHARE).itineraries[0].legs[1]
        assertEquals("Ride Bay Wheels to Ferry Plaza", LegPresentation(ride).title())
        assertEquals("Drive to Millbrae", LegPresentation(Fixtures.plan(Fixtures.LEG_SWAP).itineraries[0].legs[0]).title("Millbrae"))
    }

    @Test
    fun `places`() {
        val ride = Fixtures.plan(Fixtures.BIKESHARE).itineraries[0].legs[1]
        assertEquals("Ferry Plaza", PlacePresentation.name(ride.to))
        assertEquals("7 bikes · 11 free docks", PlacePresentation.detail(ride.from))
        assertEquals("Stop 13390", PlacePresentation.detail(legs[1].from))
        assertEquals("Platform 2", PlacePresentation.detail(legs[1].from.copy(stop = Stop("1:1", "1", "2"))))
        assertNull(PlacePresentation.detail(legs[0].from))
        assertEquals("Place", PlacePresentation.name(Place(null, 0.0, 0.0)))
    }

    @Test
    fun `live data`() {
        val scheduled = LegPresentation(legs[1])
        assertNull(scheduled.liveDepartureStatus)
        assertFalse(scheduled.isDelayed)
        assertFalse(ItineraryPresentation(itinerary).hasLiveData)

        val late = legs[1].copy(realTime = true, departureDelay = 498.0)
        assertEquals("8 min late", LegPresentation(late).liveDepartureStatus)
        assertTrue(LegPresentation(late).isDelayed)
        val onTime = legs[1].copy(realTime = true, departureDelay = 0.0)
        assertEquals("on time", LegPresentation(onTime).liveDepartureStatus)
        assertFalse(LegPresentation(onTime).isDelayed)
        assertTrue(ItineraryPresentation(itinerary.copy(legs = listOf(late))).hasLiveData)
    }

    @Test
    fun `itinerary summary`() {
        val p = ItineraryPresentation(itinerary)
        assertEquals("8:40 AM – 10:09 AM", p.timeRange)
        assertEquals("1 h 29 min", p.duration)
        assertEquals(2, p.transferCount)
        assertEquals("Walk 1.1 mi · 2 transfers", p.summary(DistanceUnits.IMPERIAL))
        assertEquals("Leaves 19th Ave & Sloat Blvd at 8:49 AM", p.firstDeparture)
        assertEquals(itinerary.legs.size, p.stripLegs.size)
        // a walk of a few seconds between two rides is left out of the strip
        val short = itinerary.copy(legs = itinerary.legs.mapIndexed { i, leg -> if (i == 2) leg.copy(duration = 20.0) else leg })
        assertEquals(itinerary.legs.size - 1, ItineraryPresentation(short).stripLegs.size)

        val drive = ItineraryPresentation(Fixtures.plan(Fixtures.LEG_SWAP).itineraries[0])
        assertEquals("45 min", drive.duration)
        assertTrue(drive.summary(DistanceUnits.IMPERIAL).startsWith("Walk "))
        assertTrue("Drive 13.6 mi" in drive.summary(DistanceUnits.IMPERIAL))
        assertNull(ItineraryPresentation(Fixtures.plan(Fixtures.EBIKE_ONLY).itineraries[0]).firstDeparture)
    }

    @Test
    fun `empty result messages`() {
        assertTrue(Plan().emptyResultMessage.startsWith("No trips found"))
        assertTrue("outside the area" in Plan(listOf(RoutingError("OUTSIDE_BOUNDS", "x"))).emptyResultMessage)
        assertEquals("Something else", Plan(listOf(RoutingError("NEW_CODE", "Something else"))).emptyResultMessage)
    }
}
