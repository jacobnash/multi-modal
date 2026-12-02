package org.baytrip.core

import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MapContentTest {
    private val itinerary = Fixtures.plan(Fixtures.WALK_TRANSIT).itineraries[0]
    private val content = MapContent.of(itinerary)

    @Test
    fun `one line per leg in the leg's colour`() {
        assertEquals(7, content.lines.size)
        assertTrue(content.lines[0].dotted)
        assertFalse(content.lines[1].dotted)
        assertEquals(0x005B95, content.lines[1].color)
        assertEquals(0xFF0000, content.lines[3].color)
        assertTrue(content.lines.all { it.points.size >= 2 })
    }

    @Test
    fun `stops are the ends, the changes and the stops passed`() {
        assertEquals(MapStop.Kind.ORIGIN, content.stops.first().kind)
        assertEquals("Stern Grove", content.stops.first().name)
        assertEquals(MapStop.Kind.DESTINATION, content.stops.last().kind)
        assertEquals("1825 South Grant Street, San Mateo", content.stops.last().name)
        assertEquals(6, content.stops.count { it.kind == MapStop.Kind.TRANSFER })
        assertEquals(6, content.stops.count { it.kind == MapStop.Kind.INTERMEDIATE })
    }

    @Test
    fun `bounds enclose the trip`() {
        val bounds = content.bounds!!
        assertTrue(bounds.contains(37.7362, -122.4788))
        assertTrue(bounds.contains(37.553958, -122.30001))
        assertTrue(bounds.minLat >= BoundingBox.BAY_AREA.minLat && bounds.maxLon <= BoundingBox.BAY_AREA.maxLon)
        assertEquals(null, MapContent.EMPTY.bounds)
    }

    @Test
    fun `a leg without geometry is drawn as a straight line`() {
        val bare = itinerary.copy(legs = listOf(itinerary.legs[1].copy(legGeometry = null)))
        val line = MapContent.of(bare).lines.single()
        assertEquals(listOf(LatLon(37.73456, -122.4752), LatLon(itinerary.legs[1].to.lat, itinerary.legs[1].to.lon)), line.points)
    }

    @Test
    fun `GeoJSON has longitude first`() {
        val lines = BackendJson.parseToJsonElement(content.linesGeoJson()).jsonObject
        assertEquals("\"FeatureCollection\"", lines.getValue("type").toString())
        val features = lines.getValue("features").jsonArray
        assertEquals(7, features.size)
        val bus = features[1].jsonObject
        assertEquals("\"#005B95\"", bus.getValue("properties").jsonObject.getValue("color").toString())
        val first = bus.getValue("geometry").jsonObject.getValue("coordinates").jsonArray[0].jsonArray
        assertTrue(first[0].toString().toDouble() < -122.0)
        assertTrue(first[1].toString().toDouble() > 37.0)

        val stops = BackendJson.parseToJsonElement(content.stopsGeoJson()).jsonObject.getValue("features").jsonArray
        assertEquals(content.stops.size, stops.size)
        assertEquals("\"ORIGIN\"", stops[0].jsonObject.getValue("properties").jsonObject.getValue("kind").toString())
    }

    @Test
    fun `docks show the bikes that can be taken`() {
        val stations = BackendJson.decodeFromString(
            GraphQLResponse.serializer(BikeRentalStationsData.serializer()),
            Fixtures.responseBody("bikeshare-stations.json"),
        ).data!!.bikeRentalStations!!
        val docks = MapDock.of(stations + stations[0].copy(state = "Station off") + stations[0].copy(lat = null))
        assertEquals(3, docks.size)
        assertEquals(MapDock("ea3a94b3-f37e-4d32-afaf-e8bc1f89342f", "Funston Ave at Irving St", 37.76393402521409, -122.47065067291258, 4), docks[0])
        assertEquals("4", MapDock.countLabel(4))
        assertEquals("0", MapDock.countLabel(-1))
        assertEquals("99+", MapDock.countLabel(120))
        val json = BackendJson.parseToJsonElement(MapDock.geoJson(docks)).jsonObject.getValue("features").jsonArray
        assertEquals("4", json[0].jsonObject.getValue("properties").jsonObject.getValue("bikes").toString())
        assertEquals("\"4\"", json[0].jsonObject.getValue("properties").jsonObject.getValue("label").toString())
    }
}
