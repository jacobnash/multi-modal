package org.baytrip.core

import java.time.Instant
import java.time.ZoneId
import kotlin.math.abs
import kotlin.math.roundToLong

/** Texts for distances, durations and times, following the rules of the web UI. */
object Formatting {
    private const val FEET_PER_METER = 3.2808399
    private const val METERS_PER_MILE = 1609.344

    fun distance(meters: Double, units: DistanceUnits): String =
        if (units == DistanceUnits.IMPERIAL) imperialDistance(meters) else metricDistance(meters)

    /**
     * Feet rounded to tens below 100 ft and to 50 below 1000 ft, then miles
     * with one decimal, whole miles from 100 mi.
     */
    fun imperialDistance(meters: Double): String {
        val m = maxOf(0.0, meters)
        val feet = m * FEET_PER_METER
        if (feet < 100) return "${jsRound(feet / 10) * 10} ft"
        if (feet < 1000) return "${jsRound(feet / 50) * 50} ft"
        val miles = m / METERS_PER_MILE
        if (miles >= 100) return "${jsRound(miles)} mi"
        return "${oneDecimal(miles)} mi"
    }

    /**
     * Metres rounded to tens below 100 m and to 50 below 975 m, kilometres
     * with one decimal below 10 km, whole kilometres below 100 km, then tens
     * of kilometres.
     */
    fun metricDistance(meters: Double): String {
        val m = maxOf(0.0, meters)
        if (m < 100) return "${jsRound(m / 10) * 10} m"
        if (m < 975) return "${jsRound(m / 50) * 50} m"
        if (m < 10_000) return "${oneDecimal(jsRound(m / 100) / 10.0)} km"
        if (m < 100_000) return "${jsRound(m / 1000)} km"
        return "${jsRound(m / 10_000) * 10} km"
    }

    /** A speed given in m/s as "12.4 mph" or "20.0 km/h". */
    fun speed(metersPerSecond: Double, units: DistanceUnits): String = when (units) {
        DistanceUnits.IMPERIAL -> "${oneDecimal(jsRound(metersPerSecond * 22.3694) / 10.0)} mph"
        DistanceUnits.METRIC -> "${oneDecimal(metersPerSecond * 3.6)} km/h"
    }

    /** "< 1 min", "45 min", "1 h 19 min", "2 h". */
    fun duration(seconds: Double): String {
        if (seconds < 60) return "< 1 min"
        val minutes = jsRound(seconds / 60)
        if (minutes < 60) return "$minutes min"
        val rest = minutes % 60
        return if (rest == 0L) "${minutes / 60} h" else "${minutes / 60} h $rest min"
    }

    /** How far a live departure or arrival is off schedule: "on time", "3 min late", "2 min early". */
    fun delay(seconds: Double): String {
        val minutes = jsRound(abs(seconds) / 60)
        if (minutes == 0L) return "on time"
        return "$minutes min ${if (seconds > 0) "late" else "early"}"
    }

    /** "8:30 AM" in the planner's time zone. Seconds are dropped, the way timetables are read. */
    fun clockTime(epochMillis: Long, zone: ZoneId = PlanRequest.TIME_ZONE): String {
        val local = Instant.ofEpochMilli(epochMillis).atZone(zone)
        val hour = local.hour
        val minute = local.minute
        val hour12 = if (hour % 12 == 0) 12 else hour % 12
        return "$hour12:${if (minute < 10) "0" else ""}$minute ${if (hour < 12) "AM" else "PM"}"
    }

    /** "8:40 AM – 10:09 AM" */
    fun timeRange(startEpochMillis: Long, endEpochMillis: Long): String =
        "${clockTime(startEpochMillis)} – ${clockTime(endEpochMillis)}"

    /** "Thu, Dec 3" in the planner's time zone. */
    fun shortDate(epochMillis: Long, zone: ZoneId = PlanRequest.TIME_ZONE): String {
        val local = Instant.ofEpochMilli(epochMillis).atZone(zone)
        val day = local.dayOfWeek.name.take(3).lowercase().replaceFirstChar { it.uppercase() }
        val month = local.month.name.take(3).lowercase().replaceFirstChar { it.uppercase() }
        return "$day, $month ${local.dayOfMonth}"
    }

    /** JavaScript's `Math.round`: halves go up. */
    private fun jsRound(value: Double): Long = Math.floor(value + 0.5).toLong()

    internal fun oneDecimal(value: Double): String {
        val tenths = (value * 10).roundToLong()
        return "${tenths / 10}.${abs(tenths % 10)}"
    }
}
