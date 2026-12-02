import Foundation

/// Writes GPX 1.1, the exchange format for recorded rides and for courses to follow.
public enum GPX {
    public struct Point: Equatable, Sendable {
        public var coordinate: Coordinate
        public var time: Date?
        /// Metres above sea level.
        public var elevation: Double?
        /// Beats per minute.
        public var heartRate: Int?
        /// Revolutions per minute.
        public var cadence: Int?
        /// Watts.
        public var power: Int?

        public init(coordinate: Coordinate, time: Date? = nil, elevation: Double? = nil, heartRate: Int? = nil, cadence: Int? = nil, power: Int? = nil) {
            self.coordinate = coordinate
            self.time = time
            self.elevation = elevation
            self.heartRate = heartRate
            self.cadence = cadence
            self.power = power
        }
    }

    public struct Waypoint: Equatable, Sendable {
        public var coordinate: Coordinate
        public var name: String
        /// A course point type such as "Left", "Right", "Straight", "Generic".
        public var type: String?

        public init(coordinate: Coordinate, name: String, type: String? = nil) {
            self.coordinate = coordinate
            self.name = name
            self.type = type
        }
    }

    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// "2026-12-03T16:30:00Z"
    public static func timestamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?, _ width: Int = 2) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return "\(pad(c.year, 4))-\(pad(c.month))-\(pad(c.day))T\(pad(c.hour)):\(pad(c.minute)):\(pad(c.second))Z"
    }

    private static func number(_ value: Double, decimals: Int) -> String {
        let factor = pow(10.0, Double(decimals))
        let scaled = Int((abs(value) * factor).rounded())
        let fraction = String(scaled % Int(factor))
        return "\(value < 0 ? "-" : "")\(scaled / Int(factor)).\(String(repeating: "0", count: decimals - fraction.count))\(fraction)"
    }

    /// A GPX file with one track. Each segment is a stretch that was recorded without a pause.
    public static func document(name: String, activityType: String? = nil, segments: [[Point]], waypoints: [Waypoint] = [], creator: String = "Bay Area Trip Planner") -> String {
        var lines = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<gpx version="1.1" creator="\#(escape(creator))" xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">"#,
            "  <metadata><name>\(escape(name))</name>" + (segments.first?.first?.time.map { "<time>\(timestamp($0))</time>" } ?? "") + "</metadata>",
        ]
        for waypoint in waypoints {
            lines.append(#"  <wpt lat="\#(number(waypoint.coordinate.lat, decimals: 6))" lon="\#(number(waypoint.coordinate.lon, decimals: 6))"><name>\#(escape(waypoint.name))</name>"#
                + (waypoint.type.map { "<type>\(escape($0))</type>" } ?? "") + "</wpt>")
        }
        lines.append("  <trk><name>\(escape(name))</name>" + (activityType.map { "<type>\(escape($0))</type>" } ?? ""))
        for segment in segments where !segment.isEmpty {
            lines.append("    <trkseg>")
            for point in segment {
                var inner = ""
                if let elevation = point.elevation { inner += "<ele>\(number(elevation, decimals: 1))</ele>" }
                if let time = point.time { inner += "<time>\(timestamp(time))</time>" }
                var extensions = ""
                if let power = point.power { extensions += "<power>\(power)</power>" }
                if point.heartRate != nil || point.cadence != nil {
                    extensions += "<gpxtpx:TrackPointExtension>"
                        + (point.heartRate.map { "<gpxtpx:hr>\($0)</gpxtpx:hr>" } ?? "")
                        + (point.cadence.map { "<gpxtpx:cad>\($0)</gpxtpx:cad>" } ?? "")
                        + "</gpxtpx:TrackPointExtension>"
                }
                if !extensions.isEmpty { inner += "<extensions>\(extensions)</extensions>" }
                lines.append(#"      <trkpt lat="\#(number(point.coordinate.lat, decimals: 6))" lon="\#(number(point.coordinate.lon, decimals: 6))">\#(inner)</trkpt>"#)
            }
            lines.append("    </trkseg>")
        }
        lines.append("  </trk>")
        lines.append("</gpx>")
        return lines.joined(separator: "\n") + "\n"
    }
}
