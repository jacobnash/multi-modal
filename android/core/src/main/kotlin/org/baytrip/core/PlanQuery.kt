package org.baytrip.core

/** The GraphQL documents the app sends. */
object PlanQuery {
    /**
     * The plan query, word for word docs/api-samples/plan-query.graphql
     * (a test keeps the two equal). It selects everything the trip-proxy needs
     * to fill in fares, and does not select `trip { bikesAllowed }`, which is
     * broken in the router.
     */
    val TEXT: String = """
query Plan(${'$'}fromPlace: String!, ${'$'}toPlace: String!, ${'$'}date: String!, ${'$'}time: String!, ${'$'}modes: [TransportMode!], ${'$'}arriveBy: Boolean, ${'$'}numItineraries: Int, ${'$'}bikeSpeed: Float, ${'$'}optimize: OptimizeType, ${'$'}triangle: InputTriangle, ${'$'}banned: InputBanned, ${'$'}allowedVehicleRentalNetworks: [String], ${'$'}pageCursor: String) {
  plan(fromPlace: ${'$'}fromPlace, toPlace: ${'$'}toPlace, date: ${'$'}date, time: ${'$'}time, transportModes: ${'$'}modes, arriveBy: ${'$'}arriveBy, numItineraries: ${'$'}numItineraries, bikeSpeed: ${'$'}bikeSpeed, optimize: ${'$'}optimize, triangle: ${'$'}triangle, banned: ${'$'}banned, allowedVehicleRentalNetworks: ${'$'}allowedVehicleRentalNetworks, pageCursor: ${'$'}pageCursor) {
    routingErrors { code description }
    itineraries {
      startTime endTime duration walkDistance elevationGained elevationLost
      legs {
        mode startTime endTime duration distance realTime departureDelay arrivalDelay transitLeg rentedBike headsign
        fareProducts { id product { id name ... on DefaultFareProduct { price { amount currency { code digits } } } medium { id name } riderCategory { id name } } }
        from { name lat lon stop { gtfsId code platformCode } bikeRentalStation { stationId name bikesAvailable spacesAvailable networks } }
        to { name lat lon stop { gtfsId code platformCode } bikeRentalStation { stationId name bikesAvailable spacesAvailable networks } }
        route { gtfsId shortName longName mode color textColor agency { gtfsId name } }
        trip { gtfsId tripHeadsign }
        intermediateStops { name lat lon }
        legGeometry { length points }
        steps { distance relativeDirection absoluteDirection streetName lat lon }
      }
    }
  }
}
""".trimStart()

    private const val PAGE_CURSOR_VARIABLE = ", \$pageCursor: String)"
    private const val PAGE_CURSOR_ARGUMENT = ", pageCursor: \$pageCursor)"

    /**
     * [TEXT] with the optional rider settings `walkSpeed`, `walkReluctance` and
     * `wheelchair` (plan arguments listed in docs/API.md) declared and passed on.
     * Only sent when one of them is set, so that the usual request is exactly
     * the documented sample query.
     */
    val TEXT_WITH_WALK_OPTIONS: String = TEXT
        .replaceFirst(
            PAGE_CURSOR_VARIABLE,
            ", \$pageCursor: String, \$walkSpeed: Float, \$walkReluctance: Float, \$wheelchair: Boolean)",
        )
        .replaceFirst(
            PAGE_CURSOR_ARGUMENT,
            ", pageCursor: \$pageCursor, walkSpeed: \$walkSpeed, walkReluctance: \$walkReluctance, wheelchair: \$wheelchair)",
        )

    fun textFor(variables: PlanVariables): String =
        if (variables.usesWalkOptions) TEXT_WITH_WALK_OPTIONS else TEXT

    /** docs/api-samples/bikeshare-stations.json */
    const val BIKE_RENTAL_STATIONS: String =
        "{ bikeRentalStations { stationId name lat lon bikesAvailable spacesAvailable capacity networks state } }"

    /** docs/api-samples/agencies.json */
    const val AGENCIES: String = "{ agencies { gtfsId name } }"

    /** The selection of docs/api-samples/stop-departures.json, with the stop id and count as variables. */
    const val STOP_DEPARTURES: String =
        "query Departures(\$id: String!, \$count: Int) { stop(id: \$id) { gtfsId name lat lon " +
            "stoptimesWithoutPatterns(numberOfDepartures: \$count) { realtime realtimeState scheduledDeparture " +
            "realtimeDeparture departureDelay serviceDay headsign trip { gtfsId route { shortName longName mode " +
            "agency { name } } } } } }"
}
