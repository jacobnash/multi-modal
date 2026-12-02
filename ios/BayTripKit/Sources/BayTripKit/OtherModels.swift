import Foundation

// MARK: Bikeshare docks (`bikeRentalStations`)

public struct BikeRentalStationsData: Decodable, Equatable, Sendable {
    public let bikeRentalStations: [BikeRentalStation]?
}

public struct BikeRentalStation: Decodable, Equatable, Hashable, Identifiable, Sendable {
    public let stationId: String
    public let name: String
    public let lat: Double
    public let lon: Double
    public let bikesAvailable: Int?
    public let spacesAvailable: Int?
    public let capacity: Int?
    public let networks: [String]?
    public let state: String?

    public var id: String { stationId }
    public var coordinate: Coordinate { Coordinate(lat: lat, lon: lon) }
}

// MARK: Departures of a stop

public struct StopDeparturesData: Decodable, Equatable, Sendable {
    public let stop: StopDepartures?
}

public struct StopDepartures: Decodable, Equatable, Sendable {
    public let gtfsId: String
    public let name: String
    public let lat: Double?
    public let lon: Double?
    public let stoptimesWithoutPatterns: [StopTime]
}

public struct StopTime: Decodable, Equatable, Sendable {
    public let realtime: Bool?
    public let realtimeState: String?
    /// Seconds after midnight of `serviceDay`.
    public let scheduledDeparture: Int
    /// Seconds after midnight of `serviceDay`.
    public let realtimeDeparture: Int?
    /// Seconds.
    public let departureDelay: Int?
    /// Epoch seconds of the start of the service day.
    public let serviceDay: Int
    public let headsign: String?
    public let trip: StopTimeTrip?

    public var isLive: Bool { realtime ?? false }
    public var scheduledDate: Date { Date(timeIntervalSince1970: Double(serviceDay + scheduledDeparture)) }
    /// The predicted departure when live, otherwise the scheduled one.
    public var departureDate: Date {
        Date(timeIntervalSince1970: Double(serviceDay + (isLive ? (realtimeDeparture ?? scheduledDeparture) : scheduledDeparture)))
    }
}

public struct StopTimeTrip: Decodable, Equatable, Sendable {
    public let gtfsId: String?
    public let route: Route?
}

// MARK: Operators (`agencies`)

public struct AgenciesData: Decodable, Equatable, Sendable {
    public let agencies: [Agency]?
}

// MARK: Pelias geocoder (GeoJSON)

public struct GeocoderResponse: Decodable, Equatable, Sendable {
    public let features: [GeocoderFeature]
}

public struct GeocoderFeature: Decodable, Equatable, Identifiable, Sendable {
    public struct Geometry: Decodable, Equatable, Sendable {
        /// `[lon, lat]`
        public let coordinates: [Double]
    }

    public struct Properties: Decodable, Equatable, Sendable {
        public let id: String?
        public let gid: String?
        public let layer: String?
        public let source: String?
        public let name: String?
        public let housenumber: String?
        public let street: String?
        public let locality: String?
        public let region_a: String?
        public let label: String?
        /// Kilometres from the queried point (reverse geocoding only).
        public let distance: Double?
    }

    public let geometry: Geometry
    public let properties: Properties

    public var id: String { properties.gid ?? "\(properties.label ?? ""):\(geometry.coordinates)" }

    public var coordinate: Coordinate? {
        guard geometry.coordinates.count >= 2 else { return nil }
        return Coordinate(lat: geometry.coordinates[1], lon: geometry.coordinates[0])
    }

    public var name: String { properties.name ?? properties.label ?? "Place" }

    /// What to show below the name: the label without the leading name and the country.
    public var detail: String {
        var parts = (properties.label ?? "").components(separatedBy: ", ")
        if parts.first == properties.name { parts.removeFirst() }
        if parts.last == "USA" { parts.removeLast() }
        return parts.joined(separator: ", ")
    }

    /// Transit stops and stations come from the GTFS feed.
    public var isTransitStop: Bool { properties.layer == "stop" || properties.layer == "station" }

    /// The `gtfsId` of a stop or station result (`id` is `GTFS:` followed by it).
    public var gtfsId: String? {
        guard isTransitStop, let id = properties.id, id.hasPrefix("GTFS:") else { return nil }
        return String(id.dropFirst("GTFS:".count))
    }

    /// A place to plan a trip from or to. Uses the name with the town, e.g. "1825 South Grant Street, San Mateo".
    public var tripPlace: TripPlace? {
        guard let coordinate else { return nil }
        var title = name
        if let locality = properties.locality, !isTransitStop, !title.contains(locality) {
            title += ", " + locality
        }
        return TripPlace(name: title, coordinate: coordinate)
    }
}
