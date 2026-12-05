import Foundation

// Models for the response of the plan query in docs/api-samples/plan-query.graphql.
// Everything the router may leave out or set to null is optional.

public struct PlanData: Decodable, Equatable, Sendable {
    public let plan: Plan?
}

public struct Plan: Decodable, Equatable, Sendable {
    public let routingErrors: [RoutingError]
    public let itineraries: [Itinerary]

    public init(routingErrors: [RoutingError] = [], itineraries: [Itinerary]) {
        self.routingErrors = routingErrors
        self.itineraries = itineraries
    }

    private enum CodingKeys: String, CodingKey { case routingErrors, itineraries }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        routingErrors = try container.decodeIfPresent([RoutingError].self, forKey: .routingErrors) ?? []
        itineraries = try container.decodeIfPresent([Itinerary].self, forKey: .itineraries) ?? []
    }
}

public struct RoutingError: Decodable, Equatable, Sendable {
    public let code: String
    public let description: String?
}

public struct Itinerary: Decodable, Equatable, Sendable {
    /// Epoch milliseconds.
    public let startTime: Double
    /// Epoch milliseconds.
    public let endTime: Double
    /// Seconds.
    public let duration: Double
    /// Metres. For bike trips this includes the distance ridden.
    public let walkDistance: Double?
    public let elevationGained: Double?
    public let elevationLost: Double?
    public let legs: [Leg]

    public init(startTime: Double, endTime: Double, duration: Double, walkDistance: Double? = nil,
                elevationGained: Double? = nil, elevationLost: Double? = nil, legs: [Leg]) {
        self.startTime = startTime
        self.endTime = endTime
        self.duration = duration
        self.walkDistance = walkDistance
        self.elevationGained = elevationGained
        self.elevationLost = elevationLost
        self.legs = legs
    }

    public var startDate: Date { Date(timeIntervalSince1970: startTime / 1000) }
    public var endDate: Date { Date(timeIntervalSince1970: endTime / 1000) }
}

public struct Leg: Decodable, Equatable, Sendable {
    /// The router's mode name: WALK, BICYCLE, CAR, BUS, TRAM, RAIL, SUBWAY, FERRY, CABLE_CAR, ...
    public let mode: String
    /// Epoch milliseconds.
    public let startTime: Double
    /// Epoch milliseconds.
    public let endTime: Double
    /// Seconds.
    public let duration: Double?
    /// Metres.
    public let distance: Double?
    public let realTime: Bool?
    /// `SCHEDULED`, `UPDATED`, `CANCELED`, ... when the router says how live data was applied.
    public let realtimeState: String?
    /// The service day of a transit leg, `YYYY-MM-DD`. Trips after midnight belong to the day before.
    public let serviceDate: String?
    /// Seconds.
    public let departureDelay: Double?
    /// Seconds.
    public let arrivalDelay: Double?
    public let transitLeg: Bool?
    public let rentedBike: Bool?
    public let headsign: String?
    /// Filled in by the trip-proxy for transit legs that could be priced, see `Fares`.
    public let fareProducts: [FareProductUse]?
    public let from: Place
    public let to: Place
    public let route: Route?
    public let trip: Trip?
    public let intermediateStops: [IntermediateStop]?
    public let legGeometry: LegGeometry?
    public let steps: [Step]?
    /// Metres of a bike leg per kind of bike facility ("PATH", "LANE", "ROUTE", "ROAD", "UNKNOWN"),
    /// added by the trip-proxy. Not part of the router's schema, so it is never asked for in the query.
    public let bikeFacilityMeters: [String: Double]?

    public var startDate: Date { Date(timeIntervalSince1970: startTime / 1000) }
    public var endDate: Date { Date(timeIntervalSince1970: endTime / 1000) }
    public var kind: LegMode { LegMode(rawValue: mode) ?? .other }
    public var isTransit: Bool { transitLeg ?? (route != nil) }
    public var isRentedBike: Bool { rentedBike ?? false }
    public var isLive: Bool { realTime ?? false }
    public var isCancelled: Bool { realtimeState == "CANCELED" }

    /// The same leg at other times, for live updates and for street legs that shift with them.
    public func retimed(startTime: Double, endTime: Double, realTime: Bool? = nil, realtimeState: String? = nil,
                        departureDelay: Double? = nil, arrivalDelay: Double? = nil) -> Leg {
        Leg(mode: mode, startTime: startTime, endTime: endTime, duration: isTransit ? (endTime - startTime) / 1000 : duration,
            distance: distance, realTime: realTime ?? self.realTime, realtimeState: realtimeState ?? self.realtimeState,
            serviceDate: serviceDate, departureDelay: departureDelay ?? self.departureDelay, arrivalDelay: arrivalDelay ?? self.arrivalDelay,
            transitLeg: transitLeg, rentedBike: rentedBike, headsign: headsign, fareProducts: fareProducts, from: from, to: to,
            route: route, trip: trip, intermediateStops: intermediateStops, legGeometry: legGeometry, steps: steps,
            bikeFacilityMeters: bikeFacilityMeters)
    }
    /// Decoded geometry; empty when the leg has none.
    public var coordinates: [Coordinate] { Polyline.decode(legGeometry?.points ?? "") }
}

public struct Place: Decodable, Equatable, Sendable {
    public let name: String?
    public let lat: Double
    public let lon: Double
    public let stop: StopReference?
    public let bikeRentalStation: PlaceBikeRentalStation?

    public var coordinate: Coordinate { Coordinate(lat: lat, lon: lon) }
}

public struct StopReference: Decodable, Equatable, Sendable {
    public let gtfsId: String
    public let code: String?
    public let platformCode: String?
}

/// A dock as it appears on a place of a leg.
public struct PlaceBikeRentalStation: Decodable, Equatable, Sendable {
    public let stationId: String
    public let name: String?
    public let bikesAvailable: Int?
    public let spacesAvailable: Int?
    public let networks: [String]?
}

public struct Route: Decodable, Equatable, Sendable {
    public let gtfsId: String?
    public let shortName: String?
    public let longName: String?
    public let mode: String?
    /// Hex colour without '#', as in GTFS. Often missing.
    public let color: String?
    public let textColor: String?
    public let agency: Agency?
}

public struct Agency: Decodable, Equatable, Hashable, Sendable {
    public let gtfsId: String?
    public let name: String?
}

public struct Trip: Decodable, Equatable, Sendable {
    public let gtfsId: String?
    public let tripHeadsign: String?
}

public struct IntermediateStop: Decodable, Equatable, Sendable {
    public let name: String?
    public let lat: Double
    public let lon: Double
}

public struct LegGeometry: Decodable, Equatable, Sendable {
    public let length: Int?
    /// Google encoded polyline, precision 5.
    public let points: String?
}

public struct Step: Decodable, Equatable, Sendable {
    public let distance: Double?
    public let relativeDirection: String?
    public let absoluteDirection: String?
    public let streetName: String?
    public let lat: Double?
    public let lon: Double?
    /// What there is for bikes on most of this step: "PATH", "LANE", "ROUTE", "ROAD" or "UNKNOWN".
    /// Added by the trip-proxy on steps of bike legs; absent from older backends and other legs.
    public let bikeFacility: String?
    /// "PAVED" or "UNPAVED", when the trip-proxy knows.
    public let surface: String?

    public var facility: BikeFacility { BikeFacility(rawValue: bikeFacility ?? "") ?? .unknown }
    public var isUnpaved: Bool { surface == "UNPAVED" }
}

public struct Coordinate: Equatable, Hashable, Sendable, Codable {
    public var lat: Double
    public var lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    /// Distance in metres (equirectangular approximation, fine at city scale).
    public func distance(to other: Coordinate) -> Double {
        let dLat = (other.lat - lat) * .pi / 180
        let dLon = (other.lon - lon) * .pi / 180 * cos(lat * .pi / 180)
        return 6_371_000 * (dLat * dLat + dLon * dLon).squareRoot()
    }
}

public enum LegMode: String, Sendable, CaseIterable {
    case walk = "WALK"
    case bicycle = "BICYCLE"
    case car = "CAR"
    case bus = "BUS"
    case tram = "TRAM"
    case rail = "RAIL"
    case subway = "SUBWAY"
    case ferry = "FERRY"
    case cableCar = "CABLE_CAR"
    case other = ""
}
