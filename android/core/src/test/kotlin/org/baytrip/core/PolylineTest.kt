package org.baytrip.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PolylineTest {
    @Test
    fun `decodes the example of the format's documentation`() {
        assertEquals(
            listOf(LatLon(38.5, -120.2), LatLon(40.7, -120.95), LatLon(43.252, -126.453)),
            Polyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@"),
        )
    }

    @Test
    fun `empty and missing input`() {
        assertEquals(emptyList<LatLon>(), Polyline.decode(null))
        assertEquals(emptyList<LatLon>(), Polyline.decode(""))
    }

    @Test
    fun `round trip`() {
        val points = listOf(LatLon(37.7362, -122.4788), LatLon(37.73456, -122.4752), LatLon(-0.00001, 0.00001), LatLon(0.0, 0.0))
        assertEquals(points, Polyline.decode(Polyline.encode(points)))
    }

    @Test
    fun `a cut-off geometry gives the points before the cut`() {
        assertEquals(listOf(LatLon(38.5, -120.2)), Polyline.decode("_p~iF~ps|U_ulL"))
        assertEquals(listOf(LatLon(38.5, -120.2), LatLon(40.7, -120.95)), Polyline.decode("_p~iF~ps|U_ulLnnqC...(truncated)"))
    }

    @Test
    fun `geometries of the samples start at the leg's start`() {
        for (name in listOf(Fixtures.WALK_TRANSIT, Fixtures.BIKESHARE, Fixtures.LEG_SWAP)) {
            for (leg in Fixtures.plan(name).itineraries.flatMap { it.legs }) {
                val points = leg.coordinates
                assertTrue("$name ${leg.mode} has points", points.size >= 2)
                assertEquals(leg.from.lat, points.first().lat, 0.003)
                assertEquals(leg.from.lon, points.first().lon, 0.003)
                assertTrue(points.all { BoundingBox.BAY_AREA.contains(it.lat, it.lon) })
            }
        }
    }
}
