import Foundation

/// The text of the plan query.
public enum PlanQuery {
    /// The query that is sent: docs/api-samples/plan-query.graphql plus the rider settings
    /// `walkSpeed`, `walkReluctance` and `wheelchair` (arguments of `plan` in OpenTripPlanner 2.4, see docs/API.md).
    public static let text = make(
        extraVariables: ", $walkSpeed: Float, $walkReluctance: Float, $wheelchair: Boolean",
        extraArguments: ", walkSpeed: $walkSpeed, walkReluctance: $walkReluctance, wheelchair: $wheelchair",
        extraLegFields: " realtimeState serviceDate"
    )

    /// Exactly docs/api-samples/plan-query.graphql (a unit test compares the two).
    public static let sample = make(extraVariables: "", extraArguments: "", extraLegFields: "")

    static func make(extraVariables: String, extraArguments: String, extraLegFields: String) -> String {
        """
        query Plan($fromPlace: String!, $toPlace: String!, $date: String!, $time: String!, $modes: [TransportMode!], $arriveBy: Boolean, $numItineraries: Int, $bikeSpeed: Float, $optimize: OptimizeType, $triangle: InputTriangle, $banned: InputBanned, $allowedVehicleRentalNetworks: [String], $pageCursor: String\(extraVariables)) {
          plan(fromPlace: $fromPlace, toPlace: $toPlace, date: $date, time: $time, transportModes: $modes, arriveBy: $arriveBy, numItineraries: $numItineraries, bikeSpeed: $bikeSpeed, optimize: $optimize, triangle: $triangle, banned: $banned, allowedVehicleRentalNetworks: $allowedVehicleRentalNetworks, pageCursor: $pageCursor\(extraArguments)) {
            routingErrors { code description }
            itineraries {
              startTime endTime duration walkDistance elevationGained elevationLost
              legs {
                mode startTime endTime duration distance realTime departureDelay arrivalDelay transitLeg rentedBike headsign\(extraLegFields)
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
        """
    }

    public static let bikeRentalStations =
        "{ bikeRentalStations { stationId name lat lon bikesAvailable spacesAvailable capacity networks state } }"

    /// The times of one vehicle at all its stops on a service day, with live predictions.
    public static let tripTimes = """
        query TripTimes($id: String!, $serviceDate: String) { trip(id: $id) { gtfsId stoptimesForDate(serviceDate: $serviceDate) { \
        stop { gtfsId } scheduledArrival realtimeArrival arrivalDelay scheduledDeparture realtimeDeparture departureDelay \
        realtime realtimeState serviceDay } } }
        """

    /// Where the vehicles of a trip's pattern are. Empty unless the backend reads a vehicle positions feed.
    public static let vehiclePositions = """
        query VehiclePositions($id: String!) { trip(id: $id) { gtfsId pattern { vehiclePositions { vehicleId label lat lon heading speed \
        lastUpdated trip { gtfsId } stopRelationship { status stop { gtfsId name } } } } } }
        """

    public static let agencies = "{ agencies { gtfsId name } }"

    public static let stopDepartures = """
        query StopDepartures($id: String!, $numberOfDepartures: Int) { stop(id: $id) { gtfsId name lat lon \
        stoptimesWithoutPatterns(numberOfDepartures: $numberOfDepartures) { realtime realtimeState scheduledDeparture \
        realtimeDeparture departureDelay serviceDay headsign trip { gtfsId route { shortName longName mode agency { name } } } } } }
        """
}
