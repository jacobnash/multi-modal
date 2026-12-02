package org.baytrip.core

import org.junit.Assert.assertEquals
import org.junit.Test

class FormattingTest {
    private fun feet(value: Double) = value / 3.2808399
    private fun miles(value: Double) = value * 1609.344

    @Test
    fun `feet are rounded to tens below 100 ft`() {
        assertEquals("0 ft", Formatting.imperialDistance(0.0))
        assertEquals("0 ft", Formatting.imperialDistance(-5.0))
        assertEquals("10 ft", Formatting.imperialDistance(feet(12.0)))
        assertEquals("20 ft", Formatting.imperialDistance(feet(15.1)))
        assertEquals("90 ft", Formatting.imperialDistance(feet(94.0)))
        assertEquals("100 ft", Formatting.imperialDistance(feet(96.0)))
    }

    @Test
    fun `feet are rounded to fifty below 1000 ft`() {
        assertEquals("100 ft", Formatting.imperialDistance(feet(101.0)))
        assertEquals("150 ft", Formatting.imperialDistance(feet(130.0)))
        assertEquals("250 ft", Formatting.imperialDistance(feet(249.0)))
        assertEquals("950 ft", Formatting.imperialDistance(feet(960.0)))
        assertEquals("1000 ft", Formatting.imperialDistance(feet(990.0)))
    }

    @Test
    fun `then miles with one decimal, whole miles from 100`() {
        assertEquals("0.2 mi", Formatting.imperialDistance(feet(1000.5)))
        assertEquals("0.3 mi", Formatting.imperialDistance(444.75)) // first walk of the sample: 1459 ft
        assertEquals("1.0 mi", Formatting.imperialDistance(miles(1.0)))
        assertEquals("2.7 mi", Formatting.imperialDistance(4315.79))
        assertEquals("9.7 mi", Formatting.imperialDistance(15675.28))
        assertEquals("99.9 mi", Formatting.imperialDistance(miles(99.94)))
        assertEquals("100 mi", Formatting.imperialDistance(miles(100.0)))
        assertEquals("123 mi", Formatting.imperialDistance(miles(123.4)))
    }

    @Test
    fun `metric distances`() {
        assertEquals("0 m", Formatting.metricDistance(0.0))
        assertEquals("40 m", Formatting.metricDistance(44.0))
        assertEquals("450 m", Formatting.metricDistance(444.75))
        assertEquals("950 m", Formatting.metricDistance(974.0))
        assertEquals("1.0 km", Formatting.metricDistance(975.0))
        assertEquals("4.3 km", Formatting.metricDistance(4315.79))
        assertEquals("16 km", Formatting.metricDistance(15675.28))
        assertEquals("120 km", Formatting.metricDistance(123_400.0))
        assertEquals("4.3 km", Formatting.distance(4315.79, DistanceUnits.METRIC))
        assertEquals("2.7 mi", Formatting.distance(4315.79, DistanceUnits.IMPERIAL))
    }

    @Test
    fun `durations`() {
        assertEquals("< 1 min", Formatting.duration(0.0))
        assertEquals("< 1 min", Formatting.duration(59.0))
        assertEquals("1 min", Formatting.duration(60.0))
        assertEquals("9 min", Formatting.duration(521.0))
        assertEquals("45 min", Formatting.duration(2710.0))
        assertEquals("1 h 29 min", Formatting.duration(5325.0))
        assertEquals("1 h", Formatting.duration(3600.0))
        assertEquals("2 h", Formatting.duration(7190.0))
        assertEquals("2 h 1 min", Formatting.duration(7274.0))
    }

    @Test
    fun `clock times are in the planner's time zone`() {
        assertEquals("8:40 AM", Formatting.clockTime(1796316055000L))
        assertEquals("10:09 AM", Formatting.clockTime(1796321380000L))
        assertEquals("8:40 AM – 10:09 AM", Formatting.timeRange(1796316055000L, 1796321380000L))
        assertEquals("12:00 PM", Formatting.clockTime(1782932400000L))
        assertEquals("11:59 PM", Formatting.clockTime(1796371199000L))
        assertEquals("12:00 AM", Formatting.clockTime(1796371200000L))
        assertEquals("Thu, Dec 3", Formatting.shortDate(1796316055000L))
    }

    @Test
    fun `speeds and delays`() {
        assertEquals("12.4 mph", Formatting.speed(5.55, DistanceUnits.IMPERIAL))
        assertEquals("15.5 mph", Formatting.speed(6.94, DistanceUnits.IMPERIAL))
        assertEquals("20.0 km/h", Formatting.speed(5.55, DistanceUnits.METRIC))
        assertEquals("25.0 km/h", Formatting.speed(6.94, DistanceUnits.METRIC))
        assertEquals("on time", Formatting.delay(0.0))
        assertEquals("on time", Formatting.delay(29.0))
        assertEquals("8 min late", Formatting.delay(498.0))
        assertEquals("2 min early", Formatting.delay(-120.0))
    }
}
