import Foundation

/// Texts for distances, durations and times, following the rules of the web UI.
public enum Formatting {
    // MARK: Distance

    public static func distance(_ meters: Double, units: DistanceUnits) -> String {
        units == .imperial ? imperialDistance(meters) : metricDistance(meters)
    }

    /// Feet rounded to tens below 100 ft and to 50 below 1000 ft, then miles with one decimal.
    public static func imperialDistance(_ meters: Double) -> String {
        let feet = max(0, meters) * 3.2808399
        if feet < 100 {
            return "\(Int((feet / 10).rounded()) * 10) ft"
        }
        if feet < 1000 {
            return "\(Int((feet / 50).rounded()) * 50) ft"
        }
        let miles = max(0, meters) / 1609.344
        if miles >= 100 {
            return "\(Int(miles.rounded())) mi"
        }
        return "\(oneDecimal(miles)) mi"
    }

    /// Metres rounded to tens below 100 m and to 50 below 975 m, kilometres with one
    /// decimal below 10 km, whole kilometres below 100 km, then tens of kilometres.
    public static func metricDistance(_ meters: Double) -> String {
        let meters = max(0, meters)
        if meters < 100 {
            return "\(Int((meters / 10).rounded()) * 10) m"
        }
        if meters < 975 {
            return "\(Int((meters / 50).rounded()) * 50) m"
        }
        if meters < 10_000 {
            return "\(oneDecimal((meters / 100).rounded() / 10)) km"
        }
        if meters < 100_000 {
            return "\(Int((meters / 1000).rounded())) km"
        }
        return "\(Int((meters / 10_000).rounded()) * 10) km"
    }

    /// A speed given in m/s as "12.4 mph" or "20.0 km/h".
    public static func speed(_ metersPerSecond: Double, units: DistanceUnits) -> String {
        switch units {
        case .imperial: return "\(oneDecimal((metersPerSecond * 22.3694).rounded() / 10)) mph"
        case .metric: return "\(oneDecimal(metersPerSecond * 3.6)) km/h"
        }
    }

    // MARK: Duration

    /// "< 1 min", "45 min", "1 h 19 min", "2 h".
    public static func duration(_ seconds: Double) -> String {
        if seconds < 60 { return "< 1 min" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }

    /// How far a live departure or arrival is off schedule: "on time", "3 min late", "2 min early".
    public static func delay(_ seconds: Double) -> String {
        let minutes = Int((abs(seconds) / 60).rounded())
        if minutes == 0 { return "on time" }
        return "\(minutes) min \(seconds > 0 ? "late" : "early")"
    }

    // MARK: Time of day

    /// "8:30 AM" in the planner's time zone.
    public static func clockTime(_ date: Date, timeZone: TimeZone = PlanRequestBuilder.timeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // Round to the minute the way timetables are read: seconds are dropped.
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let hour = c.hour ?? 0
        let minute = c.minute ?? 0
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        return "\(hour12):\(minute < 10 ? "0" : "")\(minute) \(hour < 12 ? "AM" : "PM")"
    }

    public static func clockTime(epochMilliseconds: Double) -> String {
        clockTime(Date(timeIntervalSince1970: epochMilliseconds / 1000))
    }

    /// "8:40 AM – 10:09 AM"
    public static func timeRange(from start: Date, to end: Date) -> String {
        "\(clockTime(start)) – \(clockTime(end))"
    }

    static func oneDecimal(_ value: Double) -> String {
        let tenths = Int((value * 10).rounded())
        return "\(tenths / 10).\(abs(tenths % 10))"
    }
}
