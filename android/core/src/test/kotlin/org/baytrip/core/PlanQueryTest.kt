package org.baytrip.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PlanQueryTest {
    @Test
    fun `plan query is the documented sample`() {
        assertEquals(Fixtures.text("plan-query.graphql").trim(), PlanQuery.TEXT.trim())
    }

    @Test
    fun `plan query selects what fares need and not the broken field`() {
        for (needed in listOf("transitLeg", "startTime", "endTime", "route { gtfsId", "stop { gtfsId", "fareProducts")) {
            assertTrue("selects $needed", needed in PlanQuery.TEXT)
        }
        assertFalse("bikesAllowed" in PlanQuery.TEXT)
        assertFalse("alerts" in PlanQuery.TEXT)
    }

    @Test
    fun `walk options only add three variables and three arguments`() {
        val extended = PlanQuery.TEXT_WITH_WALK_OPTIONS
        assertTrue(", \$walkSpeed: Float, \$walkReluctance: Float, \$wheelchair: Boolean) {" in extended)
        assertTrue(", walkSpeed: \$walkSpeed, walkReluctance: \$walkReluctance, wheelchair: \$wheelchair) {" in extended)
        val reduced = extended
            .replace(", \$walkSpeed: Float, \$walkReluctance: Float, \$wheelchair: Boolean", "")
            .replace(", walkSpeed: \$walkSpeed, walkReluctance: \$walkReluctance, wheelchair: \$wheelchair", "")
        assertEquals(PlanQuery.TEXT, reduced)
    }

    @Test
    fun `other queries are those of the samples`() {
        assertEquals(Fixtures.json("bikeshare-stations.json").getValue("query").toString().trim('"'), PlanQuery.BIKE_RENTAL_STATIONS)
        assertEquals(Fixtures.json("agencies.json").getValue("query").toString().trim('"'), PlanQuery.AGENCIES)
        // Same selection as the departures sample; the stop id and the count are variables.
        val sample = kotlinx.serialization.json.Json.parseToJsonElement(Fixtures.text("stop-departures.json"))
            .let { (it as kotlinx.serialization.json.JsonObject).getValue("query") }
            .let { (it as kotlinx.serialization.json.JsonPrimitive).content }
        val asSample = PlanQuery.STOP_DEPARTURES
            .replace("query Departures(\$id: String!, \$count: Int) ", "")
            .replace("\$id", "\"1:901901\"")
            .replace("\$count", "4")
        assertEquals(sample, asSample)
    }
}
