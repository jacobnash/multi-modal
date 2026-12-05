import Foundation

// Where the vehicles of a trip are right now. The router offers this as `vehiclePositions` on a
// trip's pattern when the backend reads a GTFS-realtime vehicle positions feed; without that feed
// the list is simply empty.

public struct VehiclePositionsData: Decodable, Equatable, Sendable {
    public struct TripNode: Decodable, Equatable, Sendable {
        public struct Pattern: Decodable, Equatable, Sendable {
            public let vehiclePositions: [VehiclePosition]?
        }

        public let gtfsId: String?
        public let pattern: Pattern?
    }

    public let trip: TripNode?
}

public struct VehiclePosition: Decodable, Equatable, Sendable {
    public struct TripReference: Decodable, Equatable, Sendable {
        public let gtfsId: String?
    }

    public struct StopRelationship: Decodable, Equatable, Sendable {
        public struct Stop: Decodable, Equatable, Sendable {
            public let gtfsId: String?
            public let name: String?
        }

        /// `INCOMING_AT`, `STOPPED_AT` or `IN_TRANSIT_TO`.
        public let status: String?
        public let stop: Stop?
    }

    public let vehicleId: String?
    public let label: String?
    public let lat: Double?
    public let lon: Double?
    /// Degrees from north.
    public let heading: Double?
    /// Metres per second.
    public let speed: Double?
    /// Epoch seconds of the reading.
    public let lastUpdated: Double?
    public let trip: TripReference?
    public let stopRelationship: StopRelationship?

    public var coordinate: Coordinate? {
        guard let lat, let lon, !(lat == 0 && lon == 0) else { return nil }
        return Coordinate(lat: lat, lon: lon)
    }
}

/// A vehicle the rider will board (or is on), placed on the map.
public struct TripVehicle: Equatable, Identifiable, Sendable {
    /// Index of the leg in the itinerary.
    public let legIndex: Int
    public let leg: Leg
    public let coordinate: Coordinate
    public let heading: Double?
    public let updatedAt: Date?
    /// "Stopped at Daly City", "On the way to Colma"; `nil` when the feed does not say.
    public let stopText: String?

    public var id: Int { legIndex }

    /// "28", "Red-S": what is written on the marker.
    public var badge: String { LegPresentation(leg).badgeText }

    /// "updated 20 s ago", "updated 2 min ago".
    public func ageText(now: Date) -> String? {
        guard let updatedAt else { return nil }
        let seconds = max(0, now.timeIntervalSince(updatedAt))
        return seconds < 90 ? "updated \(Int(seconds.rounded())) s ago" : "updated \(Int((seconds / 60).rounded())) min ago"
    }
}

public enum LiveVehicles {
    /// A position older than this (seconds) says nothing about where the vehicle is now.
    public static let maximumAge: TimeInterval = 300

    /// The vehicle running a leg's trip, from the positions of its pattern. `nil` when it is not among
    /// them, has no position, or the reading is too old.
    public static func vehicle(for leg: Leg, at legIndex: Int, in positions: [VehiclePosition], now: Date) -> TripVehicle? {
        guard leg.isTransit, let tripID = leg.trip?.gtfsId,
              let position = positions.first(where: { $0.trip?.gtfsId == tripID && $0.coordinate != nil }),
              let coordinate = position.coordinate else { return nil }
        let updatedAt = position.lastUpdated.map { Date(timeIntervalSince1970: $0) }
        if let updatedAt, now.timeIntervalSince(updatedAt) > maximumAge { return nil }
        var stopText: String?
        if let stop = position.stopRelationship?.stop?.name {
            stopText = position.stopRelationship?.status == "STOPPED_AT" ? "Stopped at \(stop)" : "On the way to \(stop)"
        }
        return TripVehicle(legIndex: legIndex, leg: leg, coordinate: coordinate, heading: position.heading, updatedAt: updatedAt, stopText: stopText)
    }

    /// The vehicles of the transit legs from `firstLeg` on. `fetch` returns the positions for a trip id;
    /// a vehicle that can not be found is left out.
    public static func vehicles(
        of itinerary: Itinerary,
        fromLeg firstLeg: Int = 0,
        now: Date,
        fetch: (_ tripID: String) async throws -> [VehiclePosition]
    ) async -> [TripVehicle] {
        var result: [TripVehicle] = []
        for (index, leg) in itinerary.legs.enumerated() where index >= firstLeg && leg.isTransit {
            guard let tripID = leg.trip?.gtfsId, let positions = try? await fetch(tripID),
                  let vehicle = vehicle(for: leg, at: index, in: positions, now: now) else { continue }
            result.append(vehicle)
        }
        return result
    }
}
