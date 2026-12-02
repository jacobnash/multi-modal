import Foundation

/// Google encoded polyline, as in `legGeometry.points`.
public enum Polyline {
    /// Decodes as many points as the text holds. Decoding stops at the first character
    /// that can not be part of a polyline or at an incomplete point, so a cut-off
    /// geometry yields the points before the cut.
    public static func decode(_ text: String, precision: Int = 5) -> [Coordinate] {
        let factor = pow(10.0, Double(precision))
        let bytes = Array(text.utf8)
        var index = 0
        var lat = 0
        var lon = 0
        var result: [Coordinate] = []

        func nextValue() -> Int? {
            var value = 0
            var shift = 0
            while index < bytes.count {
                let chunk = Int(bytes[index]) - 63
                guard chunk >= 0, chunk < 64, shift <= 60 else { return nil }
                index += 1
                value |= (chunk & 0x1F) << shift
                shift += 5
                if chunk < 0x20 {
                    return (value & 1) != 0 ? ~(value >> 1) : (value >> 1)
                }
            }
            return nil
        }

        while index < bytes.count {
            guard let dLat = nextValue(), let dLon = nextValue() else { break }
            lat += dLat
            lon += dLon
            result.append(Coordinate(lat: Double(lat) / factor, lon: Double(lon) / factor))
        }
        return result
    }

    public static func encode(_ coordinates: [Coordinate], precision: Int = 5) -> String {
        let factor = pow(10.0, Double(precision))
        var output = ""
        var previousLat = 0
        var previousLon = 0

        func append(_ delta: Int) {
            var value = delta < 0 ? ~(delta << 1) : (delta << 1)
            while value >= 0x20 {
                output.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (value & 0x1F)) + 63)))
                value >>= 5
            }
            output.unicodeScalars.append(UnicodeScalar(UInt8(value + 63)))
        }

        for coordinate in coordinates {
            let lat = Int((coordinate.lat * factor).rounded())
            let lon = Int((coordinate.lon * factor).rounded())
            append(lat - previousLat)
            append(lon - previousLon)
            previousLat = lat
            previousLon = lon
        }
        return output
    }
}

/// A rectangle on the map.
public struct BoundingBox: Codable, Equatable, Sendable {
    public var minLat: Double
    public var maxLat: Double
    public var minLon: Double
    public var maxLon: Double

    public init(minLat: Double, maxLat: Double, minLon: Double, maxLon: Double) {
        self.minLat = minLat
        self.maxLat = maxLat
        self.minLon = minLon
        self.maxLon = maxLon
    }

    /// The area the planner covers (`MIN_LON` ... `MAX_LAT` in `.env`).
    public static let bayArea = BoundingBox(minLat: 36.9, maxLat: 38.6, minLon: -123.1, maxLon: -121.5)

    /// The smallest box around some points. `nil` without points.
    public init?(enclosing coordinates: [Coordinate]) {
        guard let first = coordinates.first else { return nil }
        self.init(minLat: first.lat, maxLat: first.lat, minLon: first.lon, maxLon: first.lon)
        for c in coordinates.dropFirst() {
            minLat = min(minLat, c.lat)
            maxLat = max(maxLat, c.lat)
            minLon = min(minLon, c.lon)
            maxLon = max(maxLon, c.lon)
        }
    }

    public init(center: Coordinate, latitudeDelta: Double, longitudeDelta: Double) {
        self.init(minLat: center.lat - latitudeDelta / 2, maxLat: center.lat + latitudeDelta / 2,
                  minLon: center.lon - longitudeDelta / 2, maxLon: center.lon + longitudeDelta / 2)
    }

    public var center: Coordinate { Coordinate(lat: (minLat + maxLat) / 2, lon: (minLon + maxLon) / 2) }
    public var latitudeDelta: Double { maxLat - minLat }
    public var longitudeDelta: Double { maxLon - minLon }

    public func contains(_ c: Coordinate) -> Bool {
        c.lat >= minLat && c.lat <= maxLat && c.lon >= minLon && c.lon <= maxLon
    }

    /// Grown by a share of its size on every side, with a minimum size in degrees.
    public func padded(by fraction: Double = 0.15, minimumDelta: Double = 0.004) -> BoundingBox {
        let latDelta = max(latitudeDelta * (1 + 2 * fraction), minimumDelta)
        let lonDelta = max(longitudeDelta * (1 + 2 * fraction), minimumDelta)
        return BoundingBox(center: center, latitudeDelta: latDelta, longitudeDelta: lonDelta)
    }
}

/// Which Bay Wheels docks to draw on a map.
public enum BikeshareMapLayer {
    /// Docks are shown when the visible map is at most this many degrees of latitude high (about 3.5 km).
    public static let maximumLatitudeDelta = 0.032
    public static let maximumStations = 150

    public static func isVisible(latitudeDelta: Double) -> Bool {
        latitudeDelta > 0 && latitudeDelta <= maximumLatitudeDelta
    }

    /// The docks of the given networks inside the visible area; none when zoomed out.
    public static func stations(
        _ stations: [BikeRentalStation],
        in visible: BoundingBox,
        networks: Set<String> = [RiderSettings.bayWheelsNetwork]
    ) -> [BikeRentalStation] {
        guard isVisible(latitudeDelta: visible.latitudeDelta) else { return [] }
        let matching = stations.filter { station in
            visible.contains(station.coordinate)
                && (station.networks.map { !networks.isDisjoint(with: $0) } ?? true)
        }
        return Array(matching.prefix(maximumStations))
    }
}
