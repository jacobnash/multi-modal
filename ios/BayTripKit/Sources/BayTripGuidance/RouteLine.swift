import BayTripKit
import Foundation

/// A line on the map with distances along it, to tell how far along a route a position is.
public struct RouteLine: Equatable, Sendable {
    public let coordinates: [Coordinate]
    /// Metres from the start to each coordinate.
    public let cumulative: [Double]

    public init(_ coordinates: [Coordinate]) {
        self.coordinates = coordinates
        var total = 0.0
        var sums: [Double] = []
        for (index, point) in coordinates.enumerated() {
            if index > 0 { total += coordinates[index - 1].distance(to: point) }
            sums.append(total)
        }
        cumulative = sums
    }

    /// Metres.
    public var length: Double { cumulative.last ?? 0 }

    public struct Projection: Equatable, Sendable {
        /// Metres from the start of the line to the closest point on it.
        public var distanceAlong: Double
        /// Metres between the position and the line.
        public var offset: Double
    }

    /// The closest point on the line between `minimumAlong` and `maximumAlong` metres. Searching forwards
    /// only keeps progress from jumping back where a route passes the same place twice; an upper limit
    /// keeps a position beside the route from snapping to a part of it that lies further on.
    public func project(_ position: Coordinate, minimumAlong: Double = 0, maximumAlong: Double = .infinity) -> Projection {
        guard let first = coordinates.first else { return Projection(distanceAlong: 0, offset: .infinity) }
        guard coordinates.count > 1 else { return Projection(distanceAlong: 0, offset: first.distance(to: position)) }
        // Flat coordinates in metres around the position; fine at the scale of a leg.
        let metresPerLat = 111_194.9
        let metresPerLon = metresPerLat * cos(position.lat * .pi / 180)
        func flat(_ c: Coordinate) -> (x: Double, y: Double) {
            ((c.lon - position.lon) * metresPerLon, (c.lat - position.lat) * metresPerLat)
        }
        var best = Projection(distanceAlong: 0, offset: .infinity)
        for index in 1..<coordinates.count where cumulative[index] >= minimumAlong && cumulative[index - 1] <= maximumAlong {
            let a = flat(coordinates[index - 1]), b = flat(coordinates[index])
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            var t = lengthSquared > 0 ? -(a.x * dx + a.y * dy) / lengthSquared : 0
            t = min(1, max(0, t))
            let segment = cumulative[index] - cumulative[index - 1]
            var along = cumulative[index - 1] + t * segment
            if along < minimumAlong || along > maximumAlong {
                along = min(max(along, minimumAlong), maximumAlong)
                t = segment > 0 ? (along - cumulative[index - 1]) / segment : 0
            }
            let px = a.x + t * dx, py = a.y + t * dy
            let offset = (px * px + py * py).squareRoot()
            if offset < best.offset { best = Projection(distanceAlong: along, offset: offset) }
        }
        return best
    }

    /// The point a number of metres along the line.
    public func coordinate(at distance: Double) -> Coordinate? {
        guard let first = coordinates.first, let last = coordinates.last else { return nil }
        if distance <= 0 { return first }
        if distance >= length { return last }
        guard let index = cumulative.firstIndex(where: { $0 >= distance }), index > 0 else { return first }
        let segment = cumulative[index] - cumulative[index - 1]
        let t = segment > 0 ? (distance - cumulative[index - 1]) / segment : 0
        let a = coordinates[index - 1], b = coordinates[index]
        return Coordinate(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
    }
}
