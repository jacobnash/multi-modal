package org.baytrip.core

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.util.Base64

/**
 * "Leg swap": do one part of a suggested trip differently. Sent to the
 * trip-proxy in the `pageCursor` variable of the plan query (docs/API.md).
 */
data class LegSwap(
    /** Where the changed part starts. */
    val a: SwapPlace,
    /** Where the changed part ends. */
    val b: SwapPlace,
    val mode: Mode,
) {
    enum class Mode(val verb: String) {
        BICYCLE("bike"),
        CAR("drive"),
        WALK("walk"),
    }

    data class SwapPlace(
        val name: String,
        val lat: Double,
        val lon: Double,
        /**
         * The `gtfsId` when this end is a transit stop. Platforms are often not
         * reachable from the street by their coordinates.
         */
        val stop: String? = null,
    ) {
        fun toJson(): JsonObject = buildJsonObject {
            put("name", name)
            put("lat", lat)
            put("lon", lon)
            if (stop != null) put("stop", stop)
        }

        companion object {
            /**
             * The place of a leg, optionally under another name (the ends of the
             * trip are shown with the names the rider searched for).
             */
            fun of(place: Place, name: String? = null): SwapPlace =
                SwapPlace(name ?: place.name.orEmpty(), place.lat, place.lon, place.stop?.gtfsId)

            fun of(place: TripPlace): SwapPlace = SwapPlace(place.name, place.lat, place.lon)
        }
    }

    /** `{"a": {...}, "b": {...}, "mode": "CAR"}` */
    fun toJson(): JsonObject = buildJsonObject {
        put("a", a.toJson())
        put("b", b.toJson())
        put("mode", mode.name)
    }

    /** `legswap:` + base64url(JSON), URL-safe alphabet without padding. */
    val pageCursor: String
        get() = PREFIX + Base64.getUrlEncoder().withoutPadding()
            .encodeToString(toJson().toString().toByteArray(Charsets.UTF_8))

    /** "Adjusted trip: drive from Stern Grove to Millbrae Caltrain Station Southbound." */
    val bannerText: String get() = "Adjusted trip: ${mode.verb} from ${a.name} to ${b.name}."

    companion object {
        const val PREFIX = "legswap:"
        const val MENU_TITLE = "Change this part"
        const val UNDO_TITLE = "Back to original"

        /** Reads a `pageCursor` value. `null` if it is not a valid leg swap. */
        fun parse(pageCursor: String?): LegSwap? {
            if (pageCursor == null || !pageCursor.startsWith(PREFIX)) return null
            return try {
                val bytes = Base64.getUrlDecoder().decode(pageCursor.removePrefix(PREFIX))
                val json = BackendJson.parseToJsonElement(String(bytes, Charsets.UTF_8)).jsonObject
                val mode = Mode.valueOf((json["mode"] as JsonPrimitive).content)
                LegSwap(place(json.getValue("a").jsonObject), place(json.getValue("b").jsonObject), mode)
            } catch (e: RuntimeException) {
                null
            }
        }

        private fun place(json: JsonObject): SwapPlace {
            val lat = json.getValue("lat").jsonPrimitive.doubleOrNull
            val lon = json.getValue("lon").jsonPrimitive.doubleOrNull
            require(lat != null && lon != null && lat.isFinite() && lon.isFinite())
            return SwapPlace(
                name = json["name"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                lat = lat,
                lon = lon,
                stop = (json["stop"] as? JsonPrimitive)?.contentOrNull,
            )
        }

        /** "Do this leg differently": `a` = `leg.from`, `b` = `leg.to`. */
        fun doLegDifferently(leg: Leg, mode: Mode, fromName: String? = null, toName: String? = null): LegSwap =
            LegSwap(SwapPlace.of(leg.from, fromName), SwapPlace.of(leg.to, toName), mode)

        /** "Drive to here" / "Bike to here": `a` = the trip origin, `b` = `leg.from`. */
        fun travelToStartOf(leg: Leg, origin: TripPlace, mode: Mode): LegSwap =
            LegSwap(SwapPlace.of(origin), SwapPlace.of(leg.from), mode)

        /**
         * What the web UI offers for a leg: bike / drive / walk this part instead
         * (not the leg's own mode) and, for every leg except the first, drive /
         * bike to here.
         */
        fun options(legIndex: Int, itinerary: Itinerary, origin: TripPlace, destination: TripPlace): List<LegSwapOption> {
            val leg = itinerary.legs.getOrNull(legIndex) ?: return emptyList()
            val isFirst = legIndex == 0
            val isLast = legIndex == itinerary.legs.lastIndex
            // The ends of the trip keep the names the rider searched for.
            val fromName = if (isFirst) origin.name else null
            val toName = if (isLast) destination.name else null

            val options = ArrayList<LegSwapOption>(5)
            val own = listOf(
                LegSwapOption.Kind.BIKE_THIS to Mode.BICYCLE,
                LegSwapOption.Kind.DRIVE_THIS to Mode.CAR,
                LegSwapOption.Kind.WALK_THIS to Mode.WALK,
            )
            for ((kind, mode) in own) {
                if (leg.mode != mode.name) {
                    options += LegSwapOption(kind, doLegDifferently(leg, mode, fromName, toName))
                }
            }
            if (!isFirst) {
                options += LegSwapOption(LegSwapOption.Kind.DRIVE_TO_HERE, travelToStartOf(leg, origin, Mode.CAR))
                options += LegSwapOption(LegSwapOption.Kind.BIKE_TO_HERE, travelToStartOf(leg, origin, Mode.BICYCLE))
            }
            return options
        }
    }
}

/** One entry of the "Change this part" menu of a leg. */
data class LegSwapOption(val kind: Kind, val swap: LegSwap) {
    /** Wording of the web UI. */
    enum class Kind(val title: String) {
        BIKE_THIS("Bike this part instead"),
        DRIVE_THIS("Drive this part instead"),
        WALK_THIS("Walk this part instead"),
        DRIVE_TO_HERE("Drive to here"),
        BIKE_TO_HERE("Bike to here"),
    }

    val title: String get() = kind.title
}
