package org.baytrip.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelsTest {
    @Test
    fun `every plan sample decodes`() {
        val names = listOf(
            Fixtures.WALK_TRANSIT, Fixtures.BIKE_TRANSIT, Fixtures.EBIKE_ONLY,
            Fixtures.BIKESHARE, Fixtures.WITHOUT_MUNI, Fixtures.LEG_SWAP,
        )
        for (name in names) {
            val plan = Fixtures.plan(name)
            assertTrue("$name has itineraries", plan.itineraries.isNotEmpty())
            assertTrue(plan.routingErrors.isEmpty())
            for (itinerary in plan.itineraries) {
                assertTrue(itinerary.legs.isNotEmpty())
                assertEquals(itinerary.startTime, itinerary.legs.first().startTime)
                assertEquals(itinerary.endTime, itinerary.legs.last().endTime)
            }
        }
    }

    @Test
    fun `walk and transit sample has the documented fields`() {
        val itinerary = Fixtures.plan(Fixtures.WALK_TRANSIT).itineraries[0]
        assertEquals(1796316055000L, itinerary.startTime)
        assertEquals(5325.0, itinerary.duration, 0.0)
        assertEquals(1712.78, itinerary.walkDistance!!, 1e-9)
        assertEquals(listOf("WALK", "BUS", "WALK", "SUBWAY", "WALK", "RAIL", "WALK"), itinerary.legs.map { it.mode })

        val bus = itinerary.legs[1]
        assertTrue(bus.isTransit)
        assertFalse(bus.isLive)
        assertEquals("28", bus.route?.shortName)
        assertEquals("005B95", bus.route?.color)
        assertEquals("1:SF", bus.route?.agency?.gtfsId)
        assertEquals("Daly City BART", bus.headsign)
        assertEquals("1:13390", bus.from.stop?.gtfsId)
        assertEquals("13390", bus.from.stop?.code)
        assertEquals(2, bus.intermediateStops?.size)
        assertEquals(2, bus.fareProducts?.size)
        val cash = bus.fareProducts!![0].product!!
        assertEquals("cash", cash.medium?.id)
        assertEquals("Cash or ticket", cash.medium?.name)
        assertEquals(3.0, cash.price!!.amount, 0.0)
        assertEquals("USD", cash.price.currency?.code)
        assertEquals(2, cash.price.currency?.digits)
        assertEquals("fare-category:adult", cash.riderCategory?.id)

        val walk = itinerary.legs[0]
        assertFalse(walk.isTransit)
        assertNull(walk.route)
        assertEquals(emptyList<FareProductUse>(), walk.fareProducts)
        assertEquals("Stern Grove", walk.from.name)
        assertNull(walk.from.stop)
        assertEquals(2, walk.steps?.size)
        assertEquals("Sloat Boulevard", walk.steps!![1].streetName)
        assertNotNull(walk.legGeometry?.points)
    }

    @Test
    fun `bikeshare sample has docks on the rented leg`() {
        val legs = Fixtures.plan(Fixtures.BIKESHARE).itineraries[0].legs
        assertEquals(listOf("WALK", "BICYCLE", "WALK"), legs.map { it.mode })
        val ride = legs[1]
        assertTrue(ride.isRentedBike)
        val dock = ride.from.bikeRentalStation!!
        assertEquals("Rhode Island St at 17th St", dock.name)
        assertEquals(7, dock.bikesAvailable)
        assertEquals(11, dock.spacesAvailable)
        assertEquals(listOf("lyft_bay"), dock.networks)
    }

    @Test
    fun `bikeshare stations decode`() {
        val data = BackendJson.decodeFromString(
            GraphQLResponse.serializer(BikeRentalStationsData.serializer()),
            Fixtures.responseBody("bikeshare-stations.json"),
        ).data!!
        val stations = data.bikeRentalStations!!
        assertEquals(3, stations.size)
        assertEquals("Funston Ave at Irving St", stations[0].name)
        assertEquals(4, stations[0].bikesAvailable)
        assertEquals(22, stations[0].spacesAvailable)
        assertEquals(27, stations[0].capacity)
        assertEquals("Station on", stations[0].state)
        assertEquals(37.78711, stations[1].lat!!, 0.0)
    }

    @Test
    fun `stop departures decode and give live times`() {
        val stop = BackendJson.decodeFromString(
            GraphQLResponse.serializer(StopDeparturesData.serializer()),
            Fixtures.responseBody("stop-departures.json"),
        ).data!!.stop!!
        assertEquals("1:901901", stop.gtfsId)
        assertEquals("Daly City", stop.name)
        assertEquals(4, stop.stoptimesWithoutPatterns.size)
        val first = stop.stoptimesWithoutPatterns[0]
        assertEquals(true, first.realtime)
        assertEquals(498, first.departureDelay)
        assertEquals("Yellow-S", first.trip?.route?.shortName)
        assertEquals("Bay Area Rapid Transit", first.trip?.route?.agency?.name)
        // serviceDay 1796198400 + realtimeDeparture 26298 s
        assertEquals(1796224698000L, first.departureEpochMillis)
        assertEquals((1796198400L + 25800) * 1000, first.scheduledEpochMillis)
        assertEquals("7:18 AM", Formatting.clockTime(first.departureEpochMillis!!))
    }

    @Test
    fun `agencies decode and contain every operator that can be switched off`() {
        val agencies = BackendJson.decodeFromString(
            GraphQLResponse.serializer(AgenciesData.serializer()),
            Fixtures.responseBody("agencies.json"),
        ).data!!.agencies!!
        val ids = agencies.map { it.gtfsId }.toSet()
        assertTrue(agencies.size > 12)
        for (operator in Fixtures.OPERATORS) assertTrue("${operator.id} is an agency", operator.id in ids)
    }

    @Test
    fun `geocoder samples decode`() {
        val address = BackendJson.decodeFromString(
            PeliasResponse.serializer(), Fixtures.responseBody("geocode-autocomplete.json"),
        )
        assertTrue(address.features.isNotEmpty())
        assertNotNull(address.features[0].lat)
        assertNull(address.features[0].stopGtfsId)

        val station = BackendJson.decodeFromString(
            PeliasResponse.serializer(), Fixtures.responseBody("geocode-autocomplete-station.json"),
        ).features[0]
        assertEquals("Embarcadero BART", station.properties.name)
        assertEquals("station", station.properties.layer)
        assertEquals("gtfs1", station.properties.source)
        assertEquals("CA", station.properties.regionA)
        assertTrue(station.isTransitStop)
        assertEquals("1:mtc:embarcadero-bart", station.stopGtfsId)
        // coordinates are [lon, lat]
        assertEquals(37.79281, station.lat!!, 0.0)
        assertEquals(-122.39685, station.lon!!, 0.0)

        val reverse = BackendJson.decodeFromString(
            PeliasResponse.serializer(), Fixtures.responseBody("geocode-reverse.json"),
        ).features[0]
        assertEquals("Ferry Building Bike Rentals", reverse.properties.name)
        assertEquals(0.008, reverse.properties.distance!!, 0.0)
    }

    @Test
    fun `bounding box is the one in the settings`() {
        val box = BoundingBox.BAY_AREA
        assertEquals(Fixtures.env("MIN_LON").toDouble(), box.minLon, 0.0)
        assertEquals(Fixtures.env("MAX_LON").toDouble(), box.maxLon, 0.0)
        assertEquals(Fixtures.env("MIN_LAT").toDouble(), box.minLat, 0.0)
        assertEquals(Fixtures.env("MAX_LAT").toDouble(), box.maxLat, 0.0)
        assertEquals(Fixtures.env("TIMEZONE"), PlanRequest.TIME_ZONE.id)
        assertTrue(box.contains(37.7362, -122.4788))
        assertFalse(box.contains(34.05, -118.24))
    }
}
