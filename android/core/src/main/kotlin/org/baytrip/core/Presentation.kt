package org.baytrip.core

/** What kind of travel a leg is, for icons and default colours. */
enum class LegKind {
    WALK, BICYCLE, CAR, BUS, TRAM, RAIL, SUBWAY, FERRY, CABLE_CAR, OTHER;

    companion object {
        fun of(mode: String?): LegKind = entries.firstOrNull { it.name == mode } ?: OTHER
    }
}

/** Colours as `0xRRGGBB` integers, so that this module needs no UI framework. */
object RouteColors {
    /** Reads "005B95" or "#005b95". `null` for anything else. */
    fun parseHex(hex: String?): Int? {
        val text = hex?.trim()?.removePrefix("#") ?: return null
        if (text.length != 6 || !text.all { it.isDigit() || it.lowercaseChar() in 'a'..'f' }) return null
        return text.toInt(16)
    }

    /** Relative luminance (0 dark, 1 light), to choose a readable text colour. */
    fun luminance(rgb: Int): Double {
        val r = ((rgb shr 16) and 0xFF) / 255.0
        val g = ((rgb shr 8) and 0xFF) / 255.0
        val b = (rgb and 0xFF) / 255.0
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    fun toHex(rgb: Int): String = "#%06X".format(rgb and 0xFFFFFF)

    const val WHITE = 0xFFFFFF
    const val BLACK = 0x000000

    fun defaultFor(kind: LegKind, rentedBike: Boolean = false): Int = when (kind) {
        LegKind.WALK -> 0x73737A
        LegKind.BICYCLE -> if (rentedBike) 0xCC338C else 0x219654
        LegKind.CAR -> 0x595966
        LegKind.BUS -> 0x005C94
        LegKind.TRAM -> 0x009973
        LegKind.RAIL -> 0x8C1A33
        LegKind.SUBWAY -> 0x0073CC
        LegKind.FERRY -> 0x008CB3
        LegKind.CABLE_CAR -> 0x99661A
        LegKind.OTHER -> 0x666666
    }
}

/** How a leg is shown: names and colours. */
class LegPresentation(val leg: Leg) {
    val kind: LegKind get() = LegKind.of(leg.mode)
    val transitMode: TransitMode? get() = TransitMode.of(leg.mode)

    /** "Walk", "Bike", "Bay Wheels", "Drive", "Bus", "Light rail & streetcar", "Train", "BART", "Ferry", "Cable car". */
    val modeLabel: String
        get() = transitMode?.label ?: when (kind) {
            LegKind.WALK -> "Walk"
            LegKind.BICYCLE -> if (leg.isRentedBike) RiderSettings.BAY_WHEELS_NAME else "Bike"
            LegKind.CAR -> "Drive"
            else -> leg.mode.replace('_', ' ').lowercase().replaceFirstChar { it.uppercase() }
        }

    /** The line's short name ("28", "Red-S"), else its long name. `null` for street legs. */
    val routeName: String?
        get() {
            if (!leg.isTransit) return null
            return leg.route?.shortName?.takeIf { it.isNotBlank() } ?: leg.route?.longName?.takeIf { it.isNotBlank() }
        }

    /** Text of the route badge: the route name, or the mode when the line has no name. */
    val badgeText: String get() = routeName ?: modeLabel

    /** The line's colour from the feed, or a colour per mode. `0xRRGGBB`. */
    val color: Int get() = RouteColors.parseHex(leg.route?.color) ?: RouteColors.defaultFor(kind, leg.isRentedBike)

    /** The text colour from the feed if it goes with the feed's line colour, else black or white by contrast. */
    val textColor: Int
        get() {
            if (RouteColors.parseHex(leg.route?.color) != null) {
                RouteColors.parseHex(leg.route?.textColor)?.let { text ->
                    // Some feeds give the same colour for both; that would be unreadable.
                    if (text != color) return text
                }
            }
            return if (RouteColors.luminance(color) > 0.6) RouteColors.BLACK else RouteColors.WHITE
        }

    /** The operator under the name riders use ("Muni", "BART"), else the name from the feed. */
    fun operatorName(operators: List<OperatorFilter>): String? {
        val agency = leg.route?.agency ?: return null
        return operators.firstOrNull { it.id == agency.gtfsId }?.name ?: agency.name
    }

    /** "28 to Daly City BART", "Walk to Daly City", "Ride Bay Wheels to Ferry Plaza". */
    fun title(destinationName: String? = null): String {
        if (leg.isTransit) {
            val headsign = leg.headsign ?: leg.trip?.tripHeadsign
            return if (headsign.isNullOrBlank()) badgeText else "$badgeText to $headsign"
        }
        val target = destinationName ?: PlacePresentation.name(leg.to, "destination")
        return when (kind) {
            LegKind.BICYCLE -> if (leg.isRentedBike) "Ride ${RiderSettings.BAY_WHEELS_NAME} to $target" else "Bike to $target"
            LegKind.CAR -> "Drive to $target"
            else -> "Walk to $target"
        }
    }

    /** "Bus · Muni · 5 stops · 11 min" for transit, "0.3 mi · 9 min" for street legs. */
    fun subtitle(operators: List<OperatorFilter>, units: DistanceUnits): String {
        val parts = ArrayList<String>(4)
        if (leg.isTransit) {
            parts += modeLabel
            operatorName(operators)?.takeIf { it != modeLabel }?.let { parts += it }
            val stops = (leg.intermediateStops?.size ?: 0) + 1
            parts += if (stops == 1) "1 stop" else "$stops stops"
        } else {
            leg.distance?.let { parts += Formatting.distance(it, units) }
        }
        parts += Formatting.duration(leg.durationSeconds)
        return parts.joinToString(" · ")
    }

    /** "3 min late" when live data is applied to the departure, otherwise `null`. */
    val liveDepartureStatus: String?
        get() = if (leg.isLive) Formatting.delay(leg.departureDelay ?: 0.0) else null

    /** True when live data says the departure is a minute or more behind schedule. */
    val isDelayed: Boolean get() = leg.isLive && (leg.departureDelay ?: 0.0) >= 60
}

object PlacePresentation {
    private const val VIRTUAL_STATION = "VIRTUAL STATION: "

    /** The place's name, without the bikeshare feed's "VIRTUAL STATION: " prefix. */
    fun name(place: Place, fallback: String = "Place"): String {
        val name = place.name?.takeIf { it.isNotBlank() } ?: fallback
        return name.removePrefix(VIRTUAL_STATION)
    }

    /** "Platform 1", "Stop 13390", "7 bikes · 11 free docks" or `null`. */
    fun detail(place: Place): String? {
        place.bikeRentalStation?.let { dock ->
            val parts = ArrayList<String>(2)
            dock.bikesAvailable?.let { parts += if (it == 1) "1 bike" else "$it bikes" }
            dock.spacesAvailable?.let { parts += if (it == 1) "1 free dock" else "$it free docks" }
            return parts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
        }
        place.stop?.platformCode?.takeIf { it.isNotBlank() }?.let { return "Platform $it" }
        place.stop?.code?.takeIf { it.isNotBlank() }?.let { return "Stop $it" }
        return null
    }
}

/** How an itinerary is shown in the list of results. */
class ItineraryPresentation(val itinerary: Itinerary) {
    /** "$12.20 · Clipper $12.05", `null` when the trip has no priced transit. */
    val fare: String? get() = Fares.summary(itinerary).text

    val timeRange: String get() = Formatting.timeRange(itinerary.startTime, itinerary.endTime)
    val duration: String get() = Formatting.duration(itinerary.duration)

    /** The legs of the compact strip: street legs shorter than a minute between other legs are left out. */
    val stripLegs: List<Leg>
        get() {
            if (itinerary.legs.size <= 1) return itinerary.legs
            return itinerary.legs.filter { it.isTransit || it.durationSeconds >= 60 }.ifEmpty { itinerary.legs }
        }

    val transitLegs: List<Leg> get() = itinerary.legs.filter { it.isTransit }
    val transferCount: Int get() = maxOf(0, transitLegs.size - 1)
    val hasLiveData: Boolean get() = itinerary.legs.any { it.isLive }

    /** Metres travelled in legs of [kind]. */
    fun distance(kind: LegKind): Double =
        itinerary.legs.filter { LegKind.of(it.mode) == kind }.sumOf { it.distance ?: 0.0 }

    /** "Walk 1.1 mi · Bike 2.6 mi · 2 transfers" */
    fun summary(units: DistanceUnits): String {
        val parts = ArrayList<String>(4)
        distance(LegKind.WALK).takeIf { it > 0 }?.let { parts += "Walk ${Formatting.distance(it, units)}" }
        distance(LegKind.BICYCLE).takeIf { it > 0 }?.let { parts += "Bike ${Formatting.distance(it, units)}" }
        distance(LegKind.CAR).takeIf { it > 0 }?.let { parts += "Drive ${Formatting.distance(it, units)}" }
        if (transferCount > 0) parts += if (transferCount == 1) "1 transfer" else "$transferCount transfers"
        return parts.joinToString(" · ")
    }

    /** "Leaves 19th Ave & Sloat Blvd at 8:49 AM" for the first transit leg, `null` without transit. */
    val firstDeparture: String?
        get() = transitLegs.firstOrNull()?.let {
            "Leaves ${PlacePresentation.name(it.from, "stop")} at ${Formatting.clockTime(it.startTime)}"
        }
}

/** A sentence for an empty result, from `routingErrors`. */
val Plan.emptyResultMessage: String
    get() {
        val error = routingErrors.firstOrNull()
            ?: return "No trips found. Try another time or allow more ways to travel."
        return when (error.code) {
            "OUTSIDE_BOUNDS", "LOCATION_NOT_FOUND" ->
                "One of the places is outside the area this planner covers, or is not near a street."
            "OUTSIDE_SERVICE_PERIOD" -> "There are no timetables for that date. Try a date closer to today."
            "NO_TRANSIT_CONNECTION", "NO_TRANSIT_CONNECTION_IN_SEARCH_WINDOW" ->
                "No transit connection was found at that time. Try another time or allow more ways to travel."
            "WALKING_BETTER_THAN_TRANSIT" -> "Walking is faster than transit for this trip."
            "NO_STOPS_IN_RANGE" -> "There are no transit stops close enough to one of the places."
            else -> error.description?.takeIf { it.isNotBlank() } ?: "No trips found."
        }
    }
