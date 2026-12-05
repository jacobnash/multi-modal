import BayTripKit
import Foundation

// Test support for the sub-projects; not part of the app.

/// A made-up trip with complete geometry (the captured samples have theirs shortened):
/// bike 1 km to a ferry terminal, ferry 8 km, bus 3 km with two stops in between, walk 200 m.
public enum SyntheticTrip {
    public static let origin = Coordinate(lat: 37.7950, lon: -122.4100)
    /// 2026-12-03 08:30:00 in California.
    public static let start = Date(timeIntervalSince1970: 1_796_315_400)

    /// A point some metres east and north of the origin.
    public static func point(east: Double, north: Double) -> Coordinate {
        Coordinate(lat: origin.lat + north / 111_194.9, lon: origin.lon + east / (111_194.9 * cos(origin.lat * .pi / 180)))
    }

    /// Points every `spacing` metres along straight lines between corners given as (east, north).
    public static func path(_ corners: [(Double, Double)], spacing: Double = 50) -> [Coordinate] {
        var result: [Coordinate] = []
        for index in 1..<corners.count {
            let (a, b) = (corners[index - 1], corners[index])
            let length = ((b.0 - a.0) * (b.0 - a.0) + (b.1 - a.1) * (b.1 - a.1)).squareRoot()
            let count = max(1, Int((length / spacing).rounded()))
            for step in (index == 1 ? 0 : 1)...count {
                let t = Double(step) / Double(count)
                result.append(point(east: a.0 + (b.0 - a.0) * t, north: a.1 + (b.1 - a.1) * t))
            }
        }
        return result
    }

    public static let bikeCorners: [(Double, Double)] = [(0, 0), (600, 0), (600, 400)]
    public static let ferryCorners: [(Double, Double)] = [(600, 400), (600, 8400)]
    public static let busCorners: [(Double, Double)] = [(600, 8400), (3600, 8400)]
    public static let walkCorners: [(Double, Double)] = [(3600, 8400), (3600, 8500), (3700, 8500)]

    private static func place(_ name: String, _ corner: (Double, Double), stop: String? = nil) -> String {
        let c = point(east: corner.0, north: corner.1)
        let stopJSON = stop.map { #"{"gtfsId":"\#($0)","code":null,"platformCode":null}"# } ?? "null"
        return #"{"name":"\#(name)","lat":\#(c.lat),"lon":\#(c.lon),"stop":\#(stopJSON),"bikeRentalStation":null}"#
    }

    private static func step(_ direction: String, _ heading: String, _ street: String, _ corner: (Double, Double), _ distance: Double) -> String {
        let c = point(east: corner.0, north: corner.1)
        return #"{"distance":\#(distance),"relativeDirection":"\#(direction)","absoluteDirection":"\#(heading)","streetName":"\#(street)","lat":\#(c.lat),"lon":\#(c.lon)}"#
    }

    private static func leg(_ mode: String, start: Double, duration: Double, distance: Double, from: String, to: String,
                            corners: [(Double, Double)], route: String? = nil, headsign: String? = nil, trip: String? = nil,
                            stops: [(String, (Double, Double))] = [], steps: [String] = []) -> String {
        let startMs = (SyntheticTrip.start.timeIntervalSince1970 + start) * 1000
        let points = Polyline.encode(path(corners)).replacingOccurrences(of: "\\", with: "\\\\")
        let stopJSON = stops.map { stop -> String in
            let c = point(east: stop.1.0, north: stop.1.1)
            return #"{"name":"\#(stop.0)","lat":\#(c.lat),"lon":\#(c.lon)}"#
        }.joined(separator: ",")
        let transit = route != nil
        return """
        {"mode":"\(mode)","startTime":\(Int(startMs)),"endTime":\(Int(startMs + duration * 1000)),"duration":\(duration),"distance":\(distance),
         "realTime":false,"departureDelay":0,"arrivalDelay":0,"transitLeg":\(transit),"rentedBike":\(transit ? "null" : "false"),
         "headsign":\(headsign.map { "\"\($0)\"" } ?? "null"),"fareProducts":[],"from":\(from),"to":\(to),
         "route":\(route ?? "null"),"trip":\(trip.map { "{\"gtfsId\":\"\($0)\",\"tripHeadsign\":null}" } ?? "null"),"serviceDate":\(transit ? "\"2026-12-03\"" : "null"),"intermediateStops":[\(stopJSON)],
         "legGeometry":{"length":\(path(corners).count),"points":"\(points)"},"steps":[\(steps.joined(separator: ","))]}
        """
    }

    public static let itinerary: Itinerary = {
        let terminal = place("Ferry Terminal", (600, 400), stop: "1:FERRY1")
        let landing = place("North Landing", (600, 8400), stop: "1:FERRY2")
        let busEnd = place("Main St & 1st Ave", (3600, 8400), stop: "1:BUS9")
        let ferryRoute = #"{"gtfsId":"1:GF:LF","shortName":"LF","longName":"Larkspur Ferry","mode":"FERRY","color":null,"textColor":null,"agency":{"gtfsId":"1:GF","name":"Golden Gate Ferry"}}"#
        let busRoute = #"{"gtfsId":"1:GG:30","shortName":"30","longName":"Main Street","mode":"BUS","color":"005B95","textColor":"FFFFFF","agency":{"gtfsId":"1:GG","name":"Golden Gate Transit"}}"#
        let legs = [
            leg("BICYCLE", start: 0, duration: 300, distance: 1000, from: place("Home", (0, 0)), to: terminal, corners: bikeCorners,
                steps: [step("DEPART", "EAST", "Market Street", (0, 0), 600), step("LEFT", "NORTH", "The Embarcadero", (600, 0), 400)]),
            leg("FERRY", start: 600, duration: 1200, distance: 8000, from: terminal, to: landing, corners: ferryCorners, route: ferryRoute, headsign: "Larkspur", trip: "1:GF:1001"),
            leg("BUS", start: 2100, duration: 600, distance: 3000, from: landing, to: busEnd, corners: busCorners, route: busRoute, headsign: "Downtown", trip: "1:GG:2002",
                stops: [("Main St & Pier Rd", (1600, 8400)), ("Main St & Park Ave", (2600, 8400))]),
            leg("WALK", start: 2700, duration: 180, distance: 200, from: busEnd, to: place("Office", (3700, 8500)), corners: walkCorners,
                steps: [step("DEPART", "NORTH", "path", (3600, 8400), 100), step("RIGHT", "EAST", "Main Street", (3600, 8500), 100)]),
        ]
        let startMs = Int(SyntheticTrip.start.timeIntervalSince1970 * 1000)
        let json = #"{"startTime":\#(startMs),"endTime":\#(startMs + 2_880_000),"duration":2880,"walkDistance":1200,"elevationGained":0,"elevationLost":0,"legs":[\#(legs.joined(separator: ","))]}"#
        // The fixture is fixed text; if it does not decode, the tests should stop here.
        return try! JSONDecoder().decode(Itinerary.self, from: Data(json.utf8))
    }()
}

/// The captured samples in docs/api-samples, read from the repository by path.
public enum Samples {
    public static let repositoryRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    public static func plan(_ name: String) throws -> Plan {
        let data = try Data(contentsOf: repositoryRoot.appendingPathComponent("docs/api-samples/\(name)"))
        struct File: Decodable {
            struct Response: Decodable {
                let data: PlanData
            }

            let response: Response
        }
        guard let plan = try JSONDecoder().decode(File.self, from: data).response.data.plan else {
            throw CocoaError(.coderValueNotFound)
        }
        return plan
    }
}
