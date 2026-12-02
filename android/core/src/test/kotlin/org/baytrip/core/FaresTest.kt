package org.baytrip.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FaresTest {
    private fun itineraries(name: String) = Fixtures.plan(name).itineraries

    @Test
    fun `walk and transit costs 12_20 cash and 12_05 Clipper`() {
        for (itinerary in itineraries(Fixtures.WALK_TRANSIT)) {
            val summary = Fares.summary(itinerary)
            assertEquals(FareTotal(1220, complete = true), summary.cash)
            assertEquals(FareTotal(1205, complete = true), summary.clipper)
            assertEquals("$12.20 · Clipper $12.05", summary.text)
            assertEquals("$12.20 · Clipper $12.05", ItineraryPresentation(itinerary).fare)
        }
    }

    @Test
    fun `sums of the other samples`() {
        assertEquals(
            listOf("$12.20 · Clipper $12.05", "$13.50 · Clipper $13.35"),
            itineraries(Fixtures.BIKE_TRANSIT).map { Fares.summary(it).text },
        )
        assertEquals(
            listOf("$11.15 · Clipper $10.95", "$11.15 · Clipper $10.95"),
            itineraries(Fixtures.WITHOUT_MUNI).map { Fares.summary(it).text },
        )
        // Equal for both media: one value. Then a free shuttle plus a bus.
        assertEquals(
            listOf("$4.00", "$2.25 · Clipper $2.05"),
            itineraries(Fixtures.LEG_SWAP).map { Fares.summary(it).text },
        )
    }

    @Test
    fun `trips without transit have no fare`() {
        val ebike = itineraries(Fixtures.EBIKE_ONLY)[0]
        assertNull(Fares.total(ebike, FareMedium.CASH))
        assertNull(Fares.summary(ebike).text)
        val bayWheels = itineraries(Fixtures.BIKESHARE)[0]
        assertNull(Fares.summary(bayWheels).text)
    }

    @Test
    fun `free transfer counts as zero and is explained on the leg`() {
        val itinerary = itineraries(Fixtures.BIKESHARE)[1]
        assertEquals("$3.00 · Clipper $2.85", Fares.summary(itinerary).text)
        val (bus, tram) = itinerary.legs.filter { it.isTransit }
        assertEquals("Fare: $3.00 Cash or ticket · $2.85 Clipper", Fares.legText(bus))
        assertEquals("Free transfer from Muni within 120 min", Fares.legText(tram))
        assertEquals(LegFare(FareMedium.CLIPPER, 0, "Clipper", "free transfer from Muni within 120 min"), Fares.legFare(tram, FareMedium.CLIPPER))
    }

    @Test
    fun `per leg texts`() {
        val legs = itineraries(Fixtures.WALK_TRANSIT)[0].legs
        assertNull(Fares.legText(legs[0]))
        assertEquals("Fare: $3.00 Cash or ticket · $2.85 Clipper", Fares.legText(legs[1]))
        assertEquals("Fare: $5.20", Fares.legText(legs[3]))
        assertEquals("Fare: $4.00", Fares.legText(legs[5]))
        // A ride that costs nothing and has no reason other than "single ride"
        val shuttle = itineraries(Fixtures.LEG_SWAP)[1].legs.first { it.isTransit }
        assertEquals("Free", Fares.legText(shuttle))
    }

    @Test
    fun `a transit leg without a price makes the sum a lower bound`() {
        val itinerary = itineraries(Fixtures.WALK_TRANSIT)[0]
        val legs = itinerary.legs.toMutableList()
        legs[3] = legs[3].copy(fareProducts = emptyList()) // BART unpriced
        val summary = Fares.summary(itinerary.copy(legs = legs))
        assertEquals(FareTotal(700, complete = false), summary.cash)
        assertEquals(FareTotal(685, complete = false), summary.clipper)
        assertEquals("from $7.00 · Clipper from $6.85", summary.text)

        // Unpriced for one medium only
        legs[3] = itinerary.legs[3].copy(
            fareProducts = itinerary.legs[3].fareProducts!!.filter { it.product?.medium?.id == "clipper" },
        )
        val mixed = Fares.summary(itinerary.copy(legs = legs))
        assertEquals(FareTotal(700, complete = false), mixed.cash)
        assertEquals(FareTotal(1205, complete = true), mixed.clipper)
        assertEquals("from $7.00 · Clipper $12.05", mixed.text)
    }

    @Test
    fun `equal amounts with different completeness are both shown`() {
        val summary = FareSummary(FareTotal(300, complete = false), FareTotal(300, complete = true))
        assertEquals("from $3.00 · Clipper $3.00", summary.text)
        assertEquals("$3.00", FareSummary(FareTotal(300, true), FareTotal(300, true)).text)
        assertEquals("Clipper $3.00", FareSummary(null, FareTotal(300, true)).text)
        assertEquals("from $3.00", FareSummary(FareTotal(300, false), null).text)
        assertNull(FareSummary(null, null).text)
    }

    @Test
    fun `no transit leg at all is not complete and not priced`() {
        val walkOnly = itineraries(Fixtures.WALK_TRANSIT)[0].let { it.copy(legs = it.legs.filterNot(Leg::isTransit)) }
        assertNull(Fares.total(walkOnly, FareMedium.CASH))
    }

    @Test
    fun `amounts are converted to cents without floating point drift`() {
        val usd = Currency("USD", 2)
        assertEquals(285, Fares.cents(Money(2.85, usd)))
        assertEquals(520, Fares.cents(Money(5.2, usd)))
        assertEquals(1005, Fares.cents(Money(10.05, usd)))
        assertEquals(1, Fares.cents(Money(0.01, usd)))
        assertEquals(30, Fares.cents(Money(0.1 + 0.2, usd))) // 0.30000000000000004
        assertEquals(425, Fares.cents(Money(4.25, null)))
        assertEquals(500, Fares.cents(Money(500.0, Currency("JPY", 0))))
        // 3 × 0.1 would be 0.30000000000000004 in floating point
        val leg = itineraries(Fixtures.WALK_TRANSIT)[0].legs[1]
        val dime = leg.copy(fareProducts = listOf(FareProductUse("x", FareProduct(price = Money(0.1, usd), medium = NamedId("cash")))))
        val three = itineraries(Fixtures.WALK_TRANSIT)[0].copy(legs = listOf(dime, dime, dime))
        assertEquals(FareTotal(30, true), Fares.total(three, FareMedium.CASH))
    }

    @Test
    fun `money text`() {
        assertEquals("$0.00", Fares.money(0))
        assertEquals("$0.05", Fares.money(5))
        assertEquals("$12.20", Fares.money(1220))
        assertEquals("$1234.00", Fares.money(123400))
        assertEquals("-$2.85", Fares.money(-285))
        assertTrue(FareTotal(700, false).text.startsWith("from "))
        assertFalse(FareTotal(700, true).text.startsWith("from "))
    }

    @Test
    fun `disclaimer is the web UI's`() {
        assertEquals("Regular adult single-ride fares. Passes and discounts are not included.", Fares.DISCLAIMER)
    }
}
