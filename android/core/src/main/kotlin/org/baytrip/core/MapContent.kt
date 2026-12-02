package org.baytrip.core

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.addJsonArray
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

/** One leg's line on the map. */
data class MapLine(
    val points: List<LatLon>,
    /** `0xRRGGBB` */
    val color: Int,
    /** Walking is drawn dotted. */
    val dotted: Boolean,
)

/** A point of the trip: its ends, the stops where the rider boards and alights, and stops passed. */
data class MapStop(val name: String, val lat: Double, val lon: Double, val kind: Kind) {
    enum class Kind { ORIGIN, DESTINATION, TRANSFER, INTERMEDIATE }
}

/** What the map shows for an itinerary. Built without any map library, so it can be tested. */
data class MapContent(val lines: List<MapLine>, val stops: List<MapStop>) {
    /** Everything that should be visible. */
    val bounds: BoundingBox?
        get() = BoundingBox.enclosing(lines.flatMap { it.points } + stops.map { LatLon(it.lat, it.lon) })

    /** GeoJSON `FeatureCollection` of the lines, with `color` (`#RRGGBB`) and `dotted` properties. */
    fun linesGeoJson(): String = featureCollection {
        for (line in lines) {
            if (line.points.size < 2) continue
            addJsonObject {
                put("type", "Feature")
                putJsonObject("properties") {
                    put("color", RouteColors.toHex(line.color))
                    put("dotted", line.dotted)
                }
                putJsonObject("geometry") {
                    put("type", "LineString")
                    putJsonArray("coordinates") {
                        for (p in line.points) addJsonArray { add(num(p.lon)); add(num(p.lat)) }
                    }
                }
            }
        }
    }

    /** GeoJSON `FeatureCollection` of the stops, with `name` and `kind` properties. */
    fun stopsGeoJson(): String = featureCollection {
        for (stop in stops) {
            addJsonObject {
                put("type", "Feature")
                putJsonObject("properties") {
                    put("name", stop.name)
                    put("kind", stop.kind.name)
                }
                putJsonObject("geometry") {
                    put("type", "Point")
                    putJsonArray("coordinates") { add(num(stop.lon)); add(num(stop.lat)) }
                }
            }
        }
    }

    companion object {
        val EMPTY = MapContent(emptyList(), emptyList())

        fun of(itinerary: Itinerary): MapContent {
            val lines = ArrayList<MapLine>(itinerary.legs.size)
            val stops = ArrayList<MapStop>()
            val lastIndex = itinerary.legs.lastIndex
            itinerary.legs.forEachIndexed { index, leg ->
                val presentation = LegPresentation(leg)
                // A leg without (usable) geometry is still drawn, as a straight line.
                val points = leg.coordinates.takeIf { it.size >= 2 }
                    ?: listOf(LatLon(leg.from.lat, leg.from.lon), LatLon(leg.to.lat, leg.to.lon))
                lines += MapLine(points, presentation.color, dotted = presentation.kind == LegKind.WALK)

                val fromKind = if (index == 0) MapStop.Kind.ORIGIN else MapStop.Kind.TRANSFER
                stops += MapStop(PlacePresentation.name(leg.from), leg.from.lat, leg.from.lon, fromKind)
                if (leg.isTransit) {
                    leg.intermediateStops.orEmpty().forEach {
                        stops += MapStop(PlacePresentation.name(it, "Stop"), it.lat, it.lon, MapStop.Kind.INTERMEDIATE)
                    }
                }
                if (index == lastIndex) {
                    stops += MapStop(PlacePresentation.name(leg.to), leg.to.lat, leg.to.lon, MapStop.Kind.DESTINATION)
                }
            }
            return MapContent(lines, stops)
        }
    }
}

/** A Bay Wheels dock on the map. */
data class MapDock(val id: String, val name: String, val lat: Double, val lon: Double, val bikesAvailable: Int) {
    companion object {
        /** Docks that are switched on and have a position. */
        fun of(stations: List<BikeRentalStation>): List<MapDock> = stations.mapNotNull { station ->
            val lat = station.lat ?: return@mapNotNull null
            val lon = station.lon ?: return@mapNotNull null
            if (station.state != null && !station.state.equals("Station on", ignoreCase = true)) return@mapNotNull null
            MapDock(
                id = station.stationId ?: "$lat,$lon",
                name = PlacePresentation.name(Place(station.name, lat, lon), "Dock"),
                lat = lat,
                lon = lon,
                bikesAvailable = station.bikesAvailable ?: 0,
            )
        }

        /** The number drawn on a dock: bikes that can be taken, "99+" at most. */
        fun countLabel(bikes: Int): String = if (bikes > 99) "99+" else maxOf(0, bikes).toString()

        /** GeoJSON `FeatureCollection` with `name`, `bikes` and `label` properties. */
        fun geoJson(docks: List<MapDock>): String = featureCollection {
            for (dock in docks) {
                addJsonObject {
                    put("type", "Feature")
                    putJsonObject("properties") {
                        put("name", dock.name)
                        put("bikes", dock.bikesAvailable)
                        put("label", countLabel(dock.bikesAvailable))
                    }
                    putJsonObject("geometry") {
                        put("type", "Point")
                        putJsonArray("coordinates") { add(num(dock.lon)); add(num(dock.lat)) }
                    }
                }
            }
        }
    }
}

/** The background map: the project's own raster tiles (docs/API.md, "Background map"). */
object MapStyle {
    const val ATTRIBUTION = "© OpenStreetMap contributors"

    /** Docks are shown from this zoom level on. */
    const val DOCK_MIN_ZOOM = 13.0

    /** Zoom range of the tile server's raster tiles. */
    const val MAX_ZOOM = 19

    /** A MapLibre style with one raster layer. Needs no API key, fonts or sprites. */
    fun rasterStyle(tileUrlTemplate: String): JsonObject = buildJsonObject {
        put("version", 8)
        put("name", "Bay Area Trip Planner")
        putJsonObject("sources") {
            putJsonObject("background") {
                put("type", "raster")
                putJsonArray("tiles") { add(kotlinx.serialization.json.JsonPrimitive(tileUrlTemplate)) }
                put("tileSize", 512)
                put("maxzoom", MAX_ZOOM)
                put("attribution", ATTRIBUTION)
                putJsonArray("bounds") {
                    val b = BoundingBox.BAY_AREA
                    add(num(b.minLon)); add(num(b.minLat)); add(num(b.maxLon)); add(num(b.maxLat))
                }
            }
        }
        putJsonArray("layers") {
            addJsonObject {
                put("id", "land")
                put("type", "background")
                putJsonObject("paint") { put("background-color", "#E8E6E1") }
            }
            addJsonObject {
                put("id", "background")
                put("type", "raster")
                put("source", "background")
            }
        }
    }
}

private fun num(value: Double) = kotlinx.serialization.json.JsonPrimitive(value)

private fun featureCollection(features: kotlinx.serialization.json.JsonArrayBuilder.() -> Unit): String =
    buildJsonObject {
        put("type", "FeatureCollection")
        putJsonArray("features", features)
    }.toString()
