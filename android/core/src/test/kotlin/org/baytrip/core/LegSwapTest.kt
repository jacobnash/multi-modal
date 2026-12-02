package org.baytrip.core

import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

class LegSwapTest {
    private val request = Fixtures.json(Fixtures.LEG_SWAP).getValue("request").jsonObject
    private val sampleCursor = (request.getValue("variables").jsonObject.getValue("pageCursor") as JsonPrimitive).content
    private val sampleDecoded = request.getValue("decodedLegSwap").jsonObject
    private val itinerary = Fixtures.plan(Fixtures.WALK_TRANSIT).itineraries[0]

    private val driveToMillbrae = LegSwap(
        a = LegSwap.SwapPlace("Stern Grove", 37.7362, -122.4788),
        b = LegSwap.SwapPlace("Millbrae Caltrain Station Southbound", 37.600271, -122.386702, stop = "1:70062"),
        mode = LegSwap.Mode.CAR,
    )

    @Test
    fun `payload is the documented JSON`() {
        assertEquals(sampleDecoded, driveToMillbrae.toJson())
        // a place without a stop has no "stop" key at all
        assertFalse("stop" in driveToMillbrae.toJson().getValue("a").jsonObject)
    }

    @Test
    fun `cursor is the prefix plus URL-safe base64 without padding`() {
        val cursor = driveToMillbrae.pageCursor
        assertTrue(cursor.startsWith("legswap:"))
        val payload = cursor.removePrefix("legswap:")
        assertTrue(payload.all { it.isLetterOrDigit() || it == '-' || it == '_' })
        assertFalse(payload.endsWith("="))
        val json = BackendJson.parseToJsonElement(String(Base64.getUrlDecoder().decode(payload), Charsets.UTF_8))
        assertEquals(sampleDecoded, json)
    }

    @Test
    fun `sample cursor decodes to the same swap`() {
        assertEquals(driveToMillbrae, LegSwap.parse(sampleCursor))
        assertEquals(driveToMillbrae, LegSwap.parse(driveToMillbrae.pageCursor))
    }

    @Test
    fun `characters outside ASCII and the base64 alphabet survive`() {
        // "?>?>" style content makes standard base64 produce + and /
        val swap = LegSwap(
            LegSwap.SwapPlace("Café ü ??>>~~ 日本", 37.5, -122.5),
            LegSwap.SwapPlace("B", 37.6, -122.4, "1:X"),
            LegSwap.Mode.BICYCLE,
        )
        val payload = swap.pageCursor.removePrefix("legswap:")
        assertFalse('+' in payload || '/' in payload || '=' in payload)
        assertEquals(swap, LegSwap.parse(swap.pageCursor))
    }

    @Test
    fun `invalid cursors are rejected`() {
        assertNull(LegSwap.parse(null))
        assertNull(LegSwap.parse("abc"))
        assertNull(LegSwap.parse("legswap:!!!"))
        assertNull(LegSwap.parse("legswap:" + Base64.getUrlEncoder().encodeToString("{\"a\":1}".toByteArray())))
    }

    @Test
    fun `drive to here on the Caltrain leg gives the documented sample`() {
        // Leg 5 is Caltrain from Millbrae; "Drive to here" is the swap of the sample.
        val options = LegSwap.options(5, itinerary, Fixtures.STERN_GROVE, Fixtures.SAN_MATEO)
        val driveToHere = options.single { it.kind == LegSwapOption.Kind.DRIVE_TO_HERE }
        // The sample was captured against a slightly different position of the same platform.
        val swap = driveToHere.swap
        assertEquals(driveToMillbrae.a, swap.a)
        assertEquals(driveToMillbrae.b.name, swap.b.name)
        assertEquals(driveToMillbrae.b.stop, swap.b.stop)
        assertEquals(driveToMillbrae.b.lat, swap.b.lat, 0.001)
        assertEquals(driveToMillbrae.b.lon, swap.b.lon, 0.001)
        assertEquals(LegSwap.Mode.CAR, swap.mode)
        assertEquals(sampleDecoded.keys, swap.toJson().keys)
        assertEquals(sampleDecoded.getValue("b").jsonObject.keys, swap.toJson().getValue("b").jsonObject.keys)
        assertEquals("Adjusted trip: drive from Stern Grove to Millbrae Caltrain Station Southbound.", driveToHere.swap.bannerText)
    }

    @Test
    fun `menu offers what the web UI offers`() {
        // First leg is a walk: no "walk this", no "to here".
        assertEquals(
            listOf("Bike this part instead", "Drive this part instead"),
            LegSwap.options(0, itinerary, Fixtures.STERN_GROVE, Fixtures.SAN_MATEO).map { it.title },
        )
        // A transit leg in the middle: all five.
        assertEquals(
            listOf("Bike this part instead", "Drive this part instead", "Walk this part instead", "Drive to here", "Bike to here"),
            LegSwap.options(1, itinerary, Fixtures.STERN_GROVE, Fixtures.SAN_MATEO).map { it.title },
        )
        // A walk in the middle.
        assertEquals(
            listOf("Bike this part instead", "Drive this part instead", "Drive to here", "Bike to here"),
            LegSwap.options(2, itinerary, Fixtures.STERN_GROVE, Fixtures.SAN_MATEO).map { it.title },
        )
        assertEquals(emptyList<LegSwapOption>(), LegSwap.options(99, itinerary, Fixtures.STERN_GROVE, Fixtures.SAN_MATEO))

        val bikeLeg = Fixtures.plan(Fixtures.BIKE_TRANSIT).itineraries[0]
        assertEquals(
            listOf("Drive this part instead", "Walk this part instead"),
            LegSwap.options(0, bikeLeg, Fixtures.STERN_GROVE, Fixtures.SAN_MATEO).map { it.title },
        )
    }

    @Test
    fun `do this leg differently goes from the leg's start to its end, with stop ids`() {
        val bikeTheBus = LegSwap.options(1, itinerary, Fixtures.STERN_GROVE, Fixtures.SAN_MATEO)
            .single { it.kind == LegSwapOption.Kind.BIKE_THIS }.swap
        assertEquals(LegSwap.SwapPlace("19th Ave & Sloat Blvd", 37.73456, -122.4752, "1:13390"), bikeTheBus.a)
        assertEquals("Daly City BART Stop D4", bikeTheBus.b.name)
        assertEquals("1:17925", bikeTheBus.b.stop)
        assertEquals(LegSwap.Mode.BICYCLE, bikeTheBus.mode)
        assertEquals("Adjusted trip: bike from 19th Ave & Sloat Blvd to Daly City BART Stop D4.", bikeTheBus.bannerText)
    }

    @Test
    fun `ends of the trip keep the names the rider searched for`() {
        val origin = Fixtures.STERN_GROVE.copy(name = "Home")
        val destination = Fixtures.SAN_MATEO.copy(name = "Work")
        val first = LegSwap.options(0, itinerary, origin, destination).first().swap
        assertEquals("Home", first.a.name)
        assertNull(first.a.stop)
        val last = LegSwap.options(itinerary.legs.lastIndex, itinerary, origin, destination).first().swap
        assertEquals("Work", last.b.name)
        assertEquals("Hayward Park Caltrain Station Southbound", last.a.name)
        val toHere = LegSwap.options(3, itinerary, origin, destination).single { it.kind == LegSwapOption.Kind.BIKE_TO_HERE }.swap
        assertEquals(LegSwap.SwapPlace("Home", 37.7362, -122.4788), toHere.a)
        assertEquals(LegSwap.SwapPlace("Daly City", itinerary.legs[3].from.lat, itinerary.legs[3].from.lon, "1:901901"), toHere.b)
    }
}
